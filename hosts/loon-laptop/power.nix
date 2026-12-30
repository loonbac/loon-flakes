# Política automática AC/batería exclusiva del Dell Inspiron 15 3520.
# Este archivo solo debe importarse desde hosts/loon-laptop/default.nix.
{ config, pkgs, hyperemia, ... }:

let
  powerProfile = pkgs.callPackage ../../pkgs/laptop-power-profile {
    inherit hyperemia;
  };
  systemctl = "${pkgs.systemd}/bin/systemctl";

  triggerSessionProfile = pkgs.writeShellApplication {
    name = "loon-laptop-power-session-trigger";
    runtimeInputs = [ pkgs.coreutils pkgs.systemd ];
    text = ''
      # La sesión niri importa NIRI_SOCKET al gestor systemd del usuario.
      # Que aún no exista sesión gráfica durante el arranque es normal y no
      # debe hacer fallar el perfil de hardware.
      if [ -S /run/user/1000/bus ] \
        && systemctl --user --machine=${config.loon.username}@.host \
          is-active --quiet graphical-session.target; then
        systemctl --user --machine=${config.loon.username}@.host \
          restart laptop-power-profile-session.service || true
      fi
    '';
  };
in
{
  environment.systemPackages = [
    powerProfile
    pkgs.hdparm
    pkgs.nvme-cli
    pkgs.powertop
  ];

  # Ahorro declarativo del audio inactivo. Este Dell usa snd_hda_intel;
  # un segundo es conservador y no deshabilita el audio.
  boot.extraModprobeConfig = ''
    options snd_hda_intel power_save=1 power_save_controller=Y
  '';

  # El receptor conectado actualmente es KYE 0458:019d, no el Telink visto
  # por PowerTOP anteriormente. Se mantiene despierto para evitar lag o
  # desconexiones; no se habilita autosuspend USB global.
  services.udev.extraRules = ''
    ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="0458", ATTR{idProduct}=="019d", TEST=="power/control", ATTR{power/control}="on"
  '';

  systemd.services.laptop-power-profile = {
    description = "Perfil automático de hardware AC/batería de loon-laptop";
    wantedBy = [ "multi-user.target" ];
    after = [ "bluetooth.service" "NetworkManager.service" ];
    serviceConfig = {
      Type = "oneshot";
      RuntimeDirectory = "laptop-power-profile";
      RuntimeDirectoryMode = "0700";
      RuntimeDirectoryPreserve = true;
      ExecStart = "${powerProfile}/bin/laptop-power-profile apply";
      ExecStartPost = "${triggerSessionProfile}/bin/loon-laptop-power-session-trigger";
    };
  };

  # Bucle de la máquina de estados de CPU (battery/ac_balanced/compiling):
  # sondea cada ~3 s AC, Moonlight, compiladores vivos y temperatura; solo
  # aplica cuando cambia el estado o la base. El oneshot de arriba sigue
  # aplicando el perfil base en arranque y eventos AC (con debounce).
  systemd.services.laptop-power-profile-watch = {
    description = "Máquina de estados de CPU de loon-laptop (compilación)";
    wantedBy = [ "multi-user.target" ];
    after = [ "laptop-power-profile.service" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${powerProfile}/bin/laptop-power-profile watch";
      Environment = "LAPTOP_POWER_SESSION_TRIGGER=${triggerSessionProfile}/bin/loon-laptop-power-session-trigger";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # Límite declarativo de carga de BAT0 (Custom 65/80) al arrancar, sin TLP.
  # ConditionPathExists deja el servicio inactivo si el modelo no expone
  # umbrales; el propio script también sale 0 sin BAT0.
  systemd.services.laptop-battery-charge-limit = {
    description = "Límite de carga de batería BAT0 de loon-laptop (Custom 65/80)";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = "/sys/class/power_supply/BAT0/charge_control_end_threshold";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${powerProfile}/bin/laptop-battery-charge-limit";
    };
  };

  systemd.user.services.laptop-power-profile-session = {
    description = "Perfil de refresco niri y wallpaper de loon-laptop";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session-pre.target" "niri.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${powerProfile}/bin/laptop-power-profile-session apply";
      Environment = "HOME=${config.loon.home}";
    };
  };

  # El adaptador Dell puede emitir ráfagas online/offline al negociar. Cada
  # evento reinicia este timer y el perfil solo corre cuando la señal lleva
  # treinta segundos estable, evitando cambios de pantalla por falsos contactos
  # breves y que systemd mate un oneshot a medio aplicar.
  systemd.timers.laptop-power-profile-debounce = {
    description = "Debounce de eventos AC del perfil de loon-laptop";
    # Un falso contacto puede generar más eventos que el límite de arranques
    # predeterminado de systemd. El timer debe poder reiniciarse sin quedar en
    # start-limit-hit; el servicio objetivo solo se ejecuta al vencer los 30 s.
    unitConfig.StartLimitIntervalSec = 0;
    timerConfig = {
      OnActiveSec = "30s";
      AccuracySec = "100ms";
      Unit = "laptop-power-profile.service";
    };
  };

  # ACPI emite eventos ac_adapter al conectar o retirar el cargador; el timer
  # actualiza ambas mitades sin sondeo periódico una vez estabilizada la señal.
  services.acpid = {
    enable = true;
    logEvents = true;
    acEventCommands =
      "${systemctl} --no-block restart laptop-power-profile-debounce.timer";
  };

  # Controles de hardware y sesión de bajo consumo de Moonlight exclusivos de la laptop.
  services.moonlight-power.enable = true;

  # El modo temporal explícito de Moonlight conserva prioridad. Al terminar,
  # se reaplica la política AC/batería real y luego se actualiza la sesión.
  systemd.services.moonlight-power-root.serviceConfig.ExecStopPost =
    "${systemctl} restart laptop-power-profile.service";
}
