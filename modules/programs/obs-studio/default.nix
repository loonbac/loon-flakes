# OBS se declara mediante su módulo NixOS para que el wrapper oficial pueda
# componer plugins sin copiar archivos al perfil ni al home del usuario.
# Es opt-in: solo lo activa el host que lo usa (nixos-pc/streaming.nix).
#
# Al activarlo trae el kit de captura: «Captura de juego»
# (video+audio de una ventana, sin diálogo del portal) y «Captura de audio
# de aplicación», con sus plugins. Las escenas y el perfil de OBS son
# datos del usuario y no se siembran desde aquí.
{ config, lib, pkgs, ... }:

let
  cfg = config.loon.programs.obs-studio;
  obsNiriWindowCapture = pkgs.callPackage ../../../pkgs/obs-niri-window-capture { };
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

  };
}
