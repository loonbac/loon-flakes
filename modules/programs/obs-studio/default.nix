# OBS se declara mediante su módulo NixOS para que el wrapper oficial pueda
# componer plugins sin copiar archivos al perfil ni al home del usuario.
# Es opt-in: solo lo activa el host que lo usa (nixos-pc/streaming.nix).
#
# Al activarlo trae el kit de captura replicable: «Captura de juego»
# (video+audio de una ventana, sin diálogo del portal) y «Captura de audio
# de aplicación», con sus plugins y una colección de escenas por defecto
# que se siembra sola si todavía no existe.
{ config, lib, pkgs, ... }:

let
  cfg = config.loon.programs.obs-studio;
  obsNiriWindowCapture = pkgs.callPackage ../../../pkgs/obs-niri-window-capture { };
  obsConfig = "${config.loon.home}/.config/obs-studio";
in
{
  options.loon.programs.obs-studio.enable =
    lib.mkEnableOption "OBS Studio (base para plugins de streaming)";

  config = lib.mkIf cfg.enable {
    programs.obs-studio.enable = true;
    # pwvideo parcheado (importación DMA-BUF de niri) y captura de audio
    # por aplicación. El resto de tipos de captura se oculta del diálogo
    # de fuentes desde el propio plugin (obs_module_post_load).
    programs.obs-pwvideo.enable = true;
    programs.obs-studio.plugins = [
      obsNiriWindowCapture
      pkgs.obs-studio-plugins.obs-pipewire-audio-capture
    ];

    environment.etc."obs-studio/Captura.json".source = ./Captura.json;
    environment.etc."obs-studio/profile-basic.ini".source = ./profile-basic.ini;
    environment.etc."obs-studio/user.ini".source = ./user.ini;

    # Siembra inicial (solo si faltan; nunca pisa lo personalizado):
    # perfil y colección «Captura» con las dos fuentes listas para elegir.
    systemd.tmpfiles.rules = [
      "d ${obsConfig} 0755 ${config.loon.username} users -"
      "d ${obsConfig}/basic 0755 ${config.loon.username} users -"
      "d ${obsConfig}/basic/scenes 0755 ${config.loon.username} users -"
      "d ${obsConfig}/basic/profiles/Captura 0755 ${config.loon.username} users -"
      "C ${obsConfig}/basic/scenes/Captura.json - - - - /etc/obs-studio/Captura.json"
      "C ${obsConfig}/basic/profiles/Captura/basic.ini - - - - /etc/obs-studio/profile-basic.ini"
      "C ${obsConfig}/user.ini - - - - /etc/obs-studio/user.ini"
    ];
  };
}
