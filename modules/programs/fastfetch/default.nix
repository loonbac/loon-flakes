# Módulo "programs/fastfetch": banner de fastfetch con logo de imagen.
#
# La config y el logo se instalan en /etc/fastfetch/ (fuente de verdad) y un
# tmpfiles rule los enlaza en ~/.config/fastfetch/, donde fastfetch los busca.
# Edita los archivos de este repo y corre `rebuild`.
{ config, pkgs, ... }:

let
  tc = import ../../lib/tmpfiles.nix { inherit config; };
in
{
  environment.etc."fastfetch/config.jsonc".source = ./config.jsonc;
  environment.etc."fastfetch/logo.png".source = ./logo.png;

  systemd.tmpfiles.rules = [
    "d ${config.loon.home}/.config/fastfetch 0755 ${config.loon.username} users -"
    (tc.etcConfigLink "fastfetch/config.jsonc" "fastfetch/config.jsonc")
    (tc.etcConfigLink "fastfetch/logo.png" "fastfetch/logo.png")
  ];
}
