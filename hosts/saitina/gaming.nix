# Capacidad de juegos de saitina: Steam de nixpkgs, TwintailLauncher y el
# ecosistema Flatpak que necesita Fortnite (Epic Games Launcher + runtimes GL).
{ config, lib, pkgs, ... }:

let
  # Los runtimes GL de Flatpak se publican con la versión del driver separada
  # por guiones (580.196.07 -> 580-196-07).
  nvidiaFlatpakVer = builtins.replaceStrings [ "." ] [ "-" ] config.hardware.nvidia.package.version;

  # nixpkgs retiró `services.flatpak.packages`: los paquetes se instalan como
  # datos mutables fuera del store (política del repo), desde una unidad
  # idempotente que solo actúa si falta algo. Sin `--or-update`: un rebuild no
  # actualiza las apps; eso queda a petición del usuario.
  flatpakApps = [
    "com.epicgames.launcher"
  ]
  ++ lib.optionals config.hardware.nvidia.enabled [
    "runtime/org.freedesktop.Platform.GL.nvidia-${nvidiaFlatpakVer}/x86_64/1.4"
    "runtime/org.freedesktop.Platform.GL32.nvidia-${nvidiaFlatpakVer}/x86_64/1.4"
  ];

  # El sandbox de Flatpak no ve `/nix/store`: sin esto el runtime GE que arma
  # `epic-ge-runtime` queda con enlaces rotos y Fortnite muere con exit 127.
  # Se expone solo el árbol de GE (ver epic-fortnite.nix), en solo lectura.
  runtimeSandboxFs = lib.concatMapStringsSep ";" (p: "${p}:ro") config.epicFortnite.sandboxStorePaths;

  # Citron Nextendo (fork de Citron Neo con la red de Nextendo). Se declara una
  # sola vez y se usa tres veces: paquete, reglas udev de mandos y FUSE (la
  # imagen es DwarFS y su runtime la monta con FUSE).
  #
  # Arranca con un HOME propio (`~/.local/share/citron-nextendo/home`): el build
  # comparte código con Lichii (familia Eden) y con el HOME real le reescribe
  # `~/.local/share/lichii` y `~/.config/lichii`, lo que le destruyó los
  # perfiles a Lichii el 2026-12-06. Ver pkgs/citron-nextendo/default.nix y
  # AGENTS.md.
  citronNextendo = pkgs.callPackage ../../pkgs/citron-nextendo { };
in
{
  programs.steam.enable = true;

  # Citron Nextendo convive con Lichii porque corre con un HOME privado (ver el
  # `let` y pkgs/citron-nextendo): no ve `~/.local/share/lichii` ni
  # `~/.config/lichii`. Las reglas udev
  # (`lib/udev/rules.d/72-citron-input.rules`) dan `uaccess` a hidraw/uinput de
  # los mandos y FUSE hace falta porque el runtime monta la imagen DwarFS.
  programs.fuse.enable = true;

  services.udev.packages = [ citronNextendo ];

  # Epic Games Launcher corre en Flatpak; EAC v2 corre en el host, no dentro
  # del sandbox (de ahí el servicio `easyanticheat_eos`, ver ./eac.nix). Los
  # runtimes GL/GL32 de NVIDIA se derivan de la versión del driver para que
  # Flatpak nunca caiga en renderizado por CPU (`llvmpipe`).
  services.flatpak.enable = true;

  systemd.services.flatpak-declared-apps = {
    description = "Install the Flatpak apps and NVIDIA GL runtimes declared by saitina";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.flatpak ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      flatpak remote-add --system --if-not-exists flathub \
        https://dl.flathub.org/repo/flathub.flatpakrepo
      flatpak install --system --noninteractive flathub ${lib.escapeShellArgs flatpakApps}
      # Proton no debe heredar WAYLAND_DISPLAY: activa su driver Wayland y falla
      # sin display (nodrv_CreateWindow). Flatpak no permite esta clave por CLI,
      # asi que el override de sistema se escribe en cada arranque. Tambien da
      # acceso a la biblioteca de juegos: EAC necesita rutas reales, no el portal.
      install -d -m 0755 /var/lib/flatpak/overrides
      printf '[Context]\nunset-environment=WAYLAND_DISPLAY\nfilesystems=/home/saito/Games/DATA;/home/saito/.local/share/umu/eac_runtime:ro;%s\n' '${runtimeSandboxFs}' > /var/lib/flatpak/overrides/com.epicgames.launcher
    '';
  };

  environment.systemPackages = [
    citronNextendo
    (pkgs.callPackage ../../pkgs/twintaillauncher { })
    # Ryujinx con los servidores de Nextendo: Nix aporta el lanzador y el
    # tarball portable se descarga/actualiza en el home (`nextendo --update`).
    (pkgs.callPackage ../../pkgs/nextendo { })
  ];
}
