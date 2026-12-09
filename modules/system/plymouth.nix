# Módulo "system/plymouth": Splash de arranque gráfico (estilo macOS)
# y configuración de arranque silencioso libre de parpadeos (Flicker-Free Boot).
{ config, lib, pkgs, ... }:

let
  mac-plymouth = pkgs.callPackage ../../pkgs/mac-plymouth { };
in
{
  # ---- Plymouth (Splash gráfico estilo macOS) ----
  boot.plymouth = {
    enable = true;
    theme = "mac";
    themePackages = [ mac-plymouth ];
  };

  # ---- Silent Boot (Arranque 100% limpio sin texto en pantalla) ----
  # 26.11 eliminó stage-1 scripteado: `boot.initrd.verbose` ya no existe.
  # Se conserva el resto del silent boot (consola + kernelParams).
  boot.consoleLogLevel = 0;

  boot.kernelParams = [
    "quiet"
    "splash"
    "boot.shell_on_fail"
    "loglevel=3"
    "rd.systemd.show_status=false"
    "rd.udev.log_level=3"
    "udev.log_priority=3"
    # Oculta el cursor parpadeante de la consola en la esquina superior izquierda
    "vt.global_cursor_default=0"
  ];

  # Tiempo de espera del bootloader (0 = arranque directo y fluido;
  # presionar o mantener Espacio durante el encendido abre el menú si se requiere).
  boot.loader.timeout = lib.mkDefault 0;
}
