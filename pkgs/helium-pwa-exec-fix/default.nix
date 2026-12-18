# Script "helium-pwa-exec-fix": mantiene vivos los accesos directos de las
# PWA instaladas desde Helium.
#
# Al instalar una PWA, Chromium escribe su .desktop con la ruta absoluta del
# binario en el store (/nix/store/<hash>-helium-<ver>/opt/helium/helium).
# Cuando Helium se actualiza y el store viejo se recoge con la basura, el
# acceso apunta a un archivo que ya no existe y no abre nada. Este script
# reescribe esos Exec a la ruta estable del wrapper del sistema
# (/run/current-system/sw/bin/helium), que sobrevive a las actualizaciones.
#
# Lo corre el script de activación del módulo programs/helium en cada
# switch, como el usuario dueño de los archivos; cada pasada es idempotente:
# sin Exec de store no toca ningún archivo.
# Prueba funcional: test.sh en este directorio.
{ pkgs }:

pkgs.writeShellApplication {
  name = "helium-pwa-exec-fix";

  runtimeInputs = with pkgs; [ coreutils gnugrep gnused ];

  text = builtins.readFile ./helium-pwa-exec-fix.sh;
}
