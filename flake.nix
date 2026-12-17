{
  description = "Configuración modular multi-host de NixOS — loon-flakes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Citron Nextendo: empaqueta los AppImages Linux oficiales en URLs
    # inmutables y expone un módulo NixOS reutilizable; no recompila Citron.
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
      # Pin al merge 042efea (limpieza CI fast-ci, PRs #34-36, run en verde):
      # rev cuyo run publicó port-0.1.15 en Cachix contra nixpkgs c8885d2.
      # La fuente Nix ya excluye workflows/docs, así que tocar el CI ya no
      # mueve el path; igual no flotar en rama.
      url = "github:loonbac/port/042efea79327f74d9ead6bed6a9612428865ba66";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # loon-launch: app launcher Rust/GTK4 (Super+Space, Super+B). Vive en su
    # propio repo para tener historia y cadencia propias. Canal movil: lo
    # avanza `nix flake update loon-launch` (o `rebuild update`), nunca un rev
    # fijado a mano.
    loon-launch = {
      # Pin al merge 7433712 (PR #35, receta verbatim, run en verde): rev cuyo
      # run publicó loon-launch-0.1.0 en Cachix contra nixpkgs c8885d2. Igual
      # que port: no flotar en rama, se mueve junto con nixpkgs (mismo PR) y
      # con cada merge que toque .github/ (cambia el store path).
      url = "github:loonbac/loon-launch/7433712dcee867a98e86bad4ec611344088e412a";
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
    # Antigravity (IDE + CLI `agy`) — flake que empaqueta ambos, actualizado
    # 3x/semana por su CI. El lock sigue upstream master; para avanzar:
    # `nix flake update antigravity-nix` (input nombrado, no mueve nixpkgs).
    # El IDE llega sin FHS (`google-antigravity-ide-no-fhs`); en nixpkgs va
    # semanas atrás (2.9.0 frente a 2.10.0 upstream el 2026-12-12).
    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Gestión declarativa de aplicaciones Flatpak (juegos de nixos-pc).
    nix-flatpak.url = "github:gmodena/nix-flatpak";
  };

  outputs = { self, nixpkgs, citron-nextendo, port, loon-launch, code-insiders-flake, antigravity-nix, nix-flatpak, helium-browser }:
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

      citronNextendoPackage = citron-nextendo.packages.${system}.default;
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
          helium-browser = helium-browser.packages.${system}.default;
          vscode-insiders = vscode-insiders;
          antigravity-cli = antigravity-nix.packages.${system}.google-antigravity-cli;
          antigravity-ide = antigravity-nix.packages.${system}.google-antigravity-ide-no-fhs;
          inherit citron-nextendo;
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
        niri-cycle = pkgs.callPackage ./pkgs/niri-cycle { };
        accent-wallpaper = pkgs.callPackage ./pkgs/accent-wallpaper { };
        mpvpaper-wallpaper = pkgs.callPackage ./pkgs/mpvpaper-wallpaper {
          accent-wallpaper = pkgs.callPackage ./pkgs/accent-wallpaper { };
        };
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
        # Lanza apps de Android (Waydroid) levantando contenedor+sesión bajo demanda.
        waydroid-app = pkgs.callPackage ./pkgs/waydroid-app { };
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
        pi-gpt-fast-mode-shared = gptFastModeShared;
        gentle-ai-bootstrap = gentleAiBootstrap;
        gentle-stack-update = gentleStackUpdate;
        # Fork de Citron Neo con juego online mediante Nextendo Network.
        citron-nextendo = citronNextendoPackage;
        citron-nextendo-v3 = citron-nextendo.packages.${system}.citron-nextendo-v3;
        veadotube-mini = veadotubeMiniPackage;
        obs-pwvideo = obsPwvideoPackage;
        cline = pkgs.callPackage ./pkgs/cline-launcher { };
        # Explorador de archivos nativo de Wayland, C++23/Meson (no está en nixpkgs).
        # Se publica en la caché binaria: ninguna máquina lo compila en local.
        luciole = pkgs.callPackage ./pkgs/luciole { };
        # Aurora: cliente de Steam nativo en Rust (sustituye a programs.steam en nixos-pc).
        aurora = pkgsUnfree.callPackage ./pkgs/aurora { };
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
        "loon-laptop" = mkHost "loon-laptop" [ ];
        # Sin lanzaboote: hosts/nixos-pc/eac.nix lo reemplaza por
        # systemd-boot directo con el binario firmado por la CA de CachyOS.
        # Importarlo dejaba UKIs huérfanas en la ESP (generaciones viejas
        # listadas como entradas fantasma junto al kernel EAC).
        "nixos-pc" = mkHost "nixos-pc" [
          citron-nextendo.nixosModules.default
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
          # Pruebas de los scripts node que genera gentle-ai-bootstrap. El
          # sandbox no trae `nix-store`, así que las referencias del paquete se
          # pasan ya calculadas por Nix.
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
