# Módulo "system/packages": catálogo de paquetes instalados a nivel de sistema
# y los runtimes de desarrollo que consumen. No define configuración del
# sistema: solo qué software global está disponible.
{ lib, pkgs, helium-browser, vscode-insiders, antigravity-cli, port, loonLaunch, opencode, ... }:
let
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
    # OpenCode V2: llega por specialArgs desde el input nixpkgs-unstable
    # (el canal del sistema aun no publica la 2.x). Sin pin manual.
    opencode
    # Explorador de archivos: el bind Super+E de niri hace spawn "nautilus".
    nautilus
    # Agrega aquí paquetes globales: `nix search nixos <paquete>` para encontrar.
    git
    gh
    # Utilidades base de la línea de comandos que el fork declara en el
    # catálogo: sin ellas hay que recurrir a `nix shell` para lo cotidiano.
    curl
    wget
    unzip
    file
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
    # Navegador por defecto: Helium (BROWSER y los MIME de theme.nix).
    # Zen Browser, Chromium y Google Chrome se retiraron el 2026-11-10.
    helium-browser
    # Firefox: el fork lo declara en el catálogo para que loon-launch pueda
    # lanzarlo sin fallar con "command not found". No captura ningún MIME ni
    # BROWSER, así que Helium sigue siendo el navegador por defecto.
    firefox
    vscode-insiders
    antigravity
    antigravity-cli
    grok-cli
    codexLatest
    (pkgs.callPackage ../../pkgs/cline-launcher { })
    zoom-us
    # Lichii: emulador de Nintendo Switch y Switch 2 (fork de Eden/Yuzu). Es un
    # launcher mutable — el AppImage vive en ~/.local/share/lichii-appimage y
    # no se actualiza en un rebuild; ver pkgs/lichii para el porqué.
    (pkgs.callPackage ../../pkgs/lichii { })
    # NS-USBLoader: instala juegos en la Switch por USB (modos Awoo/Tinfoil/
    # NXDT además de payloads RCM). Atributo sin pin de versión: la subida le
    # pertenece a `rebuild update`. El permiso sobre el nodo USB de la consola
    # lo da la regla udev de hosts/saitina/platform.nix.
    ns-usbloader
    # Moonlight: cliente de streaming remoto (Sunshine/GameStream) para
    # ver y controlar el PC desde otros dispositivos.
    moonlight-qt
    # qBittorrent: cliente BitTorrent con interfaz gráfica (Qt). Atributo
    # sin pin de versión: moverle la versión es tarea de `rebuild update`
    # y flake.lock, no de este archivo (ver "Política de versiones" en
    # AGENTS.md).
    qbittorrent
    # ONLYOFFICE: usa el X11 display :0 del xwayland-satellite nativo de niri
    # (su Qt embebido no soporta Wayland; niri exporta DISPLAY=:0 a la sesión).
    # El paquete original trae su .desktop para que aparezca en loon-launch.
    onlyoffice-desktopeditors
    notepad-next      # editor de texto gráfico multiplataforma
    # XWayland rootless: display X11 para apps que solo soportan X11/Qt-xcb
    # (ONLYOFFICE incluye Qt embebido sin soporte Wayland). niri lo lanza
    # automáticamente (socket activation, display :0) si está en PATH.
    xwayland-satellite
    # fish no se declara aquí: lo instala `programs.fish` (modules/programs/fish)
    # y, además, `users.users.saito.shell`. Una sola dueña por paquete.
    psmisc             # killall, pstree, fuser
    yazi
    # Generador de la configuración de monitores: escribe ~/.config/niri/
    # monitor.kdl (el include de config.kdl). Declarado en el catálogo para
    # que esté en el PATH además de como dependencia de niri.
    nwg-displays
    # Navegación con wrap entre workspaces (Super+Left/Right).
    (pkgs.callPackage ../../pkgs/niri-cycle { })
    # App launcher custom (Super+Space en niri). Llega desde su propio flake
    # como specialArg, no desde pkgs/ de este repo.
    loonLaunch
    # Comando custom del flake: `rebuild` reconstruye esta config.
    (import ../../pkgs/rebuild { inherit pkgs lib; })
    # Herramienta de diferencia de versiones Nix/NixOS.
    nvd
    # Gestor y comprobador de actualizaciones custom en segundo plano.
    (pkgs.callPackage ../../pkgs/nixos-updates { })
        # Toggle de autenticación SSH: `nixos-ssh` pregunta password/cert
        # y aplica la config (misma lógica que el comando `rebuild`).
        (pkgs.callPackage ../../pkgs/nixos-ssh { })
        # Alertas de batería baja crítica (<=10%)
        libnotify
        (pkgs.callPackage ../../pkgs/battery-notify { })
    # Fondo de pantalla animado (video en loop detrás de las ventanas).
    mpvpaper
    mpv
    # Visor de imágenes Wayland (navega con flechas, zoom con +/-). Es el
    # default de image/jpeg, image/png y image/webp (xdg.mime en theme.nix).
    imv
    # Acento dinámico: extrae el color del wallpaper para niri/loon-bar.
    (pkgs.callPackage ../../pkgs/accent-wallpaper { })
    ffmpeg
    # Editor de audio (grabación, corte, efectos, exportación). Atributo sin
    # pin de versión: hoy nixpkgs 26.05 publica la 3.7.7 y es esa la que hay
    # que instalar. Si la política fuera fijarla a mano, la subida por
    # `rebuild update` dejaría de aplicarse; mover la versión le pertenece al
    # canal, no a este archivo (ver "Política de versiones" en AGENTS.md).
    audacity
    # Editor de vídeo no lineal en Rust (FilmCraft). Launcher mutable: el
    # AppImage vive en ~/.local/share/filmcraft-appimage y NUNCA se actualiza
    # en un rebuild; refrescarlo es `filmcraft --update`. Ver pkgs/filmcraft.
    (pkgs.callPackage ../../pkgs/filmcraft { })
    # Open Video Downloader (antes youtube-dl-gui): GUI para descargar vídeo,
    # audio y subtítulos con yt-dlp. Mismo esquema de launcher mutable: el
    # AppImage vive en ~/.local/share/open-video-downloader-appimage y no se
    # actualiza en un rebuild; refrescarlo es `open-video-downloader --update`.
    # Incluye .desktop e iconos para que aparezca en loon-launch (Super+Space).
    (pkgs.callPackage ../../pkgs/open-video-downloader { })
    # Separación local de voces con RoFormer/CUDA. Los pesos quedan fuera del
    # store, en ~/Proyectos/separador-vocal/modelos, y se cargan sólo al usarlo.
    (pkgs.callPackage ../../pkgs/karaoke-separator { })
    imagemagick
    # Script para gestionar el fondo animado (Super+B en niri).
    (pkgs.callPackage ../../pkgs/mpvpaper-wallpaper {
      accent-wallpaper = pkgs.callPackage ../../pkgs/accent-wallpaper { };
    })
    # Script para el fondo estático del backdrop (awww, transiciones animadas).
    (pkgs.callPackage ../../pkgs/niri-backdrop {
      accent-wallpaper = pkgs.callPackage ../../pkgs/accent-wallpaper { };
    })
    # Daemon de wallpapers con transiciones animadas (usado por niri-backdrop).
    awww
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
