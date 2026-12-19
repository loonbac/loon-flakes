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
# El PATH del servicio lo fija el módulo upstream (rev 787b0c6+): sin él,
# el daemon no encuentra `niri`/`notify-send` y el grabador muere en loop.
# Acá solo se repite ese mismo valor con mkForce para resolver el conflicto
# de prioridad contra la definición por defecto de NixOS para las unidades
# de usuario (ambas son plain y no se pueden fusionar).
{ lib, ... }:

{
  services.ressy-clips.enable = true;

  systemd.user.services.ressy-clips.environment.PATH = lib.mkForce
    "/run/wrappers/bin:/run/current-system/sw/bin";
}
