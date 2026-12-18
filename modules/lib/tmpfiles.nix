# Enlaces tmpfiles compartidos: único lugar donde se escribe el patrón
# `/etc/<etcRel>` -> `~/.config/<homeRel>` que enlaza la configuración
# gestionada por NixOS con el home del usuario (auditoría dic-2026:
# antes la cadena se repetía literal en cada módulo de programs/).
#
# Uso simétrico: (import ../../lib/tmpfiles.nix { inherit config; }).etcConfigLink "ghostty/config"
# Uso con rutas distintas: ... .etcConfigLink "autostart/equibop.desktop" "equibop/autostart.desktop"
{ config }:

let
  home = config.loon.home;
in
{
  # Ruta absoluta: systemd no expande "~" en tmpfiles.
  etcConfigLink = rel: etcRel:
    "L+ ${home}/.config/${rel} - - - - /etc/${etcRel}";
}
