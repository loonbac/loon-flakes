# Plataforma exclusiva de nixos-pc.
{ config, lib, pkgs, ... }:

let
  ddcBrightness = pkgs.callPackage ../../pkgs/ddc-brightness {
    monitorModel = config.hardware.brightness.monitorModel;
  };
in
{
  hardware.enableRedistributableFirmware = true;
  hardware.graphics.enable = true;

  # Swap comprimida en RAM: evita que picos transitorios de Electron, OBS o
  # evaluaciones de Nix degraden la sesión. El límite es lógico y zram solo
  # consume memoria física conforme se usa, aplicando compresión zstd.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };

  hardware.brightness.backend = "ddc";
  # Monitor principal conectado a DP-2 (unico con DDC/CI fiable).
  hardware.brightness.monitorModel = "GM3CC236";

  # Gobernador de CPU en máximo rendimiento por defecto (evita caídas de reloj y tirones)
  powerManagement.cpuFreqGovernor = "performance";

  # Configuración inicial de salidas para niri (monitores de nixos-pc).
  programs.niri.defaultMonitorConfig = ''
    // Valor inicial; nwg-displays puede reemplazar este archivo.
    output "HDMI-A-1" {
        hot-corners {
            off
        }
    }

    output "DP-2" {
        mode "1920x1080@144.002"
    }
  '';

  # Los monitores externos no exponen /sys/class/backlight. DDC/CI viaja por
  # los buses I2C de la NVIDIA; este backend controla el monitor principal
  # GM3CC236 conectado a DP-2 y alimenta el indicador de brillo de la barra.
  hardware.i2c.enable = true;
  users.users.${config.loon.username}.extraGroups = [ "i2c" ];
  environment.systemPackages = [
    # Diagnóstico, verificación y enrolamiento manual de Secure Boot.
    pkgs.sbctl
    pkgs.ddcutil
  ];

  # Un único proceso conserva el estado, agrupa ráfagas de input y evita que
  # cada paso de la rueda bloquee esperando varios intercambios DDC.
  systemd.user.services.ddc-brightness = {
    description = "Control de brillo DDC/CI del monitor principal";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session-pre.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${ddcBrightness}/bin/ddc-brightness daemon";
      Restart = "on-failure";
      RestartSec = "1s";
      RuntimeDirectory = "ddc-brightness";
      RuntimeDirectoryMode = "0700";
    };
  };
}
