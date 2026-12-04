# Arranque y kernel exclusivos de saitina compatibles con Easy Anti-Cheat Linux v2.
#
# Usa los paquetes binarios oficiales y pre-firmados de CachyOS (`linux-cachyos-eac`
# y `linux-cachyos-eac-nvidia-580xx`) sin recompilar ni alterar sus firmas, junto
# con los parámetros exigidos por EAC v2 (Secure Boot, TPM 2.0, Lockdown integrity,
# IOMMU, BPF LSM y kexec desactivado).
#
# Diferencia con loon-flakes: el host original usa una RTX 3060 (Ampere) y los
# módulos NVIDIA *open*. La GTX 1070 de saitina es Pascal, que solo tiene módulos
# propietarios: por eso se empaqueta la variante firmada `nvidia-580xx` y se
# empareja con el userspace 580.196.07 exacto (`sources.nvidiaVersion`), no con
# el `legacy_580` de nixpkgs (580.178.04), que no coincidiría con el módulo.
{ config, lib, pkgs, ... }:

let
  cachyosEac = pkgs.callPackage ../../pkgs/cachyos-eac { };

  # Endurecimiento de EAC v2. NO activar antes de inscribir la CA de CachyOS en
  # `db` y encender Secure Boot: `module.sig_enforce=1` rechaza los módulos
  # NVIDIA firmados si la CA no está en el firmware, y la GTX 1070 se queda sin
  # driver (sin pantalla). Procedimiento en AGENTS.md («Fortnite / EAC»);
  # ponerlo en `true` y `rebuild` como último paso.
  enforceSignatures = true;

  cachyosKernelPackages = (pkgs.linuxPackagesFor cachyosEac.kernel).extend (
    _final: _prev: {
      # El kernel precompilado no trae `kernel.src`; reutilizamos las utilidades
      # de espacio de usuario de nixpkgs (`perf` y `cpupower`).
      perf = pkgs.perf;
      cpupower = pkgs.linuxPackages.cpupower;
    }
  );

  # Userspace NVIDIA emparejado con los módulos firmados de CachyOS. El
  # instalador oficial se descarga con el hash de `sources.json`.
  nvidiaUserspace = cachyosKernelPackages.nvidiaPackages.mkDriver {
    version = cachyosEac.sources.nvidiaVersion;
    sha256_64bit = cachyosEac.sources.nvidiaInstaller.hash;
    useSettings = false;
    usePersistenced = false;
  };

  # NixOS toma `hardware.nvidia.package.mod` como módulo de kernel cuando
  # `open = false`; lo sustituimos por el paquete firmado ya compilado.
  nvidiaEacPackage = nvidiaUserspace.overrideAttrs (old: {
    passthru = old.passthru // {
      mod = cachyosEac.nvidiaKernelModule;
    };
  });
in
{
  boot.kernelPackages = cachyosKernelPackages;

  # systemd-boot firmado por la CA de CachyOS EAC. Sustituye a GRUB: bajo
  # Secure Boot el firmware solo arranca binarios firmados, y GRUB no lo está.
  boot.loader.grub.enable = lib.mkForce false;
  boot.loader.systemd-boot = {
    enable = true;
    # Solo se conserva la generación actual: el único kernel del sistema es el
    # firmado de CachyOS (no queda ninguna entrada del kernel de nixpkgs).
    configurationLimit = 1;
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

  # Windows vive en su propia ESP (nvme0n1p1), así que systemd-boot no lo
  # autodetecta: solo lee la ESP desde la que arranca. Se replica su gestor de
  # arranque (`\EFI\Microsoft`) en la ESP de NixOS y se declara una entrada.
  # La ESP original NO se toca (se monta en solo lectura), así que el firmware
  # sigue ofreciendo «Windows Boot Manager» por F11 como respaldo.
  boot.loader.systemd-boot.extraEntries."windows.conf" = ''
    title    Windows
    efi      /EFI/Microsoft/Boot/bootmgfw.efi
    sort-key o_windows
  '';

  # La sincronización es atómica: se copia a un directorio temporal y solo se
  # sustituye la copia anterior si la copia terminó bien. Si el montaje o la
  # copia fallan, se conserva la copia previa y la entrada del firmware sigue
  # apuntando a la ESP original de Windows.
  system.activationScripts.windowsEfi = ''
    winEsp=/run/windows-esp
    ${pkgs.coreutils}/bin/mkdir -p "$winEsp"
    if ${pkgs.util-linux}/bin/mount -o ro -t vfat \
        /dev/disk/by-partuuid/d4c6e832-9c12-4e16-b316-e15736445c39 "$winEsp" 2>/dev/null; then
      tmp=/boot/EFI/.Microsoft.new
      ${pkgs.coreutils}/bin/rm -rf "$tmp"
      ${pkgs.coreutils}/bin/mkdir -p "$tmp"
      if ${pkgs.coreutils}/bin/cp -a "$winEsp"/EFI/Microsoft/. "$tmp"/; then
        ${pkgs.coreutils}/bin/rm -rf /boot/EFI/Microsoft
        ${pkgs.coreutils}/bin/mv "$tmp" /boot/EFI/Microsoft
      else
        ${pkgs.coreutils}/bin/rm -rf "$tmp"
        echo "windowsEfi: falló la copia; se conserva la copia previa" >&2
      fi
      ${pkgs.util-linux}/bin/umount "$winEsp"
    else
      echo "windowsEfi: no se pudo montar la ESP de Windows; se conserva la copia previa" >&2
    fi
  '';

  # Parámetros exigidos por EAC Linux v2. `lib.mkAfter` asegura que nuestro `lsm=`
  # quede al final de `/proc/cmdline` y prevalezca sobre el valor por defecto.
  # EAC comprueba `intel_iommu=on` incluso en CPUs AMD (el kernel lo ignora).
  boot.kernelParams = lib.mkAfter (
    [
      "iommu.passthrough=0"
      "intel_iommu=on"
      "sysctl.kernel.kexec_load_disabled=1"
    ]
    ++ lib.optionals enforceSignatures [
      "lockdown=integrity"
      "lsm=landlock,lockdown,yama,integrity,bpf"
      "module.sig_enforce=1"
    ]
  );

  # Módulos out-of-tree sin firma de CachyOS no pueden cargarse bajo
  # `module.sig_enforce=1` y `lockdown=integrity`: se apagan en vez de dejar
  # unidades que fallan en silencio. VirtualBox (vboxdrv) queda fuera. xpadneo
  # no se declara siquiera: el paquete del kernel no trae árbol de compilación,
  # así que `hardware.xpadneo` ni evalúa; el mando Xbox por Bluetooth se
  # resuelve con `services.xboxBtRemap` (ver pkgs/xbox-bt-remap).
  virtualisation.virtualbox.host.enable = lib.mkForce false;

  # GTX 1070 (Pascal): driver propietario, con los módulos ya firmados.
  nixpkgs.config.nvidia.acceptLicense = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    open = false;
    modesetting.enable = true;
    nvidiaSettings = false;
    # Pascal no usa GSP: el firmware solo aplica a Turing o posterior y el
    # paquete propietario no lo aporta. Sin esto NixOS falla la aserción
    # «This version of NVIDIA driver does not provide a GSP firmware».
    gsp.enable = false;
    package = nvidiaEacPackage;
  };

  # Copia el certificado público de CachyOS EAC CA como archivo regular (no
  # symlink: el sandbox Landlock de `sbctl` solo lee bajo `/var/lib/sbctl` y no
  # sigue enlaces hacia `/nix/store`).
  system.activationScripts.cachyosEacKey = ''
    rm -f /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der \
          /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.crt
    ${pkgs.coreutils}/bin/install -Dm644 \
      "${cachyosEac.signingKey}/share/cachyos-eac/cachyos-eac-ca.der" \
      /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der
    # PEM para `efi-updatevar -c`, que no lee DER.
    ${pkgs.coreutils}/bin/install -Dm644 \
      "${cachyosEac.signingKey}/share/cachyos-eac/cachyos-eac-ca.crt" \
      /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.crt
  '';

  environment.systemPackages = [
    cachyosEac.eacStatus
    pkgs.sbctl
    pkgs.sbsigntool
    pkgs.efitools # efi-updatevar: inscribe la CA de CachyOS en db
    pkgs.tpm2-tools
  ];

  # Servicio helper de EAC Linux v2 para lanzadores en sandbox (Flatpak / Epic
  # Games Launcher). `nix-ld` aporta `libsystemd.so.0` sin patchear el binario
  # oficial de Epic (`/usr/local/bin/easyanticheat_eos`), conservándolo intacto.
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
