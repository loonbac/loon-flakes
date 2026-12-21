# Módulo "programs/ytm-rs": cliente nativo de YouTube Music (Rust/egui).
# El paquete es el launcher mutable de pkgs/ytm-rs: descarga la portable
# oficial a ~/.local/share/ytm-rs en el primer arranque y se autoactualiza
# ahí; un rebuild no lo toca.
{ config, lib, pkgs, ... }:

let
  cfg = config.programs.ytm-rs;
in
{
  options.programs.ytm-rs = {
    twitchSink = lib.mkEnableOption "enrutar el audio de ytm-rs al sumidero `pear_twitch` para que OBS lo capture; requiere programs.pear-desktop.twitchSink";
  };

  config = {
    environment.systemPackages = [
      (pkgs.callPackage ../../../pkgs/ytm-rs { })
    ];

    # ytm-rs reproduce por ALSA (rodio/cpal), no por PulseAudio, así que
    # PULSE_SINK no le afecta. Con el dispositivo "Default" (`alsa:default`)
    # pasa por el plugin pipewire-alsa y aparece en PipeWire como el stream
    # `alsa_playback.ytm-rs`; el hook de WirePlumber lo conecta al sumidero
    # en vez del sink por defecto.
    services.pipewire.wireplumber.extraScripts."54-ytm-rs-twitch-sink.lua" =
      lib.mkIf cfg.twitchSink (builtins.readFile ./ytm-rs-twitch-sink.lua);

    services.pipewire.wireplumber.extraConfig."54-ytm-rs-twitch-sink" = lib.mkIf cfg.twitchSink {
      "wireplumber.components" = [
        {
          name = "54-ytm-rs-twitch-sink.lua";
          type = "script/lua";
          provides = "hooks.custom.ytm-rs-twitch-sink";
        }
      ];

      "wireplumber.profiles" = {
        main = {
          "hooks.custom.ytm-rs-twitch-sink" = "required";
        };
      };
    };
  };
}
