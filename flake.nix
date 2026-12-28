{
  description = "Configuración modular multi-host de NixOS — loon-flakes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # PORT: terminal con GPUI y sistema de plugins. Canal movil: la rama publicada
    # en GitHub, para que `nix flake update` (y por tanto `rebuild update`) la
    # avance. Para probar cambios locales sin commitear se sobrescribe el input
    # con --override-input (ver AGENTS.md): dejar el input apuntando a una copia
    # local sucia impide que Nix escriba el flake.lock y congela TODAS las
    # actualizaciones del sistema.
    port = {
      # Canal móvil: la rama por defecto del repo, para que `nix flake update`
      # (y por tanto `rebuild update`) la avance. El lock guarda el commit
      # concreto, así que el build sigue siendo reproducible.
      url = "github:loonbac/port/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # loon-launch: app launcher Rust/GTK4 (Super+Space, Super+B). Vive en su
    # propio repo para tener historia y cadencia propias. Canal movil: lo
    # avanza `nix flake update loon-launch` (o `rebuild update`), nunca un rev
    # fijado a mano.
    loon-launch = {
      url = "github:loonbac/loon-launch/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Helium Browser (no está en nixpkgs; navegador enfocado en privacidad basado en Chromium).
    helium-browser = {
      url = "github:schembriaiden/helium-browser-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Antigravity (IDE + CLI `agy`) — flake que empaqueta ambos, actualizado
    # 3x/semana por su CI. El lock sigue upstream master; para avanzar:
    # `nix flake update antigravity-nix` (input nombrado, no mueve nixpkgs).
    # El IDE llega sin FHS (`google-antigravity-ide-no-fhs`); en nixpkgs va
    # semanas atrás (2.9.0 frente a 2.10.0 upstream el 2026-12-12).
    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # OneClient (Polyfrost OneLauncher): upstream publica su propio flake Nix y
    # lo actualiza solo (`.github/workflows/nix-updater.yml`, cada 6 h). Canal
    # movil: `nix flake update oneclient` / `rebuild update`.
    oneclient = {
      url = "github:Polyfrost/OneLauncher";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Gestión declarativa de aplicaciones Flatpak (juegos de nixos-pc).
    nix-flatpak.url = "github:gmodena/nix-flatpak";
    # Luciole (explorador de archivos Wayland): input movil, se actualiza con
    # `nix flake update` / `rebuild update` como el resto de apps del flake.
    luciole = {
      url = "github:noctalia-dev/luciole";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # ressy-clips: clips de pantalla por voz con TUI + daemon, flake propio
    # (buildGoModule con wrapper que trae wf-recorder/whisper-cpp/ffmpeg).
    # Canal móvil: `nix flake update ressy-clips` / `rebuild update`.
    ressy-clips = {
      url = "github:loonbac/ressy-clips";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Hyperemia: daemon de wallpaper (Blood + Rust minimo) del fondo estatico;
    # reemplaza a awww en niri-backdrop. Canal movil por rama del repo propio:
    # se avanza con `nix flake update hyperemia` (input nombrado).
    hyperemia = {
      url = "github:loonbac/Hyperemia?ref=wallpaper-daemon";
    };
  };

  outputs = { self, nixpkgs, port, loon-launch, antigravity-nix, nix-flatpak, helium-browser, luciole, oneclient, ressy-clips, hyperemia }:
    let
      system = "x86_64-linux";
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      pkgsUnfree = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

      # Gentle-AI stack: Nix owns stable launchers and configuration; the
      # user-writable Pi installation owns its own updates and gentle-pi's
      # verified, version-matched Gentle AI runtime.
      piLauncher = pkgs.callPackage ./pkgs/pi-launcher { };
      gentleAiLauncher = pkgs.callPackage ./pkgs/gentle-ai-launcher { };
      gentleAiRuntimeUpdater = pkgs.callPackage ./pkgs/gentle-ai-runtime-updater { };
      engramUpdater = pkgs.callPackage ./pkgs/engram-updater { };
      engramLauncher = pkgs.callPackage ./pkgs/engram-launcher {
        inherit engramUpdater;
      };
      piCompactionThreshold = pkgs.callPackage ./pkgs/pi-compaction-threshold { };
      gentleAiBootstrap = pkgs.callPackage ./pkgs/gentle-ai-bootstrap {
        inherit
          piLauncher
          piCompactionThreshold
          gentleAiLauncher
          gentleAiRuntimeUpdater
          engramLauncher
          ;
      };
      gentleStackUpdate = pkgs.callPackage ./pkgs/gentle-stack-update {
        inherit piLauncher gentleAiLauncher gentleAiRuntimeUpdater engramLauncher;
        gentleAiBootstrap = gentleAiBootstrap;
      };
      piSshClipboard = pkgs.callPackage ./pkgs/pi-ssh-clipboard { };
      # Wrapper de `cargo`: mueve `target/` a un caché por workspace fuera del
      # repositorio. Lo instala modules/programs/rust.
      cargoTargetCache = pkgs.callPackage ./pkgs/cargo-target-cache { };
      # El launcher ya no vive en este repo: llega desde su propio flake. Se
      # resuelve una sola vez y se comparte con los paquetes y con los modulos
      # (via specialArgs), igual que `port`.
      loonLaunch = loon-launch.packages.${system}.default;

      obsPwvideoPackage = pkgs.callPackage ./pkgs/obs-pwvideo { };

      # "compilación final": como `cargo build` junta todos los crates,
      # aquí juntamos hosts + módulos en una configuración completa.
      # `specialArgs` pasa paquetes de otros flakes (helium-browser) a los módulos.
      mkHost = hostName: hostModules: lib.nixosSystem {
        inherit system;
        specialArgs = {
          helium-browser = helium-browser.packages.${system}.default;
          # Fuente de Luciole (input movil del flake) para el recetario local.
          lucioleSrc = luciole;
          antigravity-cli = antigravity-nix.packages.${system}.google-antigravity-cli;
          antigravity-ide = antigravity-nix.packages.${system}.google-antigravity-ide-no-fhs;
          # PORT llega como paquete ya resuelto: el modulo no debe conocer
          # inputs del flake ni llamar a getFlake, que exigiria --impure.
          port = port.packages.${system}.default;
          # Hyperemia (daemon de wallpaper) llega ya empaquetado por su flake.
          hyperemia = hyperemia.packages.${system}.hyperemia;
          # ressy-clips llega ya empaquetado por su flake (wrapper con deps).
          ressyClips = ressy-clips.packages.${system}.default;
          # OneClient llega ya empaquetado por el flake de upstream (AppImage
          # nativo); el modulo/host no conoce inputs del flake.
          oneclient = oneclient.packages.${system}.default;
          inherit loonLaunch;
        };
        modules = [
          ./hosts/${hostName}
          ./modules
          ressy-clips.nixosModules.default
        ] ++ hostModules;
      };

      # `checks`: un check por host que solo *evalúa* su configuración.
      #
      # Forzamos el `drvPath` del toplevel del sistema, lo que evalúa la
      # configuración completa (módulos, tipos, aserciones y `imports`) y
      # volcamos el resultado en una derivación trivial. Así `nix flake check`
      # detecta errores de evaluación sin compilar dos sistemas NixOS.
      #
      # `unsafeDiscardStringContext` es deliberado: sin él la cadena del
      # `drvPath` arrastraría el contexto de derivación y el check heredaría
      # el toplevel como dependencia de build, de modo que `nix flake check`
      # terminaría construyendo los dos sistemas. Al descartarlo, el check
      # fuerza la evaluación igual, pero se construye en milisegundos.
      #
      # Ejecutar: `nix flake check --no-build` (evalúa ambos hosts sin
      # construir nada). Sin ese flag, `nix flake check` construye además los
      # toplevels de `nixosConfigurations` y los paquetes del flake, que es el
      # comportamiento propio de ese comando y no algo que introduzcan estos
      # checks.
      hostEvalCheck = hostName:
        pkgs.runCommand "eval-${hostName}" { } ''
          echo ${lib.escapeShellArg (builtins.unsafeDiscardStringContext
            self.nixosConfigurations.${hostName}.config.system.build.toplevel.drvPath)} > $out
        '';
    in
    {
      # Paquetes custom del flake (el "workspace" de binarios propios).
      packages.${system} = {
        rebuild = pkgs.callPackage ./pkgs/rebuild { };
        # Reexportado desde su flake: mantiene `nix build .#loon-launch` y la
        # cache binaria de CI apuntando a la derivacion real.
        loon-launch = loonLaunch;
        # Cliente nativo de YouTube Music: launcher estable que descarga la
        # portable oficial al home en el primer arranque. Ver pkgs/ytm-rs.
        ytm-rs = pkgs.callPackage ./pkgs/ytm-rs { };
        niri-cycle = pkgs.callPackage ./pkgs/niri-cycle { };
        accent-wallpaper = pkgs.callPackage ./pkgs/accent-wallpaper { };
        wallpaper-1080p = pkgs.callPackage ./pkgs/wallpaper-1080p { };
        mpvpaper-wallpaper = pkgs.callPackage ./pkgs/mpvpaper-wallpaper {
          accent-wallpaper = pkgs.callPackage ./pkgs/accent-wallpaper { };
        };
        # Tema de cursor Win11OSX (Xcursor nativo de Linux).
        win11osx-cursor = pkgs.callPackage ./pkgs/win11osx-cursor { };
        helium-browser = helium-browser.packages.${system}.default;
        nixos-updates = pkgs.callPackage ./pkgs/nixos-updates { };
        nixos-ssh = pkgs.callPackage ./pkgs/nixos-ssh { };
        # La TUI de port tal como la usa el sistema. Se declara aquí para que la
        # caché binaria (Cachix) publique exactamente esta derivación: el flake
        # de port sigue nuestro nixpkgs, así que el store path coincide con el
        # que evalúa el sistema y se descarga en vez de compilar.
        port = port.packages.${system}.default;
        # Notificador de batería baja crítica (<=10%)
        battery-notify = pkgs.callPackage ./pkgs/battery-notify { };
        # Control de brillo con suelo mínimo del 10% remapeado a 0%
        screen-brightness = pkgs.callPackage ./pkgs/screen-brightness { };
        gentle-ai = gentleAiLauncher;
        gentle-ai-runtime-update = gentleAiRuntimeUpdater;
        engram = engramLauncher;
        engram-update = engramUpdater;
        gga = pkgs.callPackage ./pkgs/gga { };
        pi = piLauncher;
        pi-ssh-clipboard = piSshClipboard;
        # `cargo` con el caché de artefactos por workspace (ver modules/programs/rust).
        cargo-target-cache = cargoTargetCache;
        gentle-ai-bootstrap = gentleAiBootstrap;
        gentle-stack-update = gentleStackUpdate;
        obs-pwvideo = obsPwvideoPackage;
        cline = pkgs.callPackage ./pkgs/cline-launcher { };
        # Explorador de archivos nativo de Wayland, C++23/Meson (no está en nixpkgs).
        # Se publica en la caché binaria: ninguna máquina lo compila en local.
        luciole = pkgs.callPackage ./pkgs/luciole { src = luciole; };
        # Aurora: cliente de Steam nativo en Rust (sustituye a programs.steam en nixos-pc).
        aurora = pkgsUnfree.callPackage ./pkgs/aurora {
          nativeCompat = pkgsUnfree.callPackage ./pkgs/aurora-native-compat { };
        };
      };

      nixosConfigurations = {
        "loon-laptop" = mkHost "loon-laptop" [ ];
        # systemd-boot directo con el binario firmado por la CA de CachyOS
        # (hosts/nixos-pc/eac.nix). Sin UKIs: las generaciones viejas quedaban
        # como entradas fantasma en la ESP junto al kernel EAC.
        "nixos-pc" = mkHost "nixos-pc" [
          nix-flatpak.nixosModules.nix-flatpak
        ];
        # Para tu propia máquina: copia `hosts/ejemplo/` a `hosts/<tu-host>/`,
        # genera su hardware-configuration y declara aquí una línea igual que
        # las de arriba. Ver «Clonar este flake para tu propia máquina» en el
        # README. `hosts/ejemplo/` no se declara a propósito: es plantilla, no
        # un host evaluable.
        # "mi-pc" = mkHost "mi-pc" [ ];
      };

      # Un check de evaluación por cada host declarado arriba (una sola
      # fuente para los nombres); más las pruebas enfocadas del wrapper de
      # `cargo`, que se construyen en segundos y no tocan el sistema.
      # Ver `hostEvalCheck` en el `let`.
      checks.${system} =
        lib.genAttrs (builtins.attrNames self.nixosConfigurations) hostEvalCheck
        // {
          cargo-target-cache = cargoTargetCache.tests.focused;
          mpvpaper-wallpaper = self.packages.${system}.mpvpaper-wallpaper.tests.focused;
          moonlight-power = (pkgs.callPackage ./pkgs/moonlight-power {
            inherit loonLaunch;
            hyperemia = hyperemia.packages.${system}.hyperemia;
          }).tests.focused;
          laptop-power-profile = (pkgs.callPackage ./pkgs/laptop-power-profile { }).tests.focused;
          host-health = (pkgs.callPackage ./pkgs/host-health { }).tests.focused;
          remote-launch = (pkgs.callPackage ./pkgs/remote-launch { }).tests.focused;
          # Pruebas de los scripts node que genera gentle-ai-bootstrap. El
          # sandbox no trae `nix-store`, así que las referencias del paquete se
          # pasan ya calculadas por Nix.
          pi-compaction-threshold-tests = pkgs.runCommand "pi-compaction-threshold-tests" {
            nativeBuildInputs = [ pkgs.nodejs ];
          } ''
            cp ${./pkgs/pi-compaction-threshold/sync.test.mjs} sync.test.mjs
            cp ${./pkgs/pi-compaction-threshold/sync.mjs} sync.mjs
            node --test sync.test.mjs
            touch $out
          '';
          equibop-voice-normalizer-tests = pkgs.runCommand "equibop-voice-normalizer-tests" {
            nativeBuildInputs = [ pkgs.nodejs ];
          } ''
            cp ${./pkgs/equibop-voice-normalizer/normalizer.test.cjs} normalizer.test.cjs
            cp ${./pkgs/equibop-voice-normalizer/audio.js} audio.js
            cp ${./pkgs/equibop-voice-normalizer/worklet.js} worklet.js
            node --test normalizer.test.cjs
            touch $out
          '';
          # El guardian de la barra vive dentro de la configuracion QML, asi que
          # cubre tambien una copia suelta lanzada a mano con otra ruta.
          quickshell-guard-tests = pkgs.runCommand "quickshell-guard-tests" {
            nativeBuildInputs = [ pkgs.bash pkgs.coreutils ];
          } ''
            cp ${./modules/programs/quickshell/loonbar/guard.sh} guard.sh
            cp ${./modules/programs/quickshell/loonbar/guard-test.sh} guard-test.sh
            bash guard-test.sh
            touch $out
          '';
          gentle-ai-bootstrap-tests = pkgs.runCommand "gentle-ai-bootstrap-tests" {
            nativeBuildInputs = [ pkgs.nodejs ];
          } ''
            cp -r ${./pkgs/gentle-ai-bootstrap/tests} tests
            cp ${./pkgs/gentle-ai-bootstrap/mcp-on-demand.mjs} mcp-on-demand.mjs
            export GENTLE_AI_BOOTSTRAP_OUT=${gentleAiBootstrap}
            export GENTLE_AI_BOOTSTRAP_REFS="${lib.concatStringsSep " " gentleAiBootstrap.references}"
            node --test tests/mcp-on-demand.test.mjs tests/merge-pi-settings.test.mjs
            touch $out
          '';
        };
    };
}
