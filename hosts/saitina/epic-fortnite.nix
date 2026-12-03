# Runtime GE-Proton reproducible para el launcher oficial de Epic (Flatpak)
# en saitina. Unidad T1 del spec odd/tasks/saitina-epic-fortnite.md (S2, S3):
# la derivación geRuntime compone el árbol del runtime a partir de
# pkgs.proton-ge-bin.steamcompattool (sin versión fijada a mano):
#   - cada entrada del store de GE queda como enlace simbólico, salvo
#     `proton` y `protonfixes`;
#   - `proton.epic` enlaza al `proton` original de GE;
#   - `proton` es el router (abajo), archivo real ejecutable;
#   - `protonfixes/` es un directorio real con enlaces a cada archivo de
#     `protonfixes` de GE, incluido umu-database.csv (ya viene en el árbol
#     de GE-Proton11-1, 92383 bytes, así que no se copia al repo).
# El servicio `epic-ge-runtime` (T2) materializa ese árbol en el directorio que
# usa el launcher; si el directorio existe sin la marca del módulo es estado
# del usuario y no se toca.
{ config, lib, pkgs, ... }:

let
  ge = pkgs.proton-ge-bin.steamcompattool;
  # `steamcompattool` es un árbol de enlaces a este directorio (el tarball
  # extraído de GE). El runtime resuelve sus enlaces contra `geSource`, así que
  # es la única ruta del store que el sandbox de Flatpak necesita ver.
  geSource = pkgs.proton-ge-bin.src;

  # Router del launcher de Epic (adaptado del router manual que vivía en
  # ~/.var/app/com.epicgames.launcher/.../GE-Proton10-34/proton): sin logging
  # (termina en exec "$epic_proton" "$@"), mantiene el cd al directorio de
  # Proton, el default de PROTON_EAC_RUNTIME y busca umu-database.csv en
  # $stub_dir/protonfixes/.
  protonRouter = pkgs.writeText "proton-epic-router" ''
    #!/bin/sh
    # Router Proton para el launcher oficial de Epic (idea de Adiker/egl-arch).
    # Epic lanza Proton pelado, sin UMU_ID ni STORE, asi que protonfixes nunca
    # aplica los arreglos del juego. Este router suple UMU_ID (desde
    # umu-database.csv, por nombre de prefijo) y STORE=egs, y delega al
    # proton original de GE (proton.epic).
    set -u
    stub_dir=$(dirname "$0")
    # El cwd heredado puede no existir (current_dir=/run/flatpak/doc/...):
    # protonfixes evalua os.getcwd() al importarse y falla. Entramos en la
    # carpeta de Proton.
    cd "$stub_dir" || exit 1
    : "''${PROTON_EAC_RUNTIME:=$HOME/.local/share/umu/eac_runtime}"
    export PROTON_EAC_RUNTIME
    epic_proton=$stub_dir/proton.epic
    app_name=$(basename "''${STEAM_COMPAT_DATA_PATH:-unknown}")
    if [ -z "''${UMU_ID:-}" ]; then
      csv=$stub_dir/protonfixes/umu-database.csv
      umu_id=$(awk -F, -v app="$app_name" '$2 == "egs" && $3 == app { print $4; exit }' "$csv" 2>/dev/null)
      UMU_ID=''${umu_id:-umu-default}
      STORE=''${STORE:-egs}
      export UMU_ID STORE
    fi
    # umu además expone el id numérico: protonfixes y el EAC lo usan
    case ''${UMU_ID:-} in
      umu-[0-9]*)
        num=''${UMU_ID#umu-}
        GAMEID=''${GAMEID:-$UMU_ID}
        STEAM_COMPAT_APP_ID=''${STEAM_COMPAT_APP_ID:-$num}
        SteamAppId=''${SteamAppId:-$num}
        SteamGameId=''${SteamGameId:-$num}
        export GAMEID STEAM_COMPAT_APP_ID SteamAppId SteamGameId
        ;;
    esac
    exec "$epic_proton" "$@"
  '';

  geRuntime = pkgs.runCommand "epic-fortnite-ge-runtime" { } ''
    mkdir -p "$out/protonfixes"
    for entry in ${ge}/*; do
      name="$(basename "$entry")"
      case "$name" in
        proton|protonfixes) continue ;;
      esac
      # `compatibilitytool.vdf` es el único archivo real del árbol de GE; el
      # resto son enlaces a geSource. Se resuelven para que el runtime no
      # dependa de la ruta intermedia `steamcompattool`.
      if [ -L "$entry" ]; then
        ln -s "$(readlink -f "$entry")" "$out/$name"
      else
        cp -a "$entry" "$out/$name"
      fi
    done
    ln -s "$(readlink -f "${ge}/proton")" "$out/proton.epic"
    install -m755 ${protonRouter} "$out/proton"
    for entry in ${ge}/protonfixes/*; do
      ln -s "$(readlink -f "$entry")" "$out/protonfixes/$(basename "$entry")"
    done
  '';
in
{
  options.epicFortnite.geRuntime = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    default = geRuntime;
    description = ''
      Runtime GE-Proton compuesto para el launcher de Epic (T1): enlaces a
      cada entrada de proton-ge-bin.steamcompattool salvo proton/protonfixes,
      proton.epic = proton original de GE, proton = router generado, y
      protonfixes/ real con enlaces al protonfixes de GE (incluye
      umu-database.csv).
    '';
  };

  # El sandbox de Flatpak no ve `/nix/store` (crea un `/nix` privado y vacío),
  # así que los enlaces del runtime quedarían rotos y Proton moriría con
  # exit 127 al hacer exec de `proton.epic`. El host expone solo el árbol de GE
  # que el runtime referencia, en solo lectura, desde el override del launcher.
  options.epicFortnite.sandboxStorePaths = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    readOnly = true;
    default = [ (toString geSource) ];
    description = ''
      Rutas del store que el sandbox de Flatpak necesita ver en solo lectura
      para que el runtime materializado del launcher de Epic resuelva sus
      enlaces (el tarball de GE, no el store completo).
    '';
  };

  config = {
    # T2: materializa el runtime en el directorio que consume el launcher de
    # Epic. El launcher escribe `EasyAntiCheat/Settings.json` dentro del
    # directorio, así que la raíz debe ser real y escribible; las entradas del
    # store quedan como enlaces simbólicos (el prefijo no se toca).
    systemd.services.epic-ge-runtime = {
      description = "Materialise the declared GE-Proton runtime for the Epic Games Launcher";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      path = [ pkgs.coreutils ];
      environment.HOME = "/home/${config.loon.username}";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = config.loon.username;
        Group = "users";
      };
      script = ''
        set -eu
        runtime="$HOME/.var/app/com.epicgames.launcher/data/com.epicgames.eglv2/compat/runtime/GE-Proton10-34"
        marker="$runtime/.nixos-epic-runtime"
        mkdir -p "$(dirname "$runtime")" "$HOME/.local/share/umu"

        # Sin marca, el directorio lo creó el usuario (o una instalación manual):
        # no se reemplaza ni se borra.
        if [ -e "$runtime" ]; then
          if [ ! -e "$marker" ]; then
            echo "epic-ge-runtime: $runtime existe sin marca; se deja intacto" >&2
            exit 0
          fi
          if [ "$(cat "$marker")" = "${geRuntime}" ]; then
            exit 0
          fi
          rm -rf "$runtime"
        fi

        cp -a "${geRuntime}" "$runtime"
        chmod u+w "$runtime"
        printf '%s\n' "${geRuntime}" > "$marker"
      '';
    };
  };
}
