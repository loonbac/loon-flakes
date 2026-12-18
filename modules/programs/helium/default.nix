# Módulo "programs/helium": ajustes que dependen del navegador Helium.
#
# Hoy una sola cosa: al aplicar una generación, normalizar los .desktop de
# las PWA instaladas desde Helium. Chromium graba en esos archivos la ruta
# absoluta del binario en el store de la versión instalada; cuando Helium
# se actualiza y el store viejo se recoge, el acceso deja de abrir. La
# corrección corre en la activación — el momento exacto en que una
# actualización puede romperlos — como el usuario dueño de los archivos,
# y es idempotente (sin Exec de store no toca nada). Sin procesos
# permanentes vigilando: entre rebuilds, los archivos quedan como están.
{ config, pkgs, ... }:

let
  heliumPwaExecFix = pkgs.callPackage ../../../pkgs/helium-pwa-exec-fix { };
in
{
  system.activationScripts.heliumPwaExecFix = {
    deps = [ "users" "groups" ];
    text = ''
      ${pkgs.util-linux}/bin/runuser -u loonbac -- \
        ${pkgs.coreutils}/bin/env \
        HOME=${config.loon.home} \
        XDG_DATA_HOME=${config.loon.home}/.local/share \
        ${heliumPwaExecFix}/bin/helium-pwa-exec-fix || true
    '';
  };
}
