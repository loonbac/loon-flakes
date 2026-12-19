# Script "mpvpaper-wallpaper": fondo de pantalla animado con mpvpaper.
# Detecta cualquier video en ~/Videos/Wallpapers y permite setearlo.
#
# Una instancia de mpvpaper por salida cuando niri reporta salidas; si no,
# cae a una sola instancia ALL (comportamiento original, laptop/sin niri).
# Los motivos de pausa pueden ser globales o por salida.
#
# Uso:
#   mpvpaper-wallpaper            # reproduce el video seteado (o el único/primero)
#   mpvpaper-wallpaper set NOMBRE # setea y reproduce un video específico
#   mpvpaper-wallpaper list       # lista los videos disponibles
#   mpvpaper-wallpaper pause [MOTIVO] [DUEÑO] [SALIDA] # pausa por IPC; sin SALIDA es global
#   mpvpaper-wallpaper resume [MOTIVO] [SALIDA]        # sin motivo retira todos; con motivo y sin SALIDA lo quita de todas las salidas
#   mpvpaper-wallpaper reasons    # motivos activos: motivo (o salida/motivo), antigüedad y dueño
#   mpvpaper-wallpaper reconcile  # retira motivos huérfanos y ajusta la pausa por salida
#   mpvpaper-wallpaper status     # una línea por salida en multi-monitor; si no, playing/paused/stopped
#   mpvpaper-wallpaper stop       # detiene el fondo animado
{ pkgs, lib, accent-wallpaper }:

let
  wallpapersDir = "$HOME/Videos/Wallpapers";
  stateFile = "$HOME/.config/mpvpaper/current.txt";
  # mpvpaper de nixpkgs ya es 1.9 (incluye el fix de fences OpenGL #132).
  mpvpaperFixed = pkgs.mpvpaper;
in
let
  script = pkgs.writeShellScriptBin "mpvpaper-wallpaper" ''
  set -euo pipefail

  DIR="${wallpapersDir}"
  STATE="${stateFile}"
  MPVPAPER="${mpvpaperFixed}/bin/mpvpaper"
  RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}"
  IPC_DIR="$RUNTIME_DIR/mpvpaper-wallpaper"
  IPC="$IPC_DIR/mpv.sock"
  CHANGE_LOCK="$IPC_DIR/change.lock"
  PAUSE_DIR="$IPC_DIR/paused.d"
  FADE_DURATION="0.8"

  ensure_state_dir() {
    mkdir -p "$(dirname "$STATE")"
  }

  ensure_runtime_dir() {
    mkdir -p "$IPC_DIR"
    chmod 700 "$IPC_DIR"
  }

  # Matar cualquier instancia de mpvpaper en ejecución.
  # OJO 1: el proceso real se renombra a ".mpvpaper-wrapp", así que
  #   pkill -x 'mpvpaper' NO lo encuentra.
  # OJO 2: pkill -f matchea su PROPIA línea de comando y también la de este
  #   script: su ruta termina en ".../bin/mpvpaper-wallpaper", que contiene
  #   "bin/mpvpaper". Por eso usamos el patrón "bin/mpvpaper " (con espacio al
  #   final): el proceso real es "/nix/store/.../bin/mpvpaper -o ..." y termina
  #   con espacio, mientras que "mpvpaper-wallpaper" NO tiene espacio tras
  #   "mpvpaper". El bracket [b] evita que pkill se mate a sí mismo.
  stop_wallpaper() {
    pkill -f '[b]in/mpvpaper ' 2>/dev/null || true
    rm -f "$IPC" "$IPC".next-* "$IPC_DIR"/mpv-*.sock "$IPC_DIR"/mpv-*.sock.next-* 2>/dev/null || true
  }

  # Descubre salidas de niri. Una por línea; vacío si no hay niri o no hay salidas.
  discover_outputs() {
    local json
    command -v niri >/dev/null 2>&1 || return 0
    json="$(niri msg -j outputs 2>/dev/null)" || return 0
    [ -n "$json" ] || return 0
    printf '%s' "$json" | ${pkgs.python3}/bin/python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    raise SystemExit(0)
if isinstance(data, dict):
    for name in data.keys():
        if isinstance(name, str) and name:
            print(name)
' 2>/dev/null || true
  }

  _outputs_loaded=0
  outputs=()
  load_outputs() {
    [ "$_outputs_loaded" = 1 ] && return 0
    _outputs_loaded=1
    local line
    while IFS= read -r line; do
      [ -n "$line" ] && outputs+=("$line")
    done < <(discover_outputs)
  }

  is_single_mode() {
    load_outputs
    [ "''${#outputs[@]}" -le 1 ]
  }

  single_output_name() {
    load_outputs
    if [ "''${#outputs[@]}" -eq 1 ]; then
      printf '%s' "''${outputs[0]}"
    fi
  }

  single_target() {
    load_outputs
    if [ "''${#outputs[@]}" -eq 1 ]; then
      printf '%s' "''${outputs[0]}"
    else
      echo "ALL"
    fi
  }

  socket_for_output() {
    local output=''${1:-}
    if [ -z "$output" ] || is_single_mode; then
      echo "$IPC"
      return
    fi
    local safe
    safe="$(printf '%s' "$output" | tr -c 'A-Za-z0-9._:-' '_')"
    echo "$IPC_DIR/mpv-$safe.sock"
  }

  all_ipc_sockets() {
    load_outputs
    if is_single_mode; then
      echo "$IPC"
      return
    fi
    local output
    for output in "''${outputs[@]}"; do
      socket_for_output "$output"
    done
  }

  start_wallpaper() {
    local video=$1
    local socket=$2
    local transition=$3
    local target=''${4:-ALL}
    local transition_graph
    local flags
    ensure_runtime_dir
    rm -f "$socket"
    # mpvpaper reenvía estas opciones a la instancia libmpv que renderiza el
    # wallpaper. El socket queda en el runtime privado del usuario, nunca en
    # /tmp, y permite pausar sin destruir la superficie layer-shell.
    flags="no-audio --loop-file=inf --panscan=1 --profile=fast --no-cache --osc=no --input-ipc-server=$socket"
    if [ "$transition" = fade ]; then
      # El proceso nuevo se compone sobre el anterior. El filtro genera alpha
      # y hace un fade-in desde transparente; al terminar se elimina para no
      # mantener el coste del filtro durante toda la reproducción.
      transition_graph="format=rgba,split=2[clear][live];[clear]lutrgb=a=0[transparent];[transparent][live]xfade=transition=fade:duration=$FADE_DURATION:offset=0"
      flags="$flags --background=none --vf=lavfi=[$transition_graph]"
    fi
    setsid "$MPVPAPER" -o "$flags" "$target" "$video" >/dev/null 2>&1 &
    STARTED_PID=$!
  }

  send_ipc_to() {
    local socket=$1
    local payload=$2
    printf '%s\n' "$payload" \
      | ${pkgs.socat}/bin/socat -T 1 - "UNIX-CONNECT:$socket" 2>/dev/null
  }

  send_ipc_quiet_to() {
    local socket=$1
    local payload=$2
    [ -S "$socket" ] || return 0
    send_ipc_to "$socket" "$payload" >/dev/null || true
  }

  send_ipc_quiet_all() {
    local payload=$1
    local socket
    while IFS= read -r socket; do
      [ -n "$socket" ] || continue
      send_ipc_quiet_to "$socket" "$payload"
    done < <(all_ipc_sockets)
  }

  # El motivo se convierte en nombre de archivo y el dueño en token de
  # procedencia, así que ambos comparten alfabeto.
  validate_token() {
    case "$1" in
      ""|*[!A-Za-z0-9._:-]*)
        echo "mpvpaper-wallpaper: $2 inválido: $1" >&2
        return 1
        ;;
    esac
  }

  validate_pause_reason() { validate_token "$1" "motivo de pausa"; }
  validate_owner() { validate_token "$1" "dueño de pausa"; }
  validate_output() { validate_token "$1" "salida"; }

  marker_file() {
    local reason=$1
    local output=''${2:-}
    if [ -z "$output" ]; then
      echo "$PAUSE_DIR/$reason"
    else
      echo "$PAUSE_DIR/$output--$reason"
    fi
  }

  query_paused_socket() {
    local socket=$1
    local response
    [ -S "$socket" ] || return 1
    response="$(send_ipc_to "$socket" '{"command":["get_property","pause"]}' || true)"
    case "$response" in
      *'"data":true'*) return 0 ;;
      *) return 1 ;;
    esac
  }

  has_any_pause_reasons() {
    local marker
    [ -d "$PAUSE_DIR" ] || return 1
    for marker in "$PAUSE_DIR"/*; do
      [ -f "$marker" ] && return 0
    done
    return 1
  }

  has_pause_reasons_for_output() {
    local output=''${1:-}
    local marker name
    [ -d "$PAUSE_DIR" ] || return 1
    for marker in "$PAUSE_DIR"/*; do
      [ -f "$marker" ] || continue
      name="''${marker##*/}"
      case "$name" in
        *--*)
          # En modo simple una sola instancia cubre todo: cualquier motivo
          # por salida también la pausa.
          if is_single_mode; then
            return 0
          fi
          [ "''${name%%--*}" = "$output" ] && return 0
          ;;
        *)
          # Marcador global: aplica a todas las salidas.
          return 0
          ;;
      esac
    done
    return 1
  }

  # Procedencia de cada motivo. El marcador guarda cuándo y quién lo creó: así
  # un motivo olvidado es visible por su antigüedad y retirable cuando su dueño
  # ya no existe, en lugar de quedar pegado durante días.
  write_marker() {
    local reason=$1
    local owner=$2
    local output=''${3:-}
    local file
    mkdir -p "$PAUSE_DIR"
    file="$(marker_file "$reason" "$output")"
    {
      echo "epoch=$(date +%s)"
      echo "origin=$owner"
    } > "$file"
  }

  marker_field() {
    sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1
  }

  pid_alive() {
    local pid=''${1#pid:}
    pid=''${pid%%:*}
    [ -n "$pid" ] || return 1
    kill -0 "$pid" 2>/dev/null
  }

  humanize_age() {
    local secs=$1 day hour min sec
    [ "$secs" -ge 0 ] || secs=0
    day=$((secs / 86400))
    hour=$(((secs % 86400) / 3600))
    min=$(((secs % 3600) / 60))
    sec=$((secs % 60))
    if [ "$day" -gt 0 ]; then
      printf '%dd%dh' "$day" "$hour"
    elif [ "$hour" -gt 0 ]; then
      printf '%dh%dm' "$hour" "$min"
    elif [ "$min" -gt 0 ]; then
      printf '%dm%ds' "$min" "$sec"
    else
      printf '%ds' "$sec"
    fi
  }

  # Un motivo con dueño 'pid:N' solo puede retirarlo ese proceso. Si murió
  # (watcher reiniciado, perfil de energía terminado a la fuerza) el motivo
  # queda sin nadie que lo retire y pausa el fondo para siempre: se descarta.
  # Los motivos 'cli' los retira una persona con 'resume', nunca el script.
  # Los avisos van a stderr para no ensuciar la salida de 'status'.
  prune_orphans() {
    local marker name origin
    [ -d "$PAUSE_DIR" ] || return 0
    for marker in "$PAUSE_DIR"/*; do
      [ -f "$marker" ] || continue
      origin="$(marker_field "$marker" origin)"
      case "$origin" in
        pid:*) pid_alive "$origin" && continue ;;
        *) continue ;;
      esac
      name="''${marker##*/}"
      rm -f "$marker"
      PRUNED=1
      # Registrar qué salida quedó afectada para que reconcile solo reanude ahí.
      case "$name" in
        *--*) PRUNED_OUTPUTS="''${PRUNED_OUTPUTS:-} ''${name%%--*} " ;;
        *) PRUNED_GLOBAL=1 ;;
      esac
      echo "mpvpaper-wallpaper: retirado $name (dueño $origin ya no existe)" >&2
    done
  }

  preserve_manual_for_output() {
    local output=''${1:-}
    local sock
    sock="$(socket_for_output "$output")"
    if ! has_pause_reasons_for_output "$output" && query_paused_socket "$sock"; then
      if is_single_mode; then
        # En modo simple el marcador global conserva la semántica histórica.
        write_marker manual cli ""
      else
        write_marker manual cli "$output"
      fi
    fi
  }

  preserve_manual_for_pause() {
    local output=''${1:-}
    if [ -n "$output" ]; then
      preserve_manual_for_output "$output"
      return
    fi
    load_outputs
    if is_single_mode; then
      preserve_manual_for_output "$(single_output_name)"
      return
    fi
    local out
    for out in "''${outputs[@]}"; do
      preserve_manual_for_output "$out"
    done
  }

  pause_for() {
    local reason=$1
    local owner=''${2:-cli}
    local output=''${3:-}
    validate_pause_reason "$reason"
    validate_owner "$owner"
    [ -z "$output" ] || validate_output "$output"
    ensure_runtime_dir
    mkdir -p "$PAUSE_DIR"

    # Si otro componente pausó directamente una instancia iniciada con una
    # versión anterior del script, preservar esa pausa como manual solo en la
    # instancia afectada.
    if [ "$reason" != manual ]; then
      preserve_manual_for_pause "$output"
    fi

    write_marker "$reason" "$owner" "$output"
    if [ -n "$output" ]; then
      send_ipc_quiet_to "$(socket_for_output "$output")" '{"command":["set_property","pause",true]}'
    else
      send_ipc_quiet_all '{"command":["set_property","pause",true]}'
    fi
  }

  reconcile_instances_unpause() {
    load_outputs
    if is_single_mode; then
      if ! has_pause_reasons_for_output "$(single_output_name)"; then
        send_ipc_quiet_to "$IPC" '{"command":["set_property","pause",false]}'
      fi
      return 0
    fi
    local output
    for output in "''${outputs[@]}"; do
      if ! has_pause_reasons_for_output "$output"; then
        send_ipc_quiet_to "$(socket_for_output "$output")" '{"command":["set_property","pause",false]}'
      fi
    done
  }

  resume_for() {
    local reason=$1
    local output=''${2:-}
    local marker
    validate_pause_reason "$reason"
    [ -z "$output" ] || validate_output "$output"

    if [ -n "$output" ]; then
      marker="$(marker_file "$reason" "$output")"
      # No tocar el estado de reproducción si este actor nunca adquirió la
      # pausa. Así un watcher recién iniciado no deshace una pausa ajena.
      [ -f "$marker" ] || return 0
      rm -f "$marker"
      if ! has_pause_reasons_for_output "$output"; then
        send_ipc_quiet_to "$(socket_for_output "$output")" '{"command":["set_property","pause",false]}'
      fi
      return 0
    fi

    # Sin salida: retira ese motivo de todos lados (global y por salida).
    local found=0
    marker="$PAUSE_DIR/$reason"
    if [ -f "$marker" ]; then
      rm -f "$marker"
      found=1
    fi
    local m
    if [ -d "$PAUSE_DIR" ]; then
      for m in "$PAUSE_DIR"/*--"$reason"; do
        [ -f "$m" ] || continue
        rm -f "$m"
        found=1
      done
    fi
    [ "$found" = 1 ] || return 0

    # Recalcular cada instancia: solo reanuda las que ya no tienen motivos.
    reconcile_instances_unpause
  }

  # Motivos activos: motivo (o salida/motivo), antigüedad y dueño, separados
  # por tabuladores. Sin la antigüedad un 'manual' de hace días se ve igual que
  # una ventana opaca tapando el fondo ahora mismo. No muta nada: solo
  # 'reconcile' retira.
  list_reasons() {
    local marker name origin epoch age display
    [ -d "$PAUSE_DIR" ] || return 0
    for marker in "$PAUSE_DIR"/*; do
      [ -f "$marker" ] || continue
      name="''${marker##*/}"
      case "$name" in
        *--*) display="''${name%%--*}/''${name#*--}" ;;
        *)    display="$name" ;;
      esac
      origin="$(marker_field "$marker" origin)"
      epoch="$(marker_field "$marker" epoch)"
      [ -n "$origin" ] || origin=desconocido
      age='?'
      if [ -n "$epoch" ] && [ "$epoch" -eq "$epoch" ] 2>/dev/null; then
        age="$(humanize_age "$(( $(date +%s) - epoch ))")"
      fi
      case "$origin" in
        pid:*) pid_alive "$origin" || origin="$origin (huérfano)" ;;
      esac
      printf '%s\t%s\t%s\n' "$display" "$age" "$origin"
    done
  }

  # 'resume' sin motivo es una orden explícita del usuario: retira todos los
  # motivos, incluidos los que dejó otro actor. Quien sabe qué pausó
  # (opaque-window, power-profile) sigue nombrando su motivo.
  resume_all() {
    local marker
    if [ -d "$PAUSE_DIR" ]; then
      for marker in "$PAUSE_DIR"/*; do
        [ -f "$marker" ] || continue
        rm -f "$marker"
      done
    fi
    send_ipc_quiet_all '{"command":["set_property","pause",false]}'
  }

  # Deja la reproducción acorde a los motivos que sobreviven. Nunca reanuda
  # por su cuenta: solo cuando esta llamada retiró el último motivo (o un
  # motivo global) que afectaba a esa instancia. Una pausa hecha directamente
  # en el socket IPC de mpv, sin marcador, es estado válido del usuario.
  reconcile() {
    PRUNED=0
    PRUNED_GLOBAL=0
    PRUNED_OUTPUTS=""
    prune_orphans
    load_outputs
    if is_single_mode; then
      if has_pause_reasons_for_output "$(single_output_name)"; then
        send_ipc_quiet_to "$IPC" '{"command":["set_property","pause",true]}'
      elif [ "$PRUNED" = 1 ]; then
        send_ipc_quiet_to "$IPC" '{"command":["set_property","pause",false]}'
      fi
      return 0
    fi
    local output
    for output in "''${outputs[@]}"; do
      if has_pause_reasons_for_output "$output"; then
        send_ipc_quiet_to "$(socket_for_output "$output")" '{"command":["set_property","pause",true]}'
      elif [ "$PRUNED_GLOBAL" = 1 ]; then
        send_ipc_quiet_to "$(socket_for_output "$output")" '{"command":["set_property","pause",false]}'
      else
        case "$PRUNED_OUTPUTS" in
          *" $output "*) send_ipc_quiet_to "$(socket_for_output "$output")" '{"command":["set_property","pause",false]}' ;;
        esac
      fi
    done
  }

  apply_pause_reasons_for() {
    local socket=$1
    local output=''${2:-}
    if has_pause_reasons_for_output "$output"; then
      send_ipc_to "$socket" '{"command":["set_property","pause",true]}' >/dev/null || true
    fi
  }

  wait_for_video() {
    local socket=$1
    local response
    local attempt
    for attempt in $(seq 1 100); do
      if [ -S "$socket" ]; then
        response="$(send_ipc_to "$socket" '{"command":["get_property","video-out-params"]}' || true)"
        case "$response" in
          *'"data":{'*) return 0 ;;
        esac
      fi
      sleep 0.05
    done
    return 1
  }

  stop_pids() {
    local pid
    local attempt
    for pid in "$@"; do
      kill "$pid" 2>/dev/null || true
    done
    for attempt in $(seq 1 20); do
      local alive=false
      for pid in "$@"; do
        if kill -0 "$pid" 2>/dev/null; then
          alive=true
          break
        fi
      done
      [ "$alive" = false ] && return 0
      sleep 0.05
    done
    for pid in "$@"; do
      kill -KILL "$pid" 2>/dev/null || true
    done
  }

  old_pids_for_socket() {
    local socket=$1
    ${pkgs.procps}/bin/ps -eo pid= -o args= 2>/dev/null \
      | while IFS= read -r line; do
          case "$line" in
            *"bin/mpvpaper "*"--input-ipc-server=$socket"*)
              set -- $line
              printf '%s\n' "$1"
              ;;
          esac
        done
  }

  prepare_accent() {
    local video=$1
    # Publicar la paleta antes de crear la superficie que hará el fade. En
    # selecciones repetidas accent-wallpaper responde desde su caché.
    if "${accent-wallpaper}/bin/accent-wallpaper" from "$video" >/dev/null 2>&1; then
      # Dar un frame antes de publicar la paleta que consume la barra.
      ${pkgs.coreutils}/bin/sleep 0.05
      return 0
    fi
    echo "mpvpaper-wallpaper: no se pudo preparar la paleta; se conserva la anterior" >&2
    return 1
  }

  transition_all_outputs() {
    local video=$1
    load_outputs
    PRUNED=0; PRUNED_GLOBAL=0; PRUNED_OUTPUTS=""
    prune_orphans

    local -a _t_outputs=() _t_sockets=() _t_targets=() _t_nexts=() _t_olds=() _t_pids=()

    if is_single_mode; then
      _t_outputs=("$(single_output_name)")
      _t_sockets=("$IPC")
      _t_targets=("$(single_target)")
    else
      local o
      for o in "''${outputs[@]}"; do
        _t_outputs+=("$o")
        _t_sockets+=("$(socket_for_output "$o")")
        _t_targets+=("$o")
      done
    fi

    local i socket target next_ipc old_pids
    for i in "''${!_t_outputs[@]}"; do
      socket="''${_t_sockets[$i]}"
      target="''${_t_targets[$i]}"
      next_ipc="$socket.next.$$.$i"
      old_pids="$(old_pids_for_socket "$socket")"
      start_wallpaper "$video" "$next_ipc" fade "$target"
      _t_nexts+=("$next_ipc")
      _t_olds+=("$old_pids")
      _t_pids+=("$STARTED_PID")
    done

    local failed=0
    for i in "''${!_t_outputs[@]}"; do
      if ! wait_for_video "''${_t_nexts[$i]}"; then
        kill "''${_t_pids[$i]}" 2>/dev/null || true
        rm -f "''${_t_nexts[$i]}"
        echo "mpvpaper-wallpaper: el wallpaper nuevo no llegó a cargar (''${_t_targets[$i]})" >&2
        failed=1
      fi
    done

    if [ "$failed" = 1 ]; then
      # Limpiar los que sí cargaron: conservar las instancias viejas.
      for i in "''${!_t_outputs[@]}"; do
        if [ -S "''${_t_nexts[$i]}" ]; then
          kill "''${_t_pids[$i]}" 2>/dev/null || true
          rm -f "''${_t_nexts[$i]}"
        fi
      done
      return 1
    fi

    # El tiempo del filtro comienza con el primer frame decodificado.
    sleep "$FADE_DURATION"

    for i in "''${!_t_outputs[@]}"; do
      [ -z "''${_t_olds[$i]}" ] || stop_pids ''${_t_olds[$i]}
      rm -f "''${_t_sockets[$i]}"
      mv "''${_t_nexts[$i]}" "''${_t_sockets[$i]}"
      send_ipc_to "''${_t_sockets[$i]}" '{"command":["set_property","vf",""]}' >/dev/null || true
      apply_pause_reasons_for "''${_t_sockets[$i]}" "''${_t_outputs[$i]}"
    done
  }

  start_all_outputs() {
    local video=$1
    load_outputs
    PRUNED=0; PRUNED_GLOBAL=0; PRUNED_OUTPUTS=""
    prune_orphans

    if is_single_mode; then
      start_wallpaper "$video" "$IPC" none "$(single_target)"
      if wait_for_video "$IPC"; then
        apply_pause_reasons_for "$IPC" "$(single_output_name)"
      fi
      return 0
    fi

    local output sock
    for output in "''${outputs[@]}"; do
      start_wallpaper "$video" "$(socket_for_output "$output")" none "$output"
    done
    # Esperar y aplicar motivos por instancia.
    for output in "''${outputs[@]}"; do
      sock="$(socket_for_output "$output")"
      if wait_for_video "$sock"; then
        apply_pause_reasons_for "$sock" "$output"
      fi
    done
  }

  status_one() {
    local socket=$1
    if [ ! -S "$socket" ]; then
      echo stopped
    else
      local response
      response="$(send_ipc_to "$socket" '{"command":["get_property","pause"]}' || true)"
      case "$response" in
        *'"data":true'*) echo paused ;;
        *'"data":false'*) echo playing ;;
        *) echo unavailable ;;
      esac
    fi
  }

  list_videos() {
    # Busca videos en la carpeta (mp4, webm, mkv, gif, etc.) por orden alfabético.
    find "$DIR" -maxdepth 1 -type f \( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.gif' \) -printf '%f\n' | sort
  }

  case "''${1:-}" in
    stop)
      stop_wallpaper
      exit 0
      ;;
    pause)
      pause_for "''${2:-manual}" "''${3:-cli}" "''${4:-}"
      exit 0
      ;;
    resume)
      if [ -n "''${2:-}" ]; then
        resume_for "$2" "''${3:-}"
      else
        resume_all
      fi
      exit 0
      ;;
    reasons)
      list_reasons
      exit 0
      ;;
    reconcile)
      reconcile
      exit 0
      ;;
    status)
      load_outputs
      if is_single_mode; then
        status_one "$IPC"
      else
        for output in "''${outputs[@]}"; do
          printf '%s\t%s\n' "$output" "$(status_one "$(socket_for_output "$output")")"
        done
      fi
      exit 0
      ;;
    list)
      list_videos
      exit 0
      ;;
    set)
      ensure_runtime_dir
      # Serializa clicks rápidos del selector sin heredar el lock al proceso
      # persistente de mpvpaper.
      if [ "''${MPVPAPER_WALLPAPER_LOCKED:-0}" != 1 ]; then
        exec ${pkgs.util-linux}/bin/flock --close "$CHANGE_LOCK" \
          ${pkgs.coreutils}/bin/env MPVPAPER_WALLPAPER_LOCKED=1 "$0" "$@"
      fi
      NAME="''${2:-}"
      if [ -z "$NAME" ]; then
        echo "Uso: mpvpaper-wallpaper set NOMBRE" >&2
        exit 1
      fi
      VIDEO="$DIR/$NAME"
      if [ ! -f "$VIDEO" ]; then
        echo "No existe el video: $NAME" >&2
        exit 1
      fi
      OLD_VIDEO=""
      if [ -f "$STATE" ]; then
        OLD_NAME="$(cat "$STATE")"
        [ -f "$DIR/$OLD_NAME" ] && OLD_VIDEO="$DIR/$OLD_NAME"
      fi
      ensure_state_dir
      prepare_accent "$VIDEO" || true
      if transition_all_outputs "$VIDEO"; then
        echo "$NAME" > "$STATE"
      else
        # Si el video nuevo no carga, conservar tanto el state como los colores
        # del wallpaper que sigue visible.
        [ -z "$OLD_VIDEO" ] || prepare_accent "$OLD_VIDEO" || true
        exit 1
      fi
      ;;
    *)
      # Sin argumentos: usa el seteado, o el único/primero si no hay state.
      VIDEOS="$(list_videos)"
      if [ -z "$VIDEOS" ]; then
        echo "No hay videos en $DIR" >&2
        exit 1
      fi

      if [ -f "$STATE" ]; then
        NAME="$(cat "$STATE")"
        if [ -f "$DIR/$NAME" ]; then
          VIDEO="$DIR/$NAME"
        else
          # El video seteado ya no existe: cae al primero disponible.
          VIDEO="$DIR/$(echo "$VIDEOS" | head -1)"
        fi
      else
        VIDEO="$DIR/$(echo "$VIDEOS" | head -1)"
      fi

      prepare_accent "$VIDEO" || true
      stop_wallpaper
      # Desacoplado del shell padre: sobrevive a la sesión que lo lanzó.
      start_all_outputs "$VIDEO"
      ;;
  esac
  '';

  # Pruebas enfocadas de los motivos de pausa: procedencia, antigüedad, motivos
  # huérfanos y la semántica de resume. No necesitan mpvpaper ni una sesión
  # gráfica, que es justo la parte que puede regresionar en silencio.
  focusedTests = pkgs.runCommand "mpvpaper-wallpaper-reasons-tests" {
    nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.findutils pkgs.gnugrep pkgs.gnused pkgs.procps pkgs.python3 ];
  } ''
    ${pkgs.bash}/bin/bash ${./tests/reasons.sh} ${script}/bin/mpvpaper-wallpaper
    touch $out
  '';
in
script.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    tests = (old.passthru.tests or { }) // { focused = focusedTests; };
  };
})
