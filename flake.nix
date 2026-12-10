{
  description = "Configuración modular multi-host de NixOS — loon-flakes";

  inputs = {
    # OpenCode V2: nixos-26.05 aun publica la rama 1.x, asi que el CLI sale
    # de este canal movil. Sin `follows`: si lo tuviera heredaria el nixpkgs
    # del sistema y volveria a la 1.x.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Citron Nextendo: input declarado pero SIN usar. Su paquete y su módulo
    # apuntan a fetchurl fijos muertos (icono y reglas udev: 404 en el rev
    # anclado, 403 de Cloudflare en el último), así que el emulador se instala
    # desde `pkgs/citron-nextendo` (launcher mutable que baja el AppImage y
    # aporta esos dos archivos). Se conserva el input para poder volver a él
    # cuando su empaquetador republique los archivos: decisión aparte.
    citron-nextendo = {
      url = "github:loonbac/citron-nextendo-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # PORT: terminal con GPUI y sistema de plugins. Canal movil: la rama publicada
    # en GitHub, para que `nix flake update` (y por tanto `rebuild update`) la
    # avance. Para probar cambios locales sin commitear se sobrescribe el input
    # con --override-input (ver AGENTS.md): dejar el input apuntando a una copia
    # local sucia impide que Nix escriba el flake.lock y congela TODAS las
    # actualizaciones del sistema.
    port = {
      url = "github:loonbac/port";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # loon-launch: app launcher Rust/GTK4 (Super+Space, Super+B). Vive en su
    # propio repo para tener historia y cadencia propias. Canal movil: lo
    # avanza `nix flake update loon-launch` (o `rebuild update`), nunca un rev
    # fijado a mano.
    loon-launch = {
      url = "github:loonbac/loon-launch";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Helium Browser (no está en nixpkgs; navegador enfocado en privacidad basado en Chromium).
    helium-browser = {
      url = "github:schembriaiden/helium-browser-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # VS Code Insiders (no está en nixpkgs; flake que lo empaqueta al día).
    code-insiders-flake = {
      url = "github:iosmanthus/code-insiders-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Antigravity CLI (`agy`) — no está en nixpkgs; flake que empaqueta
    # la app y el CLI de Google Antigravity, actualizado 3x/semana por su CI.
    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, citron-nextendo, port, loon-launch, code-insiders-flake, antigravity-nix, helium-browser, nixpkgs-unstable }:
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
      gptFastModeShared = pkgs.callPackage ./pkgs/pi/gpt-fast-mode-shared { };
      piCompactionThreshold = pkgs.callPackage ./pkgs/pi-compaction-threshold { };
      gentleAiBootstrap = pkgs.callPackage ./pkgs/gentle-ai-bootstrap {
        inherit
          piLauncher
          piCompactionThreshold
          gentleAiLauncher
          gentleAiRuntimeUpdater
          engramLauncher
          gptFastModeShared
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

      # VS Code Insiders: el flake upstream solo provee el meta.json
      # (version + sha256 + url del tarball actualizado a diario por su CI).
      # En Linux, nixpkgs parchea el ripgrep del tarball (rm + ln o chmod),
      # pero Insiders no lo trae en esa ruta y el patchPhase falla.
      # Insiders ya incluye su propio ripgrep funcional, así que lo anulamos.
      vscode-insiders = let
        meta = builtins.fromJSON (
          builtins.readFile "${code-insiders-flake}/meta.json"
        );
      in
        (pkgs.vscode.override {
          isInsiders = true;
          useVSCodeRipgrep = true;
        }).overrideAttrs
          (oldAttrs: {
            pname = "vscode-insiders";
            src = builtins.fetchurl {
              url = meta.url;
              sha256 = meta.sha256;
            };
            version = meta.version;
            meta.mainProgram = "code-insiders";
            # Anular fases de nixpkgs que asumen una estructura que Insiders
            # no trae: el patchPhase (ripgrep) y el postFixup (vsce-sign)
            # fallan porque esos binarios no existen en el tarball de Insiders.
            patchPhase = "true";
            postFixup = "true";
          });

      # Aliases de compatibilidad del input externo: se mantienen exportados
      # (evalúan sin descargar nada) aunque el host use nuestro launcher.
      citronNextendoOverlay = citron-nextendo.overlays.default;
      citronNextendoModule = citron-nextendo.nixosModules.default;

      veadotubeMiniPackage = pkgsUnfree.callPackage ./pkgs/veadotube-mini { };
      veadotubeMiniOverlay = final: _prev: {
        veadotube-mini = final.callPackage ./pkgs/veadotube-mini { };
      };
      veadotubeMiniModule = ./modules/programs/veadotube-mini;

      obsPwvideoPackage = pkgs.callPackage ./pkgs/obs-pwvideo { };
      obsPwvideoOverlay = final: _prev: {
        obs-pwvideo = final.callPackage ./pkgs/obs-pwvideo { };
      };
      obsPwvideoModule = ./modules/programs/obs-pwvideo;

      # "compilación final": como `cargo build` junta todos los crates,
      # aquí juntamos hosts + módulos en una configuración completa.
      # `specialArgs` pasa paquetes de otros flakes (helium-browser) a los módulos.
      mkHost = hostName: hostModules: lib.nixosSystem {
        inherit system;
        specialArgs = {
          # OpenCode V2 desde el canal unstable (ver el input). El nombre
          # declara el argumento del modulo y, dentro de `with pkgs;`, gana
          # sobre pkgs.opencode de 26.05.
          opencode = nixpkgs-unstable.legacyPackages.${system}.opencode;
          helium-browser = helium-browser.packages.${system}.default;
          vscode-insiders = vscode-insiders;
          inherit citron-nextendo;
          antigravity-cli = antigravity-nix.packages.${system}.google-antigravity-cli;
          # PORT llega como paquete ya resuelto: el modulo no debe conocer
          # inputs del flake ni llamar a getFlake, que exigiria --impure.
          port = port.packages.${system}.default;
          inherit loonLaunch;
        };
        modules = [
          ./hosts/${hostName}
          ./modules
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
        # portable oficial al home en el primer arranque (sustituye a Pear
        # Desktop). Ver pkgs/ytm-rs.
        ytm-rs = pkgs.callPackage ./pkgs/ytm-rs { };
        niri-cycle = pkgs.callPackage ./pkgs/niri-cycle { };
        accent-wallpaper = pkgs.callPackage ./pkgs/accent-wallpaper { };
        mpvpaper-wallpaper = pkgs.callPackage ./pkgs/mpvpaper-wallpaper {
          accent-wallpaper = pkgs.callPackage ./pkgs/accent-wallpaper { };
        };
        niri-wallpaper-visibility = pkgs.callPackage ./pkgs/niri-wallpaper-visibility { };
        # Tema de cursor Win11OSX (Xcursor nativo de Linux).
        win11osx-cursor = pkgs.callPackage ./pkgs/win11osx-cursor { };
        vscode-insiders = vscode-insiders;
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
        # Esquema de botones de xpad para el mando Xbox por Bluetooth
        # (045E:02FD), que `hid-generic` numera mal. Ver modules/programs/xbox-bt-remap.
        xbox-bt-remap = pkgs.callPackage ./pkgs/xbox-bt-remap { };
        # Perfil del mando de Lichii/Eden: el emulador reescribe sus bindings al
        # cerrar, así que un servicio de usuario reaplica el perfil cuando el
        # archivo cambia. Ver modules/programs/lichii-pad-profile.
        lichii-pad-profile = pkgs.callPackage ./pkgs/lichii-pad-profile { };
        # Editor de vídeo no lineal en Rust: mismo esquema de launcher mutable.
        filmcraft = pkgs.callPackage ./pkgs/filmcraft { };
        # Emulador de Switch y Switch 2: launcher mutable (AppImage en el home).
        lichii = pkgs.callPackage ./pkgs/lichii { };
        # Ryujinx con los servidores de Nextendo: tarball portable mutable,
        # descargado al home por el lanzador (nunca versionado en el repo).
        nextendo = pkgs.callPackage ./pkgs/nextendo { };
        gentle-ai = gentleAiLauncher;
        gentle-ai-runtime-update = gentleAiRuntimeUpdater;
        engram = engramLauncher;
        engram-update = engramUpdater;
        gga = pkgs.callPackage ./pkgs/gga { };
        pi = piLauncher;
        pi-ssh-clipboard = piSshClipboard;
        # `cargo` con el caché de artefactos por workspace (ver modules/programs/rust).
        cargo-target-cache = cargoTargetCache;
        pi-gpt-fast-mode-shared = gptFastModeShared;
        gentle-ai-bootstrap = gentleAiBootstrap;
        gentle-stack-update = gentleStackUpdate;
        # Fork de Citron Neo con juego online mediante Nextendo Network: launcher
        # mutable propio (AppImage en el home), ver pkgs/citron-nextendo.
        citron-nextendo = pkgs.callPackage ./pkgs/citron-nextendo { };
        # Mismo launcher: instala el AppImage `x86_64_v3` (Zen 3 / AVX2).
        citron-nextendo-v3 = pkgs.callPackage ./pkgs/citron-nextendo { };
        veadotube-mini = veadotubeMiniPackage;
        obs-pwvideo = obsPwvideoPackage;
        cline = pkgs.callPackage ./pkgs/cline-launcher { };
        # Explorador de archivos GPUI/Wayland (no está en nixpkgs).
        omafiles = pkgs.callPackage ./pkgs/omafiles { };
        # Launcher de juegos anime (Tauri/WebKitGTK) empaquetado desde su .deb oficial.
        twintaillauncher = pkgs.callPackage ./pkgs/twintaillauncher { };
        # Open Video Downloader (youtube-dl-gui): GUI de yt-dlp como launcher
        # mutable. Nix instala comando, .desktop e iconos; el AppImage se
        # descarga al home solo si falta y no se toca en un rebuild.
        open-video-downloader = pkgs.callPackage ./pkgs/open-video-downloader { };
      };

      overlays = {
        citron-nextendo = citronNextendoOverlay;
        veadotube-mini = veadotubeMiniOverlay;
        obs-pwvideo = obsPwvideoOverlay;
        default = lib.composeManyExtensions [
          citronNextendoOverlay
          veadotubeMiniOverlay
          obsPwvideoOverlay
        ];
      };

      nixosModules = {
        citron-nextendo = citronNextendoModule;
        veadotube-mini = veadotubeMiniModule;
        obs-pwvideo = obsPwvideoModule;
      };

      nixosConfigurations = {
        "saitina" = mkHost "saitina" [ ];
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
          niri-wallpaper-visibility = self.packages.${system}.niri-wallpaper-visibility.tests.focused;
          # omafiles: comprueba que el wrapper deja libwayland-client al
          # alcance del dlopen de GPUI. Sin eso el binario compila y luego
          # aborta con NoWaylandLib, cosa que ni el build ni la eval detectan.
          omafiles = self.packages.${system}.omafiles.tests.smoke;
        };
    };
}
