# Módulo "programs/ressy-clips": daemon permanente de clips por voz.
#
# El servicio lo define el módulo del flake de ressy-clips
# (ressy-clips.nixosModules.default, importado en flake.nix): crea
# systemd.user.services.ressy-clips con ExecStart daemon, Restart
# on-failure y WAYLAND_DISPLAY configurable. Acá solo se activa.
#
# OJO: con el servicio activo NO abrir la TUI (`ressy-clips` a secas):
# levantaría un segundo daemon y habría dos capturas/escuchas a la vez.
# Para configurar: `systemctl --user stop ressy-clips`, abrir la TUI,
# salir con q (muere su daemon hijo) y `systemctl --user start ressy-clips`.
#
# El entorno del servicio (WAYLAND_DISPLAY + PATH del sistema) lo fija el
# módulo upstream vía serviceConfig.Environment (rev 6424242+): sin PATH,
# el daemon no encuentra `niri`/`notify-send` y el grabador muere en loop.
# Acá ya no hace falta ningún override local.
{ ... }:

{
  services.ressy-clips.enable = true;
}
