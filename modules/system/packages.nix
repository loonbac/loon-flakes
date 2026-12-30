# Módulo "system/packages": catálogo de paquetes instalados a nivel de sistema
# y los runtimes de desarrollo que consumen. No define configuración del
# sistema: solo qué software global está disponible.
{ lib, pkgs, helium-browser, antigravity-cli, antigravity-ide, port, loonLaunch, ressyClips, hyperemia, ... }:
let
  accentWallpaper = pkgs.callPackage ../../pkgs/accent-wallpaper { };

  # Antigravity IDE (Electron) no identifica el keyring del sistema bajo
  # niri: XDG_CURRENT_DESKTOP=niri no es un entorno que su detección
  # reconozca (ni GNOME ni KDE) y aborta con "An OS keyring couldn't be
  # identified". gnome-keyring sí está activo y desbloqueado en la sesión
  # (services.gnome.gnome-keyring), así que se fuerza el backend con la
  # flag de Electron en el wrapper, sin tocar el paquete del flake.
  antigravityIde = pkgs.symlinkJoin {
    name = "antigravity-ide-gnome-keyring";
    paths = [ antigravity-ide ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/antigravity-ide --add-flags "--password-store=gnome-libsecret"
    '';
  };
  codexLatest = pkgs.writeShellApplication {
    name = "codex";
    runtimeInputs = [ pkgs.nodejs ];
    text = ''
      npm_prefix="$HOME/.npm-global"
      codex_bin="$npm_prefix/bin/codex"

      # No actualices la instalación global en cada arranque: reemplazar sus
      # archivos mientras otra sesión está abierta puede retirar temporalmente
      # binarios auxiliares como codex-code-mode-host.
      if [ ! -x "$codex_bin" ]; then
        if ! npm install --global --prefix "$npm_prefix" \
          --no-audit --no-fund --loglevel=error @openai/codex@latest >/dev/null; then
          echo "codex: failed to install @openai/codex@latest" >&2
          exit 1
        fi
      fi

      exec "$codex_bin" "$@"
    '';
  };

  # Runtimes y outputs de desarrollo requeridos por Tauri/WebKitGTK. Los
  # outputs dev aportan los headers y archivos .pc que consulta pkg-config.
  tauriPackages = with pkgs; [
    webkitgtk_4_1
    gtk3
    libsoup_3
    glib
    cairo
    pango
    gdk-pixbuf
    atk
    librsvg
    dbus
    wayland
    libxkbcommon
    libayatana-appindicator
    glib-networking
    gsettings-desktop-schemas
    libglvnd
    mesa
    libx11
    libxcursor
    libxi
    libxrandr
    libxext
    libxfixes
    libxcomposite
    libxdamage
    libxrender
  ];
  tauriDevelopmentPackages = map lib.getDev (lib.closePropagation tauriPackages);
in
{
  # ---- Paquetes instalados a nivel de sistema ----
  environment.systemPackages = with pkgs; [
    # Agrega aquí paquetes globales: `nix search nixos <paquete>` para encontrar.
    # Los demos de GTK3 (demo, widget factory, icon browser) vienen dentro
    # de gtk+3 (dependencia de medio sistema) y ensucian el launcher: se
    # sombrean sus .desktop con NoDisplay=true, que gana por prioridad en
    # el perfil del sistema. Los binarios siguen disponibles para desarrollo.
    (lib.hiPrio (pkgs.runCommand "gtk3-demos-ocultos" { } ''
      mkdir -p $out/share/applications
      for f in gtk3-demo gtk3-widget-factory gtk3-icon-browser; do
        sed 's/^\[Desktop Entry\]$/[Desktop Entry]\nNoDisplay=true/' \
          ${pkgs.gtk3}/share/applications/$f.desktop \
          > $out/share/applications/$f.desktop
      done
    ''))
    git
    gh
    # Google Cloud CLI. Da `gcloud` (con `gsutil` y `bq`), que es lo que hace
    # falta para `gcloud auth application-default login`: el archivo
    # application_default_credentials.json que genera (tipo authorized_user) es
    # el que consumen los MCP de Google, como gsc-korosoft. La derivación base
    # no instala componentes opcionales; si algún día hacen falta (kubectl,
    # alpha/beta, gcloud-crc32c) se añaden con `withExtraComponents`, no con un
    # pin de versión. El wrapper del paquete no fija CLOUDSDK_CONFIG, así que
    # las credenciales quedan en ~/.config/gcloud (ruta que google-auth busca).
    google-cloud-sdk
    btop
    bat                # alternativa moderna a cat con resaltado de sintaxis
    libsecret          # secret-tool CLI para apps que usan Secret Service (ej. andes CLI)
    rclone             # montaje de Google Drive como unidad de red (servicio en session-services)
    poppler-utils      # pdftotext, pdfinfo, etc.
    pandoc             # conversión entre Markdown, HTML, PDF y DOCX
    wkhtmltopdf        # motor HTML-a-PDF usado por pandoc con --pdf-engine
    python3            # intérprete de Python
    uv                 # gestor de Python (venv + paquetes)
    fastfetch
    ghostty
    # PORT: terminal con GPUI y sistema de plugins. Llega ya resuelto desde
    # `specialArgs`, como el resto de paquetes externos del flake.
    port
    ressyClips         # clips de pantalla por voz (TUI + daemon); wrapper con wf-recorder/whisper-cpp/ffmpeg
    nodejs
    pnpm
    bubblewrap         # sandbox Linux usado por Codex (`bwrap` en PATH)
    jq                 # requisito de codex-advisor
    ripgrep            # requisito de codex-advisor (`rg`)
    go
    gnumake            # comando `make`
    gcc
    # Toolchain Rust y caché de artefactos: viven en modules/programs/rust,
    # que instala el `cargo` del PATH (wrapper) y sus componentes.
    pkg-config         # detección de libs nativas (openssl, libpq) en builds Rust
    openssl            # deps de openssl-sys (mdm-gestor usa jsonwebtoken/sqlx)
    openssl.dev        # .pc files de OpenSSL para pkg-config en builds Rust
    libpq              # deps de pq-sys (sqlx + postgres)
    # Claude Code NO se declara aquí a propósito. Su binario lo instala el
    # instalador oficial (https://claude.ai/install.sh) en ~/.local/bin, que
    # salta a la última versión el mismo día que se publica; el paquete de
    # nixpkgs va semanas atrás (2.1.223 frente a 2.1.318 el 2026-11-04) y,
    # como el perfil del sistema va antes en el PATH, tapaba esa instalación:
    # instalar la nueva no cambiaba nada porque nunca ganaba. Si alguna unidad
    # de sistema necesita el binario, se declara en esa unidad, no aquí.
    helium-browser
    antigravityIde
    antigravity-cli
    grok-cli
    codexLatest
    (pkgs.callPackage ../../pkgs/cline-launcher { })
    zoom-us
    prismlauncher
    # Moonlight: cliente de streaming remoto (Sunshine/GameStream) para
    # ver y controlar el PC desde otros dispositivos.
    moonlight-qt
    # ONLYOFFICE: usa el X11 display :0 del xwayland-satellite nativo de niri
    # (su Qt embebido no soporta Wayland; niri exporta DISPLAY=:0 a la sesión).
    # El paquete original trae su .desktop para que aparezca en loon-launch.
    onlyoffice-desktopeditors
    notepad-next      # editor de texto gráfico multiplataforma
    audacity            # editor de audio con UI gráfica
    # XWayland rootless: display X11 para apps que solo soportan X11/Qt-xcb
    # (ONLYOFFICE incluye Qt embebido sin soporte Wayland). niri lo lanza
    # automáticamente (socket activation, display :0) si está en PATH.
    xwayland-satellite
    # fish no se declara aquí: lo instala `programs.fish` (modules/programs/fish)
    # y, además, `users.users.<tu-usuario>.shell`. Una sola dueña por paquete.
    psmisc             # killall, pstree, fuser
    yazi
    # Navegación con wrap entre workspaces (Super+Left/Right).
    (pkgs.callPackage ../../pkgs/niri-cycle { })
    # App launcher custom (Super+Space en niri). Llega desde su propio flake
    # como specialArg, no desde pkgs/ de este repo.
    loonLaunch
    # Comando custom del flake: `rebuild` reconstruye esta config.
    (import ../../pkgs/rebuild { inherit pkgs lib; })
    # Herramienta de diferencia de versiones Nix/NixOS.
    nvd
    # Linters CLI para Nix y scripts shell (usados por el agente al editar).
    statix
    deadnix
    shellcheck
    # Gestor y comprobador de actualizaciones custom en segundo plano.
    (pkgs.callPackage ../../pkgs/nixos-updates { })
        # Toggle de autenticación SSH: `nixos-ssh` pregunta password/cert
        # y aplica la config (misma lógica que el comando `rebuild`).
        (pkgs.callPackage ../../pkgs/nixos-ssh { })
        # Alertas de batería baja crítica (<=10%)
        libnotify
        (pkgs.callPackage ../../pkgs/battery-notify { })
    vlc
    # Acento dinámico: extrae el color del wallpaper para niri/loon-bar.
    accentWallpaper
    ffmpeg
    # Separación local de voces con RoFormer/CUDA. Los pesos quedan fuera del
    # store, en ~/Proyectos/separador-vocal/modelos, y se cargan sólo al usarlo.
    (pkgs.callPackage ../../pkgs/karaoke-separator { })
    imagemagick
    # Script para gestionar el fondo animado (Super+B en niri).
    # Script para el fondo estático del backdrop (Hyperemia, transiciones animadas).
    (pkgs.callPackage ../../pkgs/niri-backdrop {
      accent-wallpaper = accentWallpaper;
      inherit hyperemia;
    })
    # Daemon de wallpaper estatico con transiciones (usado por niri-backdrop).
    hyperemia
    # Shim mpvpaper-wallpaper sobre hyperemia-video: el picker de loon-launch
    # sigue llamando ese nombre para los videos animados.
    (pkgs.callPackage ../../pkgs/hyperemia-video-shim {
      accent-wallpaper = accentWallpaper;
      inherit hyperemia;
    })
    # Prompt personalizado para fish (oh-my-posh).
    oh-my-posh
    # Portapapeles Wayland persistente: sin esto, el contenido se pierde al
    # cerrar la app dueña (p. ej. la UI de captura de niri). wl-clip-persist
    # mantiene el contenido cuando el dueño desaparece.
    wl-clipboard
    wl-clip-persist
    cliphist
    fuzzel             # picker del historial de portapapeles (Super+Shift+V)
    # Tema de cursor por defecto: Win11OSX (Xcursor nativo, compatible Linux).
    (pkgs.callPackage ../../pkgs/win11osx-cursor { })

    # ---- Utilidades de diagnóstico de hardware/drivers ----
    # Para verificar que los drivers (GPU/VA-API, WiFi, etc.) funcionan.
    libva-utils        # vainfo: estado de la aceleración VA-API (GPU Intel)
    pciutils           # lspci: dispositivos PCI (GPU, WiFi, audio)
    usbutils           # lsusb: dispositivos USB
    dmidecode          # información DMI/BIOS del equipo
    inxi               # resumen completo de hardware y sistema
    lshw               # listado detallado de hardware
    iw                 # estado y configuración de interfaces WiFi
  ] ++ tauriPackages ++ tauriDevelopmentPackages;
}
