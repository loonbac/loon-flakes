# Módulo "programs/computer-use": piezas de sistema para el control de
# escritorio por agentes (computer-use-linux de Pi, npm:@avifen/computer-use-linux).
#
# El binario del agente es mutable y lo instala Pi (`pi install`); aquí solo
# vive lo que el sistema debe aportar en cada host:
# - ydotool: puntero y teclado virtuales vía /dev/uinput (daemon de usuario).
# - wtype: texto literal vía el protocolo virtual-keyboard de Wayland.
# - grim: capturas por wlr-screencopy sin diálogo de consentimiento (la ruta
#   principal en niri; el portal ScreenCast/RemoteDesktop no es la vía aquí).
#
# El usuario ya pertenece al grupo `input`, que es el permiso que ydotoold
# necesita sobre /dev/uinput.
{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    ydotool
    wtype
    grim
  ];

  systemd.user.services.ydotoold = {
    description = "Daemon de entrada virtual ydotool (control de escritorio por agentes)";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.ydotool}/bin/ydotoold";
      Restart = "on-failure";
      RestartSec = "1s";
    };
  };
}
