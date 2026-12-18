# Módulo "programs/hyprlock": bloqueador de pantalla con blur y daemon de inactividad (hypridle).
#
# - hyprlock: bloqueador moderno Wayland (ext-session-lock-v1) con blur por shaders GPU.
# - hypridle: daemon de inactividad (ext-idle-notify-v1) que gestiona los tiempos de bloqueo y DPMS.
# - Las configuraciones se instalan en /etc/hypr y se enlazan mediante tmpfiles a ~/.config/hypr/*.
{ config, lib, pkgs, ... }:

let
  tc = import ../../lib/tmpfiles.nix { inherit config; };
  defaultColors = pkgs.writeText "hypr-default-colors.conf" ''
    $accent = rgb(5e81ac)
    $accent_alpha = rgba(5e81acff)
    $on_accent = rgb(ffffff)
    $background = rgb(1e1e2e)
    $surface = rgb(2e3440)
    $surface_alpha = rgba(2e3440cc)
    $foreground = rgb(eceff4)
    $highlight = rgb(88c0d0)
    $muted = rgb(d8dee9)
    $warning = rgb(ebcb8b)
    $critical = rgb(bf616a)
  '';
in
{
  # Habilita el módulo de hyprlock en NixOS (configura el servicio PAM necesario para la autenticación)
  programs.hyprlock.enable = true;

  # Instala el daemon de inactividad hypridle
  environment.systemPackages = with pkgs; [
    hypridle
  ];

  # Configuración versionada gestionada por NixOS
  environment.etc."hypr/hyprlock.conf".source = pkgs.replaceVars ./hyprlock.conf { home = config.loon.home; };
  environment.etc."hypr/hypridle.conf".source = ./hypridle.conf;

  # Enlaces simbólicos en el home del usuario
  systemd.tmpfiles.rules = [
    "d ${config.loon.home}/.config/hypr 0755 ${config.loon.username} users -"
    (tc.etcConfigLink "hypr/hyprlock.conf" "hypr/hyprlock.conf")
    (tc.etcConfigLink "hypr/hypridle.conf" "hypr/hypridle.conf")
    # Acento dinámico: lo escribe accent-wallpaper; `C` instala el default
    # multilínea solo cuando el archivo todavía no existe.
    "C ${config.loon.home}/.config/hypr/colors.conf 0644 ${config.loon.username} users - ${defaultColors}"
  ];
}
