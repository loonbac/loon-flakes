# Módulo "programs/ghostty": terminal ghostty con config gestionada por NixOS.
#
# La config (config) se instala en /etc/ghostty/config (fuente de verdad,
# versionada) y un tmpfiles rule crea ~/.config/ghostty/config como symlink.
# Ghostty da prioridad a ~/.config/ghostty/config, por eso el symlink.
# Edita el archivo config de este repo y corre `rebuild`.
{ config, lib, pkgs, ... }:

let
  tc = import ../../lib/tmpfiles.nix { inherit config; };
in
{
  # Config y shaders gestionados por NixOS: ghostty los lee desde el home (symlinks).
  environment.etc."ghostty/config".source = pkgs.replaceVars ./config { home = config.loon.home; };
  environment.etc."ghostty/shaders/smooth_cursor.glsl".source = ./shaders/smooth_cursor.glsl;

  # Fuerza que la config y los shaders del home sean symlinks a los gestionados.
  # Ruta absoluta: systemd no expande "~" en tmpfiles.
  systemd.tmpfiles.rules = [
    "d ${config.loon.home}/.config/ghostty 0755 ${config.loon.username} users -"
    (tc.etcConfigLink "ghostty/config" "ghostty/config")
    "d ${config.loon.home}/.config/ghostty/shaders 0755 ${config.loon.username} users -"
    (tc.etcConfigLink "ghostty/shaders/smooth_cursor.glsl" "ghostty/shaders/smooth_cursor.glsl")
  ];
}
