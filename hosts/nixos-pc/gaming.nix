# Aplicaciones de juegos exclusivas del PC de escritorio.
{ citron-nextendo, config, lib, pkgs, ... }:

let
  nvidiaFlatpakVer = builtins.replaceStrings [ "." ] [ "-" ] config.hardware.nvidia.package.version;

  # Dolphin conserva su lanzador normal, pero su audio se dirige al sink
  # exclusivo que Sunshine captura para la sesión de juego remoto.
  dolphinForStreaming = pkgs.symlinkJoin {
    name = "dolphin-emu-for-streaming";
    paths = [ pkgs.dolphin-emu ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/dolphin-emu" \
        --set PULSE_SINK dolphin_stream
    '';
    inherit (pkgs.dolphin-emu) meta;
  };
in
{
  programs.gamemode.enable = true;
  # Aurora sustituye al cliente Steam. Su motor de Valve (steamclient/Proton)
  # se provee de forma privada; no se instala el cliente `steam`.
  programs.aurora.enable = true;
  # Lo que aportaba programs.steam.enable y Aurora necesita para Proton/mandos:
  hardware.graphics.enable32Bit = true;
  services.pipewire.alsa.support32Bit = true;
  hardware.steam-hardware.enable = true;
  programs.citron-nextendo = {
    enable = true;
    # El Ryzen 7 5700X soporta el baseline x86-64-v3 de la build optimizada.
    package = citron-nextendo.packages.${pkgs.stdenv.hostPlatform.system}.citron-nextendo-v3;
  };

  # Sober, PokeMMO y Epic Games Launcher se instalan desde Flathub. Este módulo
  # se importa solo en nixos-pc, por lo que ni Flatpak ni estos juegos llegan a
  # la laptop. Los runtimes GL/GL32 de NVIDIA se derivan dinámicamente de
  # `config.hardware.nvidia.package.version` para que Flatpak nunca caiga en
  # renderizado por CPU (`llvmpipe`) tras cambiar de versión de driver.
  services.flatpak = {
    enable = true;
    packages = [
      "org.vinegarhq.Sober"
      "com.pokemmo.PokeMMO"
      "com.epicgames.launcher"
      # OneLauncher (Polyfrost): no está en Flathub; se instala el bundle
      # oficial del release con hash fijo.
      (rec {
        appId = "org.polyfrost.OneClient";
        sha256 = "sha256-XofHHvY9gjg7YsUg/GJ3rxAT+/ZW0YigyALJuzCDt6g=";
        bundle = builtins.fetchurl {
          url = "https://github.com/Polyfrost/OneLauncher/releases/download/oneclient-2.15.0/OneClient_2.15.0_linux_x86_64.flatpak";
          inherit sha256;
        };
      })
    ]
    ++ lib.optionals config.hardware.nvidia.enabled [
      "runtime/org.freedesktop.Platform.GL.nvidia-${nvidiaFlatpakVer}/x86_64/1.4"
      "runtime/org.freedesktop.Platform.GL32.nvidia-${nvidiaFlatpakVer}/x86_64/1.4"
    ];

    # El override va bajo `overrides.settings` (formato de nix-flatpak): con
    # la clave antigua `overrides.<app>` no se puede mezclar.
    overrides.settings = {
      "org.vinegarhq.Sober".Context = {
        # Discord Rich Presence: permite a Sober conectarse tanto al socket de
        # Discord Flatpak como al de clientes nativos (Discord/Equibop). Solo se
        # exponen estos dos endpoints del runtime del usuario.
        filesystems = [
          "xdg-run/app/com.discordapp.Discord:create"
          "xdg-run/discord-ipc-0"
        ];

        # Impide que Sober vea /dev/input (gamepads/controladores). El teclado y
        # el mouse siguen llegando normalmente a través del socket de Wayland.
        devices = [ "!input" ];
      };

      # PokeMMO necesita poder seleccionar ROMs y otros archivos guardados en
      # cualquier carpeta del usuario.
      "com.pokemmo.PokeMMO".Context.filesystems = [ "home" ];

      # OneClient muestra el mini-reproductor con los MPRIS del bus de sesión
      # (navegador, spotify, etc.). El sandbox de Flatpak no ve esos nombres
      # sin la política de bus de sesión correcta: `Session Bus Policy` (no
      # `[Context] talk-name=`, que flatpak ignora).
      "org.polyfrost.OneClient"."Session Bus Policy" = {
        "org.mpris.MediaPlayer2.*" = "talk";
      };
      # La portada del tema en MPRIS llega como file:///tmp/.org.chromium.Chromium.*;
      # (nombre aleatorio por sesión). Flatpak no admite globs en filesystems, así
      # que se expone /tmp en solo lectura para que el widget lea la carátula.
      "org.polyfrost.OneClient".Context.filesystems = [ "/tmp:ro" ];
    };
  };

  # Sober suele publicar el audio del juego a volumen completo. Dale un
  # volumen inicial perceptual del 10 % en cada stream nuevo, sin impedir que
  # el usuario lo cambie mientras juega. PipeWire representa el volumen con
  # curva cúbica, por eso 10 % equivale a 0.1³ = 0.001.
  services.pipewire.wireplumber.extraConfig."51-sober-volume" = {
    "stream.rules" = [
      {
        matches = [
          {
            "media.class" = "Stream/Output/Audio";
            "application.name" = "Sober";
          }
        ];
        actions.update-props = {
          "state.default-volume" = 0.001;
          # No restaures el volumen de la ejecución anterior: 10 % es el
          # punto de partida, no un limitador que persiga el control en vivo.
          "state.restore-props" = false;
        };
      }
    ];
  };

  environment.systemPackages = [
    dolphinForStreaming
    pkgs.heroic
    pkgs.lunar-client
  ];

  # El paddle L4 del GameSir G7 HE llega como BTN_WEST (308) en el nodo del
  # gamepad. Se reemite como F14 sin grabar el dispositivo, así que el juego
  # sigue viendo el botón original y puede remapearlo por su cuenta.
  # R4 no genera ningún evento con este firmware; no se puede mapear todavía.
  systemd.services.gamesir-g7-hotkey = {
    description = "Map GameSir G7 HE L4 paddle to F14";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-settle.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.callPackage ../../pkgs/gamesir-g7-hotkey { }}/bin/gamesir-g7-hotkey";
      Restart = "always";
      RestartSec = 2;
    };
  };

  # Reglas udev para mandos de juego (GameSir G7 HE y similares sobre hidraw)
  services.udev.extraRules = ''
    # GameSir-G7 HE Controller for Xbox (Vendor 3537, Product 1082)
    KERNEL=="hidraw*", ATTRS{idVendor}=="3537", MODE="0660", TAG+="uaccess"
    SUBSYSTEM=="input", ATTRS{idVendor}=="3537", MODE="0660", TAG+="uaccess"
  '';
}
