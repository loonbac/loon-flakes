# Aplicaciones de juegos exclusivas del PC de escritorio.
{ config, lib, pkgs, oneclient, ... }:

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
  # Aurora: cliente de juegos nativo en Rust.
  programs.aurora.enable = true;
  # Motor de Valve privado de Aurora (Proton/Steamworks) y mandos:
  hardware.graphics.enable32Bit = true;
  services.pipewire.alsa.support32Bit = true;
  hardware.steam-hardware.enable = true;
  # Sober, PokeMMO, Epic Games Launcher y Twintail Launcher se instalan desde
  # Flathub. Este módulo se importa solo en nixos-pc, por lo que ni Flatpak ni
  # estos juegos llegan a la laptop. Los runtimes GL/GL32 de NVIDIA se derivan
  # dinámicamente de `config.hardware.nvidia.package.version` para que Flatpak
  # nunca caiga en renderizado por CPU (`llvmpipe`) tras cambiar de versión de
  # driver.
  services.flatpak = {
    enable = true;
    packages = [
      "org.vinegarhq.Sober"
      "com.pokemmo.PokeMMO"
      "com.epicgames.launcher"
      "app.twintaillauncher.ttl"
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

      # Twintail solo declara `--socket=x11` en su manifest de Flathub. En niri
      # no hay XWayland corriendo, así que sin este socket la app falla al
      # arrancar (`Failed to initialize GTK`). El launcher usa Tauri/WebKitGTK,
      # que ya habla Wayland nativo: se añade el socket sin quitar x11.
      "app.twintaillauncher.ttl".Context.sockets = [ "wayland" ];

      # El disco de juegos (`~/Juegos`) no está entre los filesystems del
      # manifest. Sin este permiso el sandbox no lo ve y el botón "Change" de
      # la app no puede elegirlo como destino de instalación.
      "app.twintaillauncher.ttl".Context.filesystems = [ "~/Juegos" ];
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
    # Motor de Valve mínimo para Aurora: Steam oficial en disco (bootstrap,
    # Steamworks, Proton y runtime) sin entrada .desktop ni servicios propios.
    # Aurora reutiliza ~/.local/share/Steam; no se lanza el cliente de Valve.
    (pkgs.callPackage ../../pkgs/steam-minimal { })
    pkgs.lunar-client
    # OneClient (Polyfrost OneLauncher): paquete AppImage del flake de upstream,
    # ya integrado en el sistema (sin sandbox de Flatpak).
    oneclient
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
