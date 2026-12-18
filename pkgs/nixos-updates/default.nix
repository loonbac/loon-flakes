# Comando custom `nixos-updates`: comprueba y muestra las actualizaciones de
# paquetes disponibles entre la configuración actual de NixOS y remote nixpkgs,
# y si lo anunciado se puede aplicar ya sin compilar nada de nixpkgs.
{ pkgs, lib }:

let
  # Analizador compartido por `gate` y `check`: lee un dry-run y decide qué de
  # lo que habría que construir bloquea la actualización.
  #   python3 <gateScript> analyze <workdir> <dry-run.txt> <cache-dir>
  # Salida: 0 = aplicable, 3 = faltan binarios publicados, 2 = análisis fallido.
  gateScript = ./gate.py;

  manifestExpression = pkgs.writeText "nixos-updates-manifest.nix" ''
    packages:
    builtins.map
      (package:
        let
          parsed = builtins.parseDrvName package.name;
        in
        {
          name = package.pname or parsed.name;
          version = package.version or parsed.version;
        })
      packages
  '';

  appsRegistry = ./apps.json;

  pythonScript = ./formatter.py;

  script = pkgs.writeShellScriptBin "nixos-updates" ''
    set -euo pipefail
    export PATH="${lib.makeBinPath [ pkgs.git pkgs.nix pkgs.coreutils pkgs.rsync pkgs.python3 ]}:$PATH"

    CACHE_DIR="$HOME/.cache/nixos-updates"
    FLAKE_DIR="$HOME/.nixos"
    FLAKE_CACHE="$CACHE_DIR/flake"
    BASE_MANIFEST="$CACHE_DIR/base-manifest.json"
    CANDIDATE_MANIFEST="$CACHE_DIR/candidate-manifest.json"
    BASE_TMP="$CACHE_DIR/.base-manifest.$$.tmp"
    CANDIDATE_TMP="$CACHE_DIR/.candidate-manifest.$$.tmp"
    DRY_TMP="$CACHE_DIR/.dry-run.$$.tmp"
    RUN_LOG="$CACHE_DIR/.check.$$.log"
    MANIFEST_APPLY="$(< ${manifestExpression})"
    HOST="''${NIXOS_HOST:-$(< /proc/sys/kernel/hostname)}"

    mkdir -p "$CACHE_DIR"

    CMD="''${1:-show}"

    write_atomic() {
      local destination="$1"
      shift
      local temporary="$CACHE_DIR/.$(${pkgs.coreutils}/bin/basename "$destination").$$.tmp"
      ${pkgs.coreutils}/bin/printf '%s\n' "$*" > "$temporary"
      ${pkgs.coreutils}/bin/mv -f "$temporary" "$destination"
    }

    record_error() {
      local message="$1"
      write_atomic "$CACHE_DIR/error.txt" "$message"
      write_atomic "$CACHE_DIR/last-check" "$(${pkgs.coreutils}/bin/date +%s)"
      write_atomic "$CACHE_DIR/state" "error"
      if [ -f "$RUN_LOG" ]; then
        ${pkgs.coreutils}/bin/mv -f "$RUN_LOG" "$CACHE_DIR/latest.log"
      fi
    }

    FINALIZED=0
    CURRENT_STEP="inicialización"
    cleanup() {
      local code=$?
      ${pkgs.coreutils}/bin/rm -f "$BASE_TMP" "$CANDIDATE_TMP" "$DRY_TMP"
      # Solo `check` puede dejar constancia de un fallo. Un lector (bar,
      # banner, count, show) que muere por SIGPIPE al cerrarse el pipe no debe
      # pintar la barra como si la comprobación hubiera fallado.
      case "$CMD" in
        check|--check|-c) ;;
        *) return 0 ;;
      esac
      if [ "$code" -ne 0 ] && [ "$FINALIZED" -eq 0 ]; then
        FINALIZED=1
        record_error "Comprobación interrumpida durante: $CURRENT_STEP"
      fi
    }
    trap cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    finish_error() {
      local message="$1"
      local code="''${2:-1}"
      FINALIZED=1
      record_error "$message"
      echo "󰀦 $message" >&2
      if [ -f "$CACHE_DIR/latest.log" ]; then
        echo "Últimas líneas del diagnóstico:" >&2
        ${pkgs.coreutils}/bin/tail -n 30 "$CACHE_DIR/latest.log" >&2
      fi
      exit "$code"
    }

    run_logged() {
      local failure_message="$1"
      shift
      if "$@" >> "$RUN_LOG" 2>&1; then
        return 0
      else
        local code=$?
        finish_error "$failure_message" "$code"
      fi
    }

    evaluate_manifest() {
      local output="$1"
      local failure_message="$2"
      if ${pkgs.nix}/bin/nix eval --json \
        "$FLAKE_CACHE#nixosConfigurations.$HOST.config.environment.systemPackages" \
        --apply "$MANIFEST_APPLY" > "$output" 2>> "$RUN_LOG"; then
        return 0
      else
        local code=$?
        finish_error "$failure_message" "$code"
      fi
    }

    # ¿Lo anunciado se puede aplicar ya? Mismo analizador que `gate`, sobre la
    # copia que ya tiene los inputs actualizados. Si el dry-run o el sondeo
    # fallan (sin red, evaluación rota) la comprobación no se vuelve error:
    # `applicable` queda sin escribir y la barra solo cuenta versiones.
    measure_applicability() {
      local code=0
      ${pkgs.coreutils}/bin/rm -f "$CACHE_DIR/applicable"
      local count
      count="$(< "$CACHE_DIR/count")" || return 0
      case "$count" in
        ""|0|*[!0-9]*) return 0 ;;
      esac
      echo -e "\033[34m󰂓\033[0m Midiendo si la actualización es aplicable..."
      CURRENT_STEP="medición de aplicabilidad"
      if ! /run/current-system/sw/bin/nixos-rebuild dry-run --flake "$FLAKE_CACHE#$HOST" \
        > "$DRY_TMP" 2>&1; then
        echo "El dry-run falló; la aplicabilidad queda sin medir." >> "$RUN_LOG"
        ${pkgs.coreutils}/bin/tail -n 20 "$DRY_TMP" >> "$RUN_LOG" || true
        ${pkgs.coreutils}/bin/rm -f "$DRY_TMP"
        return 0
      fi
      ${pkgs.python3}/bin/python3 ${gateScript} analyze \
        "$FLAKE_CACHE" "$DRY_TMP" "$CACHE_DIR" >> "$RUN_LOG" 2>&1 || code=$?
      ${pkgs.coreutils}/bin/rm -f "$DRY_TMP"
      ${pkgs.python3}/bin/python3 ${pythonScript} applicability "$code" \
        >> "$RUN_LOG" 2>&1 || true
    }

    finish_success() {
      local fingerprint="$1"
      write_atomic "$CACHE_DIR/fingerprint" "$fingerprint"
      write_atomic "$CACHE_DIR/last-check" "$(${pkgs.coreutils}/bin/date +%s)"
      write_atomic "$CACHE_DIR/last-success" "$(${pkgs.coreutils}/bin/date +%s)"
      ${pkgs.coreutils}/bin/rm -f "$CACHE_DIR/error.txt"
      if [ -f "$RUN_LOG" ]; then
        ${pkgs.coreutils}/bin/mv -f "$RUN_LOG" "$CACHE_DIR/latest.log"
      fi
      write_atomic "$CACHE_DIR/state" "ok"
      FINALIZED=1
    }

    case "$CMD" in
      check|--check|-c)
        exec 9>"$CACHE_DIR/check.lock"
        if ! ${pkgs.util-linux}/bin/flock -n 9; then
          echo "Ya hay una comprobación de actualizaciones en curso."
          exit 0
        fi

        case "$HOST" in
          ""|*[!A-Za-z0-9_-]*)
            finish_error "Hostname no válido para seleccionar el flake: '$HOST'"
            ;;
        esac

        : > "$RUN_LOG"
        write_atomic "$CACHE_DIR/state" "checking"
        write_atomic "$CACHE_DIR/last-check" "$(${pkgs.coreutils}/bin/date +%s)"

        echo -e "\033[36m󰍉\033[0m Buscando actualizaciones de NixOS..."
        mkdir -p "$FLAKE_CACHE"

        # Sincronizar la config local a la caché excluyendo artefactos pesados
        CURRENT_STEP="sincronización de la configuración"
        run_logged "No se pudo sincronizar la configuración local." \
          ${pkgs.rsync}/bin/rsync -a --delete \
          --exclude='.git' \
          --exclude='target' \
          --exclude='result' \
          "$FLAKE_DIR/" "$FLAKE_CACHE/"

        if [ ! -d "$FLAKE_CACHE/.git" ]; then
          run_logged "No se pudo inicializar la caché Git." \
            ${pkgs.git}/bin/git -C "$FLAKE_CACHE" init -q
        fi
        run_logged "No se pudo preparar la configuración para Nix." \
          ${pkgs.git}/bin/git -C "$FLAKE_CACHE" add -A

        base_tree="$(${pkgs.git}/bin/git -C "$FLAKE_CACHE" write-tree 2>> "$RUN_LOG")" || \
          finish_error "No se pudo calcular la huella de la configuración base."
        base_fingerprint="$base_tree $HOST"

        CURRENT_STEP="evaluación del manifiesto base"
        if [ ! -f "$BASE_MANIFEST" ] \
          || [ ! -f "$CACHE_DIR/base-fingerprint" ] \
          || [ "$(< "$CACHE_DIR/base-fingerprint")" != "$base_fingerprint" ]; then
          echo -e "\033[35m󰒓\033[0m Evaluando paquetes fijados actualmente..."
          evaluate_manifest "$BASE_TMP" \
            "No se pudo evaluar el manifiesto de paquetes fijado."
          ${pkgs.coreutils}/bin/mv -f "$BASE_TMP" "$BASE_MANIFEST"
          write_atomic "$CACHE_DIR/base-fingerprint" "$base_fingerprint"
        else
          echo "Reutilizando el manifiesto base sin cambios." >> "$RUN_LOG"
        fi

        echo -e "\033[34m󱓞\033[0m Actualizando flake inputs..."
        CURRENT_STEP="actualización de los flake inputs"
        update_code=1
        for attempt in 1 2 3; do
          echo "Intento $attempt de 3 para actualizar los inputs." >> "$RUN_LOG"
          if ${pkgs.nix}/bin/nix flake update --flake "$FLAKE_CACHE" >> "$RUN_LOG" 2>&1; then
            update_code=0
            break
          else
            update_code=$?
          fi
          [ "$attempt" -eq 3 ] || ${pkgs.coreutils}/bin/sleep "$((attempt * 5))"
        done
        if [ "$update_code" -ne 0 ]; then
          finish_error "No se pudieron actualizar los flake inputs tras 3 intentos." "$update_code"
        fi

        # El árbol incluye la configuración local y el lock candidato actualizado.
        run_logged "No se pudo registrar el lock candidato." \
          ${pkgs.git}/bin/git -C "$FLAKE_CACHE" add -A
        candidate_tree="$(${pkgs.git}/bin/git -C "$FLAKE_CACHE" write-tree 2>> "$RUN_LOG")" || \
          finish_error "No se pudo calcular la huella de la configuración."
        candidate_fingerprint="$base_tree $candidate_tree $HOST"

        # Apps locales: se comprueban siempre, aunque la config no cambie, para
        # que una versión nueva de Aurora aparezca sin esperar a un cambio.
        echo -e "\033[35m󰊠\033[0m Comprobando apps locales..."
        CURRENT_STEP="comprobación de apps locales"
        # La versión local se lee del propio recetario (o ./version), sin eval
        # del flake: así funciona también para paquetes que no están exportados.
        version_from_file() {
          if [ -f "$1/version" ]; then
            tr -d '\n' < "$1/version"
          else
            ${pkgs.gnugrep}/bin/grep -oE 'version = "[^"]+"' "$1/default.nix" | head -n1 | ${pkgs.gnused}/bin/sed -E 's/version = "([^"]+)"/\1/'
          fi
        }
        aurora_local="$(version_from_file "$FLAKE_CACHE/pkgs/aurora" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "Aurora" "mollie2999/Aurora" "$aurora_local" "v" >> "$RUN_LOG" 2>&1 || true
        pwvideo_local="$(version_from_file "$FLAKE_CACHE/pkgs/obs-pwvideo" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "obs-pwvideo" "hoshinolina/obs-pwvideo" "$pwvideo_local" "" >> "$RUN_LOG" 2>&1 || true
        aitum_local="$(version_from_file "$FLAKE_CACHE/pkgs/obs-aitum-vertical" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "obs-aitum-vertical" "Aitum/obs-vertical-canvas" "$aitum_local" "" >> "$RUN_LOG" 2>&1 || true
        audiomonitor_local="$(version_from_file "$FLAKE_CACHE/pkgs/obs-audio-monitor" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "obs-audio-monitor" "exeldro/obs-audio-monitor" "$audiomonitor_local" "" >> "$RUN_LOG" 2>&1 || true
        pngtuber_local="$(version_from_file "$FLAKE_CACHE/pkgs/pngtuber-remix" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "PNGTuber Remix" "MudkipWorld/PNGTuber-Remix" "$pngtuber_local" "v" >> "$RUN_LOG" 2>&1 || true
        ${pkgs.python3}/bin/python3 ${pythonScript} kernel "$FLAKE_CACHE/pkgs/cachyos-eac/sources.json" >> "$RUN_LOG" 2>&1 || true

        # Si ambos árboles son idénticos a los del último éxito, no es
        # necesario volver a evaluar sus listas de paquetes.
        if [ -f "$CACHE_DIR/fingerprint" ] \
          && [ -f "$CACHE_DIR/count" ] \
          && [ -f "$CACHE_DIR/summary.txt" ] \
          && [ "$(< "$CACHE_DIR/fingerprint")" = "$candidate_fingerprint" ]; then
          echo "Sin cambios desde la última comprobación." >> "$RUN_LOG"
          # El resumen se regenera con las apps locales recién consultadas.
          if [ -f "$CANDIDATE_MANIFEST" ] && [ -f "$BASE_MANIFEST" ]; then
            ${pkgs.python3}/bin/python3 ${pythonScript} compare \
              "$BASE_MANIFEST" "$CANDIDATE_MANIFEST" >> "$RUN_LOG" 2>&1 || true
          fi
          # Se vuelve a medir mientras el veredicto guardado no sea "aplicable":
          # con el mismo fingerprint un 0 antiguo no se revisaría nunca y la
          # actualización seguiría saliendo como no aplicable aun después de que
          # NixOS publique los binarios.
          applicable_state=""
          if [ -f "$CACHE_DIR/applicable" ]; then
            applicable_state="$(< "$CACHE_DIR/applicable")"
          fi
          if [ "$applicable_state" != "1" ]; then
            measure_applicability
          fi
          finish_success "$candidate_fingerprint"
          echo -e "\033[32m󰄬\033[0m Sin cambios desde la última comprobación."
          exit 0
        fi

        echo -e "\033[35m󰒓\033[0m Evaluando paquetes con los inputs nuevos..."
        CURRENT_STEP="evaluación del manifiesto candidato"
        evaluate_manifest "$CANDIDATE_TMP" \
          "No se pudo evaluar el manifiesto de paquetes candidato."
        ${pkgs.coreutils}/bin/mv -f "$CANDIDATE_TMP" "$CANDIDATE_MANIFEST"

        echo -e "\033[33m󰈙\033[0m Comparando versiones de programas..."
        CURRENT_STEP="comparación de versiones"
        run_logged "No se pudo generar el resumen de actualizaciones." \
          ${pkgs.python3}/bin/python3 ${pythonScript} compare \
          "$BASE_MANIFEST" "$CANDIDATE_MANIFEST"
        measure_applicability
        finish_success "$candidate_fingerprint"
        echo -e "\033[32m󰄬\033[0m Verificación completada.\n"
        if [ -f "$CACHE_DIR/summary.txt" ]; then
          cat "$CACHE_DIR/summary.txt"
        fi
        ;;

      apps-apply|--apps-apply)
        # Reescribe versión y hash de las apps locales con su última release.
        CURRENT_STEP="aplicación de apps locales"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps-apply "$FLAKE_DIR" ${appsRegistry}
        ;;

      kernel-apply|--kernel-apply)
        # Actualiza el kernel CachyOS-EAC (pide confirmacion salvo --yes).
        CURRENT_STEP="actualización del kernel CachyOS-EAC"
        ${pkgs.python3}/bin/python3 ${pythonScript} kernel-apply "$FLAKE_DIR" "''${2:-}"
        ;;

      gate|--gate|-g)
        # ¿Se puede aplicar una actualización de inputs sin compilar nada que no
        # sea propio? Trabaja sobre una copia desechable, así que el flake.lock
        # del repo no se toca. Salida: 0 = se puede, 3 = faltan binarios.
        exec 9>"$CACHE_DIR/gate.lock"
        if ! ${pkgs.util-linux}/bin/flock -n 9; then
          echo "Ya hay otra comprobación de actualizaciones en curso."
          exit 0
        fi

        case "$HOST" in
          ""|*[!A-Za-z0-9_-]*)
            echo "Hostname no válido para seleccionar el flake: '$HOST'" >&2
            exit 2
            ;;
        esac

        WORK="$(${pkgs.coreutils}/bin/mktemp -d)"
        trap '${pkgs.coreutils}/bin/rm -rf "$WORK"' EXIT
        ${pkgs.rsync}/bin/rsync -a --delete --exclude='.git' --exclude='target' \
          --exclude='result' "$FLAKE_DIR/" "$WORK/"
        ${pkgs.git}/bin/git -C "$WORK" init -q
        ${pkgs.git}/bin/git -C "$WORK" add -A

        echo "Actualizando inputs en la copia desechable..."
        if ! ${pkgs.nix}/bin/nix flake update --flake "$WORK" >"$WORK/update.log" 2>&1; then
          echo "No se pudieron actualizar los inputs; no se aplica nada." >&2
          ${pkgs.coreutils}/bin/tail -n 5 "$WORK/update.log" >&2
          exit 2
        fi

        echo "Midiendo qué habría que construir (dry-run)..."
        /run/current-system/sw/bin/nixos-rebuild dry-run --flake "$WORK#$HOST" \
          >"$WORK/dry.txt" 2>&1 || true

        gate_code=0
        ${pkgs.python3}/bin/python3 ${gateScript} analyze \
          "$WORK" "$WORK/dry.txt" "$CACHE_DIR" || gate_code=$?
        if [ "$gate_code" -eq 3 ]; then
          echo "Actualizacion NO aplicada. Forzala con 'rebuild update force'."
        fi
        exit "$gate_code"
        ;;

      banner)
        ${pkgs.python3}/bin/python3 ${pythonScript} banner
        ;;

      bar)
        # La barra Quickshell consulta este modo periódicamente; no hace falta
        # señalarla cuando cambia el estado.
        ${pkgs.python3}/bin/python3 ${pythonScript} bar
        ;;

      count)
        if [ -f "$CACHE_DIR/count" ]; then
          cat "$CACHE_DIR/count"
        else
          echo "0"
        fi
        ;;

      logs)
        if [ -f "$CACHE_DIR/latest.log" ]; then
          cat "$CACHE_DIR/latest.log"
        else
          echo "Todavía no hay un registro de comprobación."
        fi
        ;;

      show|list|status|*)
        ${pkgs.python3}/bin/python3 ${pythonScript} show
        ;;
    esac
  '';
in
script
