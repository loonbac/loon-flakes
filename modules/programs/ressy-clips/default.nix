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
{ lib, ... }:

{
  services.ressy-clips.enable = true;

  # El módulo upstream no fija PATH: la unidad hereda el mínimo de systemd
  # y el daemon no encuentra `niri` (para detectar la salida landscape) ni
  # `notify-send` (feedback), por lo que wf-recorder muere en loop con la
  # salida vacía. PATH del sistema, como el resto de servicios de sesión.
  systemd.user.services.ressy-clips.environment.PATH = lib.mkForce
    "/run/wrappers/bin:/run/current-system/sw/bin";
}
