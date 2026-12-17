# OBS se declara mediante su módulo NixOS para que el wrapper oficial pueda
# componer plugins sin copiar archivos al perfil ni al home del usuario.
# Es opt-in: solo lo activa el host que lo usa (nixos-pc/streaming.nix).
{ config, lib, ... }:

let
  cfg = config.loon.programs.obs-studio;
in
{
  options.loon.programs.obs-studio.enable =
    lib.mkEnableOption "OBS Studio (base para plugins de streaming)";

  config = lib.mkIf cfg.enable {
    programs.obs-studio.enable = true;
  };
}
