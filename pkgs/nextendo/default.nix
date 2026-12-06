# Nextendo (Ryujinx-Nextendo): emulador de Switch con servidores propios,
# publicado solo como tarball portable autodescargable. Igual que `lichii`, Nix
# aporta el lanzador estable y el lanzador baja/actualiza los bytes mutables
# fuera del store: nunca se fija una versión en el repositorio.
#
# El binario se ejecuta dentro de un FHS porque la compilación .NET trae sus
# propias librerías nativas (SDL3, SkiaSharp, libav, libsoundio) que esperan
# rutas FHS para fontconfig, audio y el stack gráfico.
{ lib
, writeShellApplication
, symlinkJoin
, buildFHSEnv
, curl
, jq
, cacert
, coreutils
, bash
, stdenv
, alsa-lib
, dbus
, dejavu_fonts
, fontconfig
, freetype
, icu
, libdrm
, libgbm
, libglvnd
, libjack2
, libpulseaudio
, libxkbcommon
, libdecor
, mesa
, openssl
, udev
, vulkan-loader
, wayland
, libx11, libxext, libxi, libxinerama, libxcursor, libxrandr
, libice, libsm, libxrender, libxfixes, libxtst, libxcomposite, libxdamage
, zlib
}:

let
  # Rutas y API del proyecto: el canal es móvil (`releases/latest`), así que
  # `--update` siempre trae lo último sin tocar el repo.
  api = "https://git.nextendo.network/api/v1/repos/NextendoNetwork/Ryujinx-Nextendo/releases/latest";

  fhs = buildFHSEnv {
    name = "nextendo-fhs";
    targetPkgs = _: [
      # Cargador de .NET self-contained y globalization.
      stdenv.cc.cc.lib
      icu
      openssl
      zlib
      # SDL3/Avalonia: ventana, fuentes y entrada.
      fontconfig
      freetype
      dejavu_fonts
      libxkbcommon
      wayland
      libdecor
      udev
      dbus
      libx11
      libxext
      libxrandr
      libxi
      libxcursor
      libxinerama
      libice
      libsm
      libxrender
      libxfixes
      libxtst
      libxcomposite
      libxdamage
      # Renderizado por GPU (los drivers reales llegan de /run/opengl-driver).
      mesa
      libglvnd
      vulkan-loader
      libdrm
      libgbm
      # Audio: libsoundio enlaza contra las tres.
      alsa-lib
      libpulseaudio
      libjack2
      # `Ryujinx.sh` usa sh, dirname y realpath.
      bash
      coreutils
    ];
    # buildFHSEnv genera `exec <runScript> "$@"`, así que esto es solo el
    # comando: el directorio de la versión activa llega por el entorno.
    runScript = ''"''${NEXTENDO_APP_DIR:?NEXTENDO_APP_DIR is not set}/Ryujinx.sh"'';
  };

  launcher = writeShellApplication {
    name = "nextendo";
    runtimeInputs = [ curl jq cacert coreutils ];
    text = ''
      api="${api}"

      data_root="''${NEXTENDO_DATA_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/nextendo}"
      app_root="$data_root/apps"
      current="$data_root/current"
      data_dir="$data_root/data"
      release_note="$data_root/release"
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
          echo "nextendo: no se pudo consultar la última versión en $api" >&2
          return 1
        }
        release_tag="$(printf '%s' "$release_json" | jq -r '.tag_name // empty')"
        release_url="$(printf '%s' "$release_json" | jq -r \
          '[.assets[] | select(.name | test("-linux-x64\\.tar\\.gz$")) | .browser_download_url] | first // empty')"
        if [ -z "$release_tag" ] || [ -z "$release_url" ]; then
          echo "nextendo: la última versión no publica un tarball linux-x64" >&2
          return 1
        fi
      }

      install_release() {
        fetch_latest || exit 1
        echo "nextendo: instalando $release_tag" >&2

        install -d -m 0755 "$data_root" "$app_root" "$data_dir"
        staging="$(mktemp -d "$data_root/.staging.XXXXXX")"

        curl -fL --retry 3 --retry-delay 2 -o "$staging/nextendo.tar.gz" "$release_url" >&2
        tar -xzf "$staging/nextendo.tar.gz" -C "$staging"

        # El tarball trae `portable/.keep`; los datos del usuario viven fuera de
        # las versiones y se alcanzan por un enlace relativo, así una
        # actualización de binarios nunca los mueve ni los borra.
        rm -rf "''${staging:?}/publish/portable" "''${app_root:?}/''${release_tag:?}"
        mv "$staging/publish" "$app_root/$release_tag"
        chmod 0755 "$app_root/$release_tag/Ryujinx" "$app_root/$release_tag/Ryujinx.sh"
        ln -sfn ../../data "$app_root/$release_tag/portable"

        # Cambio de versión atómico: un rename de symlink.
        ln -sfn "apps/$release_tag" "$data_root/.current.new"
        mv -Tf "$data_root/.current.new" "$current"
        printf '%s\n' "$release_tag" > "$release_note"

        # Se conserva solo la versión activa; `lichii` hace lo mismo y evita
        # cientos de MiB de copias muertas.
        for old in "$app_root"/*; do
          if [ -d "$old" ] && [ "$(basename "$old")" != "$release_tag" ]; then
            rm -rf "''${old:?}"
          fi
        done
      }

      if [ "$force" -eq 1 ] || [ ! -x "$current/Ryujinx.sh" ]; then
        install_release
      fi

      export NEXTENDO_APP_DIR="$current"
      exec "${fhs}/bin/nextendo-fhs" "$@"
    '';
  };
in
symlinkJoin {
  name = "nextendo";
  paths = [ launcher ];
  postBuild = ''
    install -d -m 0755 "$out/share/applications" \
      "$out/share/icons/hicolor/256x256/apps"
    install -m 0644 ${./icons/hicolor/256x256/apps/app.ryujinx.Ryujinx.png} \
      "$out/share/icons/hicolor/256x256/apps/app.ryujinx.Ryujinx.png"
    cat > "$out/share/applications/app.ryujinx.Ryujinx.desktop" <<EOF
    [Desktop Entry]
    Version=1.5
    Type=Application
    Name=Nextendo
    GenericName=Nintendo Switch Emulator
    Comment=Ryujinx fork con los servidores de Nextendo
    Exec=$out/bin/nextendo %f
    Icon=app.ryujinx.Ryujinx
    Terminal=false
    Categories=Game;Emulator;
    StartupWMClass=Ryujinx
    PrefersNonDefaultGPU=true
    EOF
  '';

  meta = {
    description = "Ryujinx fork that connects to the Nextendo network (self-updating portable build)";
    homepage = "https://git.nextendo.network/NextendoNetwork/Ryujinx-Nextendo";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "nextendo";
  };
}
