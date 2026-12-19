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
# El entorno base del servicio (WAYLAND_DISPLAY + PATH del sistema) lo fija
# el módulo upstream vía serviceConfig.Environment (rev 6424242+): sin PATH,
# el daemon no encuentra `niri`/`notify-send` y el grabador muere en loop.
#
# Instrumentación opt-in (decisión del usuario, 2026-12-19): con
# RESSY_DUMP_CANDIDATES=1 cada candidata parseada guarda su WAV en
# ~/.cache/ressy-clips/candidates (rotación 100) para diagnosticar
# aceptaciones/rechazos del wake y las compuertas.
{ ... }:

{
  services.ressy-clips.enable = true;

  systemd.user.services.ressy-clips.serviceConfig.Environment = [
    "RESSY_DUMP_CANDIDATES=1"
  ];
}
