# Plataforma exclusiva de saitina.
#   Placa: MSI PRO B550M-P (MS-7C95) · CPU: AMD Ryzen 5 5500 (6C/12T)
#   GPU:   NVIDIA GP106 / GeForce GTX 1070 (ASUS, Pascal) · 8 GiB
#   Red:   Realtek RTL8168 (enp42s0) + Intel Wireless 7265 (wlp33s0)
#   Audio: NVIDIA HDA (HDMI) + AMD HD Audio
{ config, lib, pkgs, ... }:

{
  hardware.enableRedistributableFirmware = true;
  hardware.graphics.enable = true;

  # Bluetooth de la placa: adaptador Intel 8087:0a2a (hci0).
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # Mando Xbox One S/Series por Bluetooth (045E:02FD): el descriptor HID que
  # publica el firmware está truncado y `hid-generic` lo rechaza con -22
  # ("unbalanced collection at end of report description"), sin crear ningún
  # /dev/input/event. xpadneo recompone el descriptor desde v0.10.5; sin él
  # SDL no ve el mando y Lichii no lo ofrece en «Input Device».
  hardware.xpadneo.enable = true;

  # `hid-microsoft` reporta los botones del mando por posición física (Y arriba
  # como BTN_NORTH), mientras SDL espera los alias por letra (BTN_Y = BTN_WEST):
  # X e Y llegan desplazados también en Eglantine. Al impedir que se cargue,
  # xpadneo es el único driver disponible para 045E:02FD y entrega BTN_X/BTN_Y
  # con el esquema que SDL y los emuladores esperan.
  boot.blacklistedKernelModules = [ "hid_microsoft" ];

  # `/etc/modprobe.d` no existe todavía cuando el initrd puede cargar el
  # driver, y en el reinicio `hid_microsoft` volvió a ganar el enlace. Fijar
  # el bloqueo también en la línea de comandos del kernel y como directiva
  # `install` lo hace efectivo desde el primer instante y ante cualquier
  # petición de carga por alias.
  boot.kernelParams = [ "modprobe.blacklist=hid_microsoft" ];
  boot.extraModprobeConfig = ''
    install hid_microsoft /bin/true
  '';

  # GTX 1070 = Pascal: la rama 595 ya no la soporta, así que el driver
  # propietario es el único válido. modesetting habilita KMS (necesario
  # para niri sobre Wayland).
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    open = false;
    modesetting.enable = true;
    package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
  };

  # El equipo no tiene partición swap: swap comprimida en RAM.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };

  # Bus I2C de la NVIDIA (DDC/CI para el monitor externo).
  hardware.i2c.enable = true;

  # No hay panel interno: el brillo por sysfs no aplica. Dejar el comando en
  # null hace que waybar omita el módulo y que niri no inyecte binds de brillo
  # (Fn+F6/F7 no tendrían nada que mover en este equipo).
  hardware.brightness.backend = "internal";
  hardware.brightness.command = null;

  # Acceso a /dev/hidraw de los Joy-Con para Eglantine (fork de Yuzu/Eden).
  #
  # Su "joycon driver" (enable_joycon_driver=true) abre el mando por hidraw en
  # vez de por /dev/input, y hidraw nace 0600 root: sin esta regla el log
  # repite "Yuzu can't gain access to this device: ID 057E:2006/2007" y el
  # emulador no lista los mandos. Ryujinx sí los ve sin nada extra porque usa
  # el motor SDL, que lee /dev/input/js* (con uaccess desde 70-uaccess.rules).
  #
  # Via Bluetooth el Joy-Con no es un dispositivo USB: es un uhid virtual
  # creado por hidp, sin idVendor/idProduct en sysfs (por eso no sirve
  # ATTRS{idVendor}). Su DEVPATH sí lleva el identificador, y el HID padre
  # expone modalias, así que se matchea por DEVPATH.
  services.udev.extraRules = ''
    KERNEL=="hidraw*", DEVPATH=="*057E:2006*", MODE="0660", GROUP="input", TAG+="uaccess"
    KERNEL=="hidraw*", DEVPATH=="*057E:2007*", MODE="0660", GROUP="input", TAG+="uaccess"
    # Switch por USB para NS-USBLoader: el nodo nace root:root 0664 y la app
    # necesita escribirlo para enviar NSP/NSZ/XCI (057e:3000) y payloads en
    # modo RCM (0955:7321, el APX de NVIDIA). Mismo patrón que los Joy-Con:
    # grupo `input` (ya asignado abajo) para no depender solo del ACL de
    # uaccess, que logind no siempre reaplica al reconectar.
    SUBSYSTEM=="usb", ATTRS{idVendor}=="057e", ATTRS{idProduct}=="3000", MODE="0660", GROUP="input", TAG+="uaccess"
    SUBSYSTEM=="usb", ATTRS{idVendor}=="0955", ATTRS{idProduct}=="7321", MODE="0660", GROUP="input", TAG+="uaccess"
  '';

  # La regla de arriba deja los hidraw en 0660 root:input, así que el usuario
  # necesita el grupo para abrirlos. Sin él solo queda el ACL de uaccess, y
  # logind NO lo aplica de forma fiable cada vez que el Joy-Con se reconecta:
  # pasó tres veces (2026-11-09 22:22, 2026-11-10 09:19 y 09:24) y en todas
  # hubo que forzarlo con `udevadm trigger`, con Eglantine fallando
  # "Yuzu can't gain access to this device" mientras SDL veía js0 sin más.
  #
  # Con el grupo, la apertura no depende del ACL y sobrevive a cualquier
  # reconexión. Mismo patrón que aplicaba Sunshine (su módulo se retiró con
  # hosts/nixos-pc, que ya no existe).
  #
  # OJO: los grupos nuevos solo se aplican en el próximo login.
  users.users.saito.extraGroups = [ "input" ];

  # Render de escritorio sin caídas de reloj.
  powerManagement.cpuFreqGovernor = "performance";
}
