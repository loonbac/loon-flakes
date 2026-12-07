# Paquete "citron-nextendo": launcher estable de Citron Nextendo, el fork de
# Citron Neo con los servidores de Nextendo.
#
# Mismo criterio que pkgs/lichii y pkgs/nextendo (launcher mutable; ver
# «Política obligatoria de versiones» en AGENTS.md): Nix aporta el comando, el
# `.desktop`, el icono y las reglas udev; los bytes mutables del emulador viven
# fuera del store. Aquí eso no es solo una preferencia: el paquete del flake
# externo `citron-nextendo-nix` **no se puede construir**, porque sus dos
# `fetchurl` fijos (icono y reglas udev) apuntan a URLs muertas — GitHub
# devuelve 404 desde `60874370a` (el repo del proyecto dejó de ser público) y
# `git.nextendo.network` responde 403 con desafío de Cloudflare en `d3df71e`.
# El AppImage, en cambio, sí descarga. Este launcher lo usa tal cual y aporta
# esos dos archivos desde este repo (icono extraído del propio AppImage y
# reglas udev escritas aquí), sin hashes inventados ni copias de fuente.
#
# El AppImage va a ~/.local/share/citron-nextendo (directorio propio, SEPARADO
# de los datos del emulador, que viven en ~/.local/share/citron): solo se
# descarga si falta, nunca en un rebuild ni en un arranque. Refrescarlo es una
# orden explícita: `citron --update`.
#
# Se ejecuta el AppImage tal cual, NO con `appimage-run` de nixpkgs: esa
# herramienta solo extrae SquashFS (`Can't find a valid SQUASHFS superblock`)
# y esta imagen es DwarFS. El runtime propio del AppImage (uruntime + sharun)
# ya trae loader y bibliotecas, y monta su imagen con FUSE cuando está
# disponible — por eso el host activa `programs.fuse.enable`.
#
# SANDBOX (el motivo de todo esto): Citron viene del código de Eden y, como
# Lichii, resuelve sus datos en `~/.local/share/citron` y `~/.config/citron`.
# Pero antes de que esas rutas estuvieran separadas compartía el árbol de
# Lichii: al arrancar le reescribió `nand/system/save/.../profiles.dat` e
# inyectó firmware en su `nand`, dejando las partidas huérfanas (2026-12-06,
# ver AGENTS.md). Para que eso no pueda repetirse, el emulador se ejecuta
# con un **home privado** (`$data_dir/home`):
#
#   $HOME real            -> $data_dir/home  (bind, contenido propio)
#   ~/.local/share/lichii -> NO se bindea nunca
#   ~/.config/lichii      -> NO se bindea nunca
# El emulador se lanza con `HOME` apuntando a `$data_dir/home` y los `XDG_*`
# dentro de él, así que todas sus rutas (`~/.local/share/citron`,
# `~/.config/citron`) se resuelven allí. La carpeta de juegos se configura con
# su ruta absoluta real y se lee directamente: no hay sandbox ni binds, el
# aislamiento consiste en que el árbol de Lichii no está bajo ese HOME.
#
# Sembrado de primera vez (siempre dentro del home privado, nunca del real):
#   $data_dir/seed/keys/{prod.keys,title.keys}
#     -> $HOME/.local/share/citron/keys/
#   $data_dir/seed/firmware/<nca>/ (o los NCA sueltos)
#     -> $HOME/.local/share/citron/nand/system/Contents/registered/
# Una vez sembrado no se vuelve a copiar (para no pisar claves o firmware que
# el usuario actualice desde la GUI); para resembrar, borrar el destino.
#
# Variante: `v3` (x86-64-v3 con AVX2/BMI2/FMA), la que corresponde a un Zen 3
# como el Ryzen 5 5500. No existe URL estable sin versión — el nombre del asset
# lleva el commit — así que el canal móvil es la API de releases de quien
# publica la build (`--update`, que verifica el `digest` sha256 que publica
# GitHub por asset) y `sources.json` guarda el asset concreto con su sha256
# como valor por defecto reproducible (metadatos, no un pin de aplicación).
{ lib
, writeShellApplication
, symlinkJoin
, curl
, jq
, cacert
, coreutils

}:

let
  manifest = builtins.fromJSON (builtins.readFile ./sources.json);

  api = "https://api.github.com/repos/loonbac/citron-nextendo-nix/releases/latest";

  launcher = writeShellApplication {
    name = "citron";
    runtimeInputs = [ curl jq cacert coreutils ];
    text = ''
      export SSL_CERT_FILE="${cacert}/etc/ssl/certs/ca-bundle.crt"

      api="${api}"

      # Directorio del lanzador, separado de ~/.local/share/citron (nand/,
      # keys/, sdmc/ del emulador): así "borrar datos del juego" no se lleva
      # la imagen por delante.
      data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/citron-nextendo"
      app="$data_dir/citron.AppImage"
      release_note="$data_dir/release"

      default_url="${manifest.url}"
      default_sha256="${manifest.sha256}"
      default_release="${manifest.release}"

      # `--update` es nuestro flag, no del emulador: solo como primer
      # argumento.
      force=0
      if [ "''${1:-}" = "--update" ]; then
        force=1
        shift
      fi

      # Resuelve la última build publicada sin tocar el repo: GitHub publica
      # `digest: sha256:<hex>` por asset, que es contra lo que se verifica.
      resolve_latest() {
        json="$(curl -fsSL --retry 3 --retry-delay 2 "$api")" || {
          echo "citron: no se pudo consultar la última release en $api" >&2
          return 1
        }
        v3='[.assets[] | select(.name | test("-linux-x86_64_v3\\.AppImage$"))]'
        release="$(printf '%s' "$json" | jq -r '.tag_name // empty')"
        url="$(printf '%s' "$json" | jq -r "$v3 | first | .browser_download_url // empty")"
        sha256="$(printf '%s' "$json" | jq -r \
          "$v3 | first | (.digest // \"\") | sub(\"^sha256:\"; \"\")")"
        if [ -z "$url" ] || [ -z "$sha256" ]; then
          echo "citron: la última release ($release) no publica el AppImage x86_64_v3 con digest" >&2
          return 1
        fi
      }

      if [ "$force" -eq 1 ]; then
        resolve_latest || exit 1
      else
        url="$default_url"
        sha256="$default_sha256"
        release="$default_release"
      fi

      if [ "$force" -eq 1 ] || [ ! -x "$app" ]; then
        mkdir -p "$data_dir"
        tmp="$app.tmp.$$"
        trap 'rm -f "$tmp"' EXIT
        echo "citron: descargando $release" >&2
        curl -fL --retry 3 --retry-delay 2 -o "$tmp" "$url"
        got="$(sha256sum "$tmp" | cut -d' ' -f1)"
        if [ "$got" != "$sha256" ]; then
          echo "citron: el sha256 no coincide, se descarta la descarga" >&2
          echo "  esperado: $sha256" >&2
          echo "  obtenido: $got" >&2
          exit 1
        fi
        chmod 0755 "$tmp"
        mv -f "$tmp" "$app"
        trap - EXIT
        printf '%s\n' "$release" > "$release_note"
        echo "citron: $release instalado en $app" >&2
      fi

      # ------------------------------------------------------------------
      # Home privado. El build Linux de Nextendo comparte código con Lichii
      # (familia Eden): si ve el `$HOME` real importa y reescribe
      # `~/.local/share/lichii` y `~/.config/lichii` — con eso Lichii pierde el
      # registro de perfiles (`profiles.dat`) y da las partidas por huérfanas.
      # Con su propio HOME todo lo que escriba aterriza aquí y ninguna ruta de
      # Lichii existe para la app: aislamiento real sin sandbox.
      private_home="$data_dir/home"
      seed_keys="$data_dir/seed/keys"
      seed_firmware="$data_dir/seed/firmware"
      emu_data="$private_home/.local/share/citron"
      firmware_dir="$emu_data/nand/system/Contents/registered"

      install -d -m 0755 "$private_home/.config" "$private_home/.local/share" \
        "$private_home/.cache" "$private_home/.local/state"

      # Sembrado idempotente: rellena solo lo que falta y nunca pisa lo que el
      # emulador ya haya escrito en su home.
      if [ -d "$seed_keys" ]; then
        install -d -m 0700 "$emu_data/keys"
        for key in prod.keys title.keys; do
          if [ -f "$seed_keys/$key" ] && [ ! -e "$emu_data/keys/$key" ]; then
            cp -p "$seed_keys/$key" "$emu_data/keys/$key"
            echo "citron: sembrando $key en el home privado" >&2
          fi
        done
      fi

      if [ -d "$seed_firmware" ] && [ -z "$(ls -A "$firmware_dir" 2>/dev/null)" ]; then
        install -d -m 0755 "$firmware_dir"
        cp -a "$seed_firmware/." "$firmware_dir/"
        echo "citron: sembrando firmware en el home privado" >&2
      fi

      export HOME="$private_home"
      export XDG_DATA_HOME="$private_home/.local/share"
      export XDG_CONFIG_HOME="$private_home/.config"
      export XDG_CACHE_HOME="$private_home/.cache"
      export XDG_STATE_HOME="$private_home/.local/state"

      # El AppImage es autocontenido (loader y bibliotecas propios); se ejecuta
      # tal cual: `appimage-run` solo extrae SquashFS y esta imagen es DwarFS.
      exec "$app" "$@"
    '';
  };
in
symlinkJoin {
  name = "citron-nextendo";
  paths = [ launcher ];

  # El AppImage trae su propio .desktop e icono, pero viven dentro de la
  # imagen: este catálogo los pone al alcance del sistema (loon-launch,
  # buscador y reglas udev).
  postBuild = ''
    install -d -m 0755 \
      "$out/share/applications" \
      "$out/share/icons/hicolor/256x256/apps" \
      "$out/lib/udev/rules.d"
    install -m 0644 ${./icons/hicolor/256x256/apps/org.citron_emu.citron.png} \
      "$out/share/icons/hicolor/256x256/apps/org.citron_emu.citron.png"
    install -m 0644 ${./udev/72-citron-input.rules} \
      "$out/lib/udev/rules.d/72-citron-input.rules"
    cat > "$out/share/applications/org.citron_emu.citron.desktop" <<EOF
    [Desktop Entry]
    Version=1.5
    Type=Application
    Name=Citron Nextendo
    GenericName=Nintendo Switch Emulator
    Comment=Citron Neo con los servidores de Nextendo
    Exec=$out/bin/citron %f
    TryExec=$out/bin/citron
    Icon=org.citron_emu.citron
    Terminal=false
    Categories=Game;Emulator;
    StartupWMClass=org.citron_emu.citron
    PrefersNonDefaultGPU=true
    MimeType=application/x-nx-nro;application/x-nx-nso;application/x-nx-nsp;application/x-nx-xci;application/x-nx-dnsp;application/x-nx-dxci;
    EOF
  '';

  meta = {
    description = "Citron Nextendo (Citron Neo con red Nextendo) como launcher mutable";
    homepage = "https://citron-neo.org/";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "citron";
    platforms = lib.platforms.linux;
  };
}
