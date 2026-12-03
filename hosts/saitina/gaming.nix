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
in
{
  programs.steam.enable = true;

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
    '';
  };

  environment.systemPackages = [
    (pkgs.callPackage ../../pkgs/twintaillauncher { })
  ];
}
