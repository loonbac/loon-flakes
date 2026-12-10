# ytm-rs: cliente nativo de YouTube Music (Rust/egui, sin Electron).
# Sustituye a Pear Desktop. Igual que `nextendo` y `lichii`, el upstream
# publica un tarball portable que se autoactualiza, así que Nix aporta el
# lanzador estable y los bytes mutables viven fuera del store en
# ~/.local/share/ytm-rs: nunca se fija una versión en el repositorio.
# El lanzador baja la última portable en el primer arranque (o con
# `ytm-rs --update`) y enlaza el `data` del portable a un directorio
# persistente, para que una actualización nunca mueva los datos.
#
# El binario es un ELF normal (interp /lib64/ld-linux): en NixOS las
# librerías que necesita (WebKitGTK 4.1, GTK3, GStreamer...) no están en
# rutas FHS, así que el lanzador las expone por LD_LIBRARY_PATH y
# GST_PLUGIN_SYSTEM_PATH_1_0 desde el store, igual que hacía el
# `wrapGAppsHook3` del paquete compilado desde código en linux/package.nix
# del upstream (plugins good: sin ellos el sign-in se congela en el captcha).
{ lib
, writeShellApplication
, symlinkJoin
, curl
, jq
, cacert
, coreutils
, gnutar
, webkitgtk_4_1
, gtk3
, cairo
, gdk-pixbuf
, libsoup_3
, glib
, dbus
, alsa-lib
, openssl
, libayatana-appindicator
, libGL
, libx11
, libxkbcommon
, libxcursor
, libxrandr
, vulkan-loader
, wayland
, gst_all_1
}:

let
  api = "https://api.github.com/repos/grapedjuice/ytm-rs/releases/latest";
in
symlinkJoin {
  name = "ytm-rs";
  paths = [
    (writeShellApplication {
      name = "ytm-rs";
      runtimeInputs = [ curl jq cacert coreutils gnutar ];
      text = ''
        api="${api}"

        data_root="''${YTM_RS_DATA_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/ytm-rs}"
        app_root="$data_root/apps"
        current="$data_root/current"
        export SSL_CERT_FILE="${cacert}/etc/ssl/certs/ca-bundle.crt"

        staging=""
        cleanup() {
          if [ -n "$staging" ]; then
            rm -rf "$staging"
          fi
        }
        trap cleanup EXIT

        force=0
        if [ "''${1:-}" = "--update" ]; then
          force=1
          shift
        fi

        fetch_latest() {
          release_json="$(curl -fsSL --retry 3 --retry-delay 2 "$api")" || {
            echo "ytm-rs: no se pudo consultar la última versión en $api" >&2
            return 1
          }
          release_tag="$(printf '%s' "$release_json" | jq -r '.tag_name // empty')"
          release_url="$(printf '%s' "$release_json" | jq -r \
            '[.assets[] | select(.name | test("ytm-rs-portable-.*-linux-x86_64\\.tar\\.gz$")) | .browser_download_url] | first // empty')"
          if [ -z "$release_tag" ] || [ -z "$release_url" ]; then
            echo "ytm-rs: la última versión no publica la portable de linux-x86_64" >&2
            return 1
          fi
        }

        install_release() {
          fetch_latest || exit 1
          echo "ytm-rs: instalando $release_tag (portable)" >&2

          install -d -m 0755 "$data_root" "$app_root" "$data_root/data"
          staging="$(mktemp -d "$data_root/.staging.XXXXXX")"

          curl -fL --retry 3 --retry-delay 2 -o "$staging/ytm-rs.tar.gz" "$release_url" >&2
          tar -xzf "$staging/ytm-rs.tar.gz" -C "$staging"

          # El tarball trae una carpeta ytm-rs-portable-<versión>-linux-x86_64
          # con el binario y portable.txt; se mueve entera a apps/<tag>.
          src="$(dirname "$(find "$staging" -maxdepth 2 -name ytm-rs -type f -perm -u=x | head -n1)")"
          if [ -z "$src" ]; then
            echo "ytm-rs: el tarball descargado no contiene el binario" >&2
            exit 1
          fi
          rm -rf "''${app_root:?}/''${release_tag:?}"
          mv "$src" "$app_root/$release_tag"
          chmod 0755 "$app_root/$release_tag/ytm-rs"

          # El portable guarda sus ajustes en `data` junto al binario; se
          # enlaza al directorio persistente para que cambiar de versión
          # nunca los mueva ni los borre.
          rm -rf "$app_root/$release_tag/data"
          ln -s ../../data "$app_root/$release_tag/data"

          # Cambio de versión atómico: un rename de symlink.
          ln -sfn "apps/$release_tag" "$data_root/.current.new"
          mv -Tf "$data_root/.current.new" "$current"

          # Se conserva solo la versión activa; `nextendo` hace lo mismo.
          for old in "$app_root"/*; do
            if [ -d "$old" ] && [ "$(basename "$old")" != "$release_tag" ]; then
              rm -rf "''${old:?}"
            fi
          done
        }

        if [ "$force" -eq 1 ] || [ ! -x "$current/ytm-rs" ]; then
          install_release
        fi

        export LD_LIBRARY_PATH="${lib.makeLibraryPath [
          webkitgtk_4_1
          gtk3
          cairo
          gdk-pixbuf
          libsoup_3
          glib
          dbus
          alsa-lib
          openssl
          libayatana-appindicator
          libGL
          libx11
          libxkbcommon
          libxcursor
          libxrandr
          vulkan-loader
          wayland
        ]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        export GST_PLUGIN_SYSTEM_PATH_1_0="${gst_all_1.gst-plugins-base}/lib/gstreamer-1.0:${gst_all_1.gst-plugins-good}/lib/gstreamer-1.0''${GST_PLUGIN_SYSTEM_PATH_1_0:+:$GST_PLUGIN_SYSTEM_PATH_1_0}"

        exec "$current/ytm-rs" "$@"
      '';
    })
  ];
  postBuild = ''
    install -d -m 0755 "$out/share/applications" \
      "$out/share/icons/hicolor/256x256/apps"
    install -m 0644 ${./icons/hicolor/256x256/apps/ytm-rs.png} \
      "$out/share/icons/hicolor/256x256/apps/ytm-rs.png"
    cat > "$out/share/applications/ytm-rs.desktop" <<EOF
    [Desktop Entry]
    Version=1.5
    Type=Application
    Name=ytm-rs
    GenericName=YouTube Music
    Comment=Cliente nativo de YouTube Music (portable autodescargable)
    Exec=$out/bin/ytm-rs %u
    Icon=ytm-rs
    Terminal=false
    Categories=Audio;Player;
    StartupWMClass=ytm-rs
    MimeType=x-scheme-handler/ytmrs;
    EOF
  '';

  meta = {
    description = "Native YouTube Music client (self-updating portable build)";
    homepage = "https://github.com/grapedjuice/ytm-rs";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "ytm-rs";
  };
}
