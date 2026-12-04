# Mando Xbox por Bluetooth con el esquema de botones de xpad.
#
# En este host el mando (045E:02FD) queda enlazado a `hid-generic`: el kernel
# firmado de CachyOS no trae árbol de módulos, así que xpadneo no puede
# construirse, y `module.sig_enforce=1` (exigencia de EAC v2) rechazaría un
# módulo sin firmar de todos modos. `hid-generic` numera los botones en el orden
# del descriptor, de modo que X llega como BTN_C, Y como BTN_NORTH, LB como
# BTN_WEST y así hasta RS; SDL resuelve el gamepad por el nombre del código, así
# que todo botón después de B queda desplazado.
#
# El servicio reproduce el contrato que fijaron los commits de
# `hardware.xpadneo`: toma el nodo físico en exclusiva y lo reexpone por uinput
# con los códigos de xpad. Ver pkgs/xbox-bt-remap.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.xboxBtRemap;
  remap = pkgs.callPackage ../../../pkgs/xbox-bt-remap { };
in
{
  options.services.xboxBtRemap.enable = lib.mkEnableOption ''
    la reemisión del mando Xbox por Bluetooth con los códigos de botón de xpad
  '';

  config = lib.mkIf cfg.enable {
    # El servicio escribe en /dev/uinput para publicar el mando virtual.
    hardware.uinput.enable = true;

    systemd.services.xbox-bt-remap = {
      description = "Mando Xbox por Bluetooth con los códigos de botón de xpad";
      wantedBy = [ "multi-user.target" ];
      wants = [ "bluetooth.service" ];
      after = [ "bluetooth.service" ];
      serviceConfig = {
        ExecStart = "${remap}/bin/xbox-bt-remap";
        Restart = "always";
        RestartSec = "1s";
      };
    };

    services.udev.extraRules = ''
      # El nodo físico queda tomado en exclusiva por el servicio; si además se
      # anuncia como joystick, SDL y Steam lo listan como un mando que no emite
      # nada y el juego se queda con él como jugador 1. Se le retira solo la
      # clasificación de joystick, no el resto de propiedades de entrada.
      SUBSYSTEM=="input", KERNEL=="event*", DEVPATH=="*0005:045E:02FD*", ENV{ID_INPUT_JOYSTICK}=""

      # Nodo virtual: sin esto nace 0600 root y las apps que no aplican uaccess
      # (ni están en el grupo input) no ven el mando.
      SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="Xbox Wireless Controller (xpad)", TAG+="uaccess", MODE="0660", GROUP="input"
    '';
  };
}
