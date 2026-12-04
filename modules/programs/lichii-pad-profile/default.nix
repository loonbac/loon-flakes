# Perfil del mando de Lichii/Eden.
#
# Lichii guarda sus bindings en `~/.config/lichii/qt-config.ini` y los regenera
# desde su propia tabla SDL cada vez que cierra la configuración, así que editar
# el archivo a mano no sirve y gestionarlo como configuracion de NixOS es peor:
# el emulador lo sobrescribe igual y un `L+` de tmpfiles pelearía con él. La
# alternativa es reaplicar el perfil verificado cuando el archivo cambia, y
# nunca mientras el emulador está abierto (al salir guardaría su estado en
# memoria y borraría el perfil otra vez). Ver pkgs/lichii-pad-profile.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.lichiiPadProfile;
  profile = pkgs.callPackage ../../../pkgs/lichii-pad-profile { };
  applyCommand = "${profile}/bin/lichii-pad-profile --file ${lib.escapeShellArg cfg.file}";
in
{
  options.services.lichiiPadProfile = {
    enable = lib.mkEnableOption ''
      la reaplicación del perfil del mando de Lichii/Eden cuando su
      `qt-config.ini` cambia
    '';

    file = lib.mkOption {
      type = lib.types.str;
      default = "/home/saito/.config/lichii/qt-config.ini";
      description = ''
        `qt-config.ini` del emulador que se vigila y se reescribe.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.user.services.lichii-pad-profile = {
      description = "Reaplicar el perfil del mando de Lichii/Eden";
      serviceConfig = {
        Type = "oneshot";
        # Sin `Restart`: si el perfil no se puede escribir, el siguiente cambio
        # del archivo o el próximo inicio de sesión lo vuelven a intentar.
        ExecStart = applyCommand;
      };
    };

    systemd.user.paths.lichii-pad-profile = {
      description = "Vigilar qt-config.ini de Lichii/Eden para reaplicar el perfil";
      wantedBy = [ "default.target" ];
      pathConfig = {
        PathModified = cfg.file;
        Unit = "lichii-pad-profile.service";
      };
    };

    # Al iniciar sesión el archivo puede haber quedado como el emulador lo dejó
    # en el apagado anterior: el path unit solo reacciona a cambios.
    systemd.user.services.lichii-pad-profile-login = {
      description = "Reaplicar el perfil del mando de Lichii/Eden al iniciar sesión";
      wantedBy = [ "default.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = applyCommand;
      };
    };
  };
}
