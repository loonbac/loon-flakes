# Paquete "eglantine": launcher estable de Eglantine, emulador de Nintendo
# Switch 2 (fork de Eden/Yuzu/Sudachi, GPL-3.0).
#
# Por qué es un launcher mutable y NO una derivación con fetchurl + sha256:
# la política de versiones del repo (AGENTS.md) prohíbe crear pins manuales
# nuevos y pide preferir, en orden: paquete de nixpkgs, instalador mutable
# oficial o metadatos actualizados automáticamente. Para Eglantine:
#   1. no está en nixpkgs (sí lo están `eden` y `citron`, que son otros
#      proyectos distintos),
#   2. no hay instalador ni actualizador para Linux: publican el propio
#      ejecutable (AppImage autocontenido o tar.gz con libs del sistema),
#   3. no hay CI de actualización de metadatos en este repo.
# Así que el binario vive fuera del store, como el resto de software mutable
# de esta máquina (mismo criterio que `codex` en packages.nix): Nix instala
# el comando, el AppImage se descarga a ~/.local/share/eglantine/ solo si
# falta, y NUNCA se actualiza en un rebuild ni en un arranque. Refrescarlo es
# una orden explícita: `eglantine --update`.
#
# La URL no contiene versión: por defecto consulta la API de GitHub
# (/releases?per_page=5) para incluir las daily builds publicadas como
# prerelease, tomando la primera release no-draft que incluya el asset
# `eglantine-linux-x86_64-pgo.AppImage`. Si la API falla (ej. rate limit),
# cae a /releases/latest/download/<asset>. Así el repo no fija ningún número
# de release ni una RC concreta.
#
# El AppImage no corre tal cual en NixOS (runtime FHS ausente → stub-ld), por
# eso se lanza con `appimage-run` de nixpkgs, que le aporta ese entorno.
{ lib, writeShellApplication, appimage-run, curl, jq, symlinkJoin }:

let
  releasesApiUrl =
    "https://api.github.com/repos/Eglantine-Community/Eglantine/releases?per_page=5";
  fallbackUrl =
    "https://github.com/Eglantine-Community/Eglantine/releases/latest/download/eglantine-linux-x86_64-pgo.AppImage";
  assetName = "eglantine-linux-x86_64-pgo.AppImage";

  launcher = writeShellApplication {
    name = "eglantine";
    runtimeInputs = [ appimage-run curl jq ];
    text = ''
      # Directorio propio del launcher, SEPARADO de los datos del emulador:
      # Eglantine usa ~/.local/share/eglantine para sus nand/keys/sdmc, así
      # que guardar aquí dentro el AppImage mezclaría nuestro archivo con su
      # árbol de datos (y un "borrar datos" se llevaría la imagen por delante).
      data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/eglantine-appimage"
      app="$data_dir/eglantine.AppImage"
      api_url="${releasesApiUrl}"
      fallback_url="${fallbackUrl}"

      # `--update` solo como primer argumento: es nuestro flag, no del
      # emulador. Fuerza la descarga sin tocar nada más.
      force=0
      if [ "''${1:-}" = "--update" ]; then
        force=1
        shift
      fi

      if [ "$force" -eq 1 ] || [ ! -x "$app" ]; then
        mkdir -p "$data_dir"
        tag=""
        url=""
        release_info="$(curl -fsSL "$api_url" \
          | jq -r '[.[] | select(.draft == false) | . as $r | .assets[]? | select(.name == "'"${assetName}"'") | [$r.tag_name, .browser_download_url]] | .[0] | @tsv' \
          || true)"
        if [ -n "$release_info" ]; then
          IFS=$'\t' read -r tag url <<< "$release_info"
        fi
        if [ -z "$url" ]; then
          url="$fallback_url"
        fi

        tmp="$app.tmp.$$"
        trap 'rm -f "$tmp"' EXIT
        echo "eglantine: descargando el AppImage de la última release''${tag:+ ($tag)}..." >&2
        curl -fL --retry 3 --retry-delay 2 -o "$tmp" "$url"
        chmod 0755 "$tmp"
        mv -f "$tmp" "$app"
        trap - EXIT
        rm -f "$data_dir/release"
        if [ -n "$tag" ]; then
          printf '%s\n' "$tag" > "$data_dir/release"
          echo "eglantine: instalado ($tag)" >&2
        fi
        echo "eglantine: descarga completada" >&2
      fi

      # Qué release está instalada si no vino ya de la consulta a la API.
      if [ ! -f "$data_dir/release" ]; then
        latest="$(curl -fsIL -o /dev/null -w '%{url_effective}' \
          'https://github.com/Eglantine-Community/Eglantine/releases/latest' || true)"
        tag="$(printf '%s' "$latest" | sed -n 's#.*/tag/\([^/]*\)$#\1#p')"
        printf '%s\n' "''${tag:-desconocida}" > "$data_dir/release"
        echo "eglantine: instalado ($tag)" >&2
      fi

      exec appimage-run "$app" "$@"
    '';
  };
in
symlinkJoin {
  name = "eglantine";
  paths = [ launcher ];

  # El AppImage trae su propio .desktop, pero vive dentro de la imagen y solo
  # sería visible tras extraerla. Este entra al catálogo del sistema para que
  # aparezca en loon-launch (Super+Space) y en el buscador.
  postBuild = ''
    mkdir -p "$out/share/applications"
    cat > "$out/share/applications/eglantine.desktop" <<EOF
    [Desktop Entry]
    Type=Application
    Name=Eglantine
    GenericName=Nintendo Switch 2 emulator
    Comment=Run Nintendo Switch and Switch 2 games
    Exec=$out/bin/eglantine %U
    Icon=joystick
    Terminal=false
    Categories=Game;Emulator;
    EOF
  '';

  meta = {
    description = "Emulador de Nintendo Switch 2 (Eglantine) como launcher mutable";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
