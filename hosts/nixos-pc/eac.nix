# Arranque y kernel exclusivos de nixos-pc compatibles con Easy Anti-Cheat Linux v2.
#
# Usa los paquetes binarios oficiales y pre-firmados de CachyOS (`linux-cachyos-eac`,
# `linux-cachyos-eac-nvidia-open`, `systemd-boot-cachyos-signed` y `cachyos-eac-signing-key`)
# sin recompilar ni alterar sus firmas criptográficas, junto con los parámetros de
# kernel exigidos por EAC v2 (Secure Boot, TPM 2.0, Lockdown integrity, IOMMU, BPF LSM
# y kexec desactivado).
{ config, lib, pkgs, ... }:

let
  cachyosEac = pkgs.callPackage ../../pkgs/cachyos-eac { };

  cachyosKernelPackages = (pkgs.linuxPackagesFor cachyosEac.kernel).extend (
    _final: _prev: {
      # El kernel precompilado no trae `kernel.src`; reutilizamos las utilidades
      # de espacio de usuario de nixpkgs (`perf` y `cpupower`).
      perf = pkgs.perf;
      cpupower = pkgs.linuxPackages.cpupower;
    }
  );

  # Userspace NVIDIA 620.73.04 + firmware GSP emparejados exactamente con los
  # módulos de kernel pre-firmados `linux-cachyos-eac-nvidia-open`.
  nvidiaUserspace =
    (cachyosKernelPackages.nvidiaPackages.mkDriver {
      version = cachyosEac.sources.nvidiaVersion;
      sha256_64bit = cachyosEac.sources.nvidiaInstaller.hash;
      useSettings = false;
      usePersistenced = false;
    }).override
      {
        firmware = true;
      };

  nvidiaEacPackage = nvidiaUserspace.overrideAttrs (old: {
    passthru = old.passthru // {
      open = cachyosEac.nvidiaOpen;
    };
  });
in
{
  boot.kernelPackages = cachyosKernelPackages;

  # 26.11 infiere `hardware.deviceTree.enable` de
  # `config.boot.kernelPackages.kernel.buildDTBs`; el kernel precompilado
  # de CachyOS no expone ese atributo. x86_64 no usa device tree: se fija
  # explícito en false (comportamiento efectivo anterior).
  hardware.deviceTree.enable = false;

  # Reemplaza Lanzaboote por systemd-boot directo usando el binario EFI firmado
  # únicamente por la CA de CachyOS EAC.
  boot.loader.systemd-boot = {
    enable = true;
    # La ESP es de 196 MiB: solo 3 generaciones para no saturarla.
    configurationLimit = 3;
    # El UEFI de la B550 conserva un modo de baja resolución; GOP máximo corrige el menú.
    consoleMode = "max";
    # Impide editar la línea de comandos del kernel en el menú de arranque.
    editor = false;
    extraInstallCommands = ''
      ${pkgs.coreutils}/bin/install -Dm644 "${cachyosEac.bootloader}/systemd-bootx64.efi.signed" \
        /boot/EFI/systemd/systemd-bootx64.efi
      ${pkgs.coreutils}/bin/install -Dm644 "${cachyosEac.bootloader}/systemd-bootx64.efi.signed" \
        /boot/EFI/BOOT/BOOTX64.EFI
    '';
  };
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.timeout = 5;

  # Parámetros exigidos por EAC Linux v2. `lib.mkAfter` asegura que nuestro `lsm=`
  # quede al final de `/proc/cmdline` y prevalezca sobre el valor por defecto.
  # EAC comprueba `intel_iommu=on` incluso en CPUs AMD (el kernel lo ignora sin efectos).
  boot.kernelParams = lib.mkAfter [
    "lockdown=integrity"
    "lsm=landlock,lockdown,yama,integrity,bpf"
    "iommu.passthrough=0"
    "intel_iommu=on"
    "module.sig_enforce=1"
    "sysctl.kernel.kexec_load_disabled=1"
  ];

  # Los módulos out-of-tree sin firma de CachyOS no pueden cargarse bajo
  # `module.sig_enforce=1` y `lockdown=integrity`; por eso la virtualización
  # de esta máquina es KVM (módulos in-tree ya firmados, ver virtualisation.nix).

  # RTX 3060 (Ampere): usa los módulos NVIDIA open pre-firmados por CachyOS.
  nixpkgs.config.nvidia.acceptLicense = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    open = true;
    modesetting.enable = true;
    nvidiaSettings = false;
    package = nvidiaEacPackage;
  };

  # Copia el certificado público de CachyOS EAC CA como archivo regular (no symlink,
  # porque el sandbox Landlock de `sbctl` solo permite leer bajo `/var/lib/sbctl`
  # y no sigue enlaces hacia `/nix/store`).
  system.activationScripts.cachyosEacKey = ''
    rm -f /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der
    ${pkgs.coreutils}/bin/install -Dm644 \
      "${cachyosEac.signingKey}/share/cachyos-eac/cachyos-eac-ca.der" \
      /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der
  '';

  environment.systemPackages = [
    cachyosEac.eacStatus
    pkgs.sbsigntool
    pkgs.tpm2-tools
  ];

  # Servicio helper de EAC Linux v2 para lanzadores en sandbox (Flatpak / Epic
  # Games Launcher). `nix-ld` aporta `libsystemd.so.0` sin patchear el binario
  # oficial de Epic (`/usr/local/bin/easyanticheat_eos`), conservándolo intacto.
  programs.nix-ld = {
    enable = true;
    libraries = [ pkgs.systemdLibs ];
  };

  systemd.sockets.easyanticheat_eos = {
    description = "Easy Anti-Cheat (Epic Online Services) - starts the anti-cheat service when a protected game launches";
    documentation = [ "https://easy.ac" ];
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenSequentialPacket = "@easyanticheat_eos";
    };
  };

  systemd.services.easyanticheat_eos = {
    description = "Easy Anti-Cheat (Epic Online Services)";
    documentation = [ "https://easy.ac" ];
    requires = [ "easyanticheat_eos.socket" ];
    unitConfig = {
      ConditionPathExists = "/usr/local/bin/easyanticheat_eos";
      StartLimitIntervalSec = 10;
      StartLimitBurst = 20;
    };
    serviceConfig = {
      ExecStart = "/usr/local/bin/easyanticheat_eos";
      Type = "notify";
      NotifyAccess = "main";
      NonBlocking = true;
      TimeoutStartSec = 10;
      Environment = [ "EAC_MODE_SERVICE=1" ];
    };
  };

  # Instala el binario oficial de Epic en `/usr/local/bin/easyanticheat_eos` y
  # autoriza dinámicamente el UID del usuario principal (`config.loon.username`).
  system.activationScripts.easyanticheatEos = ''
    ${pkgs.coreutils}/bin/install -Dm755 \
      "${cachyosEac.eacService}/bin/easyanticheat_eos" \
      /usr/local/bin/easyanticheat_eos
    ${pkgs.coreutils}/bin/install -d -m0755 /var/lib/easyanticheat_eos/authorizedusers
    uid="$(${pkgs.coreutils}/bin/id -u ${lib.escapeShellArg config.loon.username} 2>/dev/null || echo 1000)"
    ${pkgs.coreutils}/bin/touch "/var/lib/easyanticheat_eos/authorizedusers/$uid"
    ${pkgs.coreutils}/bin/chmod 0644 "/var/lib/easyanticheat_eos/authorizedusers/$uid"
  '';
}
