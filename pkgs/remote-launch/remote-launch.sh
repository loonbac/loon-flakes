# Lanza un binario o una URL en la sesión gráfica activa del usuario,
# desacoplado vía systemd-run --user, sin tocar ventanas existentes.
# Nunca mata ni cierra nada: solo crea unidades nuevas pi-remote-<app>-<ts>.
#
# Uso:
#   remote-launch --name <app> --binary <ruta> [--cwd <dir>] [-- <args...>]
#   remote-launch --name <app> --url <url>
# Salida: un JSON {ok,unit,host} en stdout (en servicio) y el log en
# journalctl --user -u <unit>.
set +e

runtime_dir=${REMOTE_LAUNCH_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/run/user/$(id -u 2>/dev/null || echo 1000)}}
x11_dir=${REMOTE_LAUNCH_X11_DIR:-/tmp/.X11-unix}
systemd_run_bin=${REMOTE_LAUNCH_SYSTEMD_RUN:-systemd-run}
hostname_file=${REMOTE_LAUNCH_HOSTNAME_FILE:-/proc/sys/kernel/hostname}

err_json() {
  printf '{"ok":false,"error":%s}\n' "$(printf '%s' "$1" | jq -Rs .)" >&2
  exit 1
}
is_valid_name() {
  case "$1" in
    [A-Za-z0-9]*[!A-Za-z0-9_-]*|'') return 1 ;;
    [A-Za-z0-9]*) return 0 ;;
    *) return 1 ;;
  esac
}
host_name() {
  local h
  h=$(cat "$hostname_file" 2>/dev/null)
  [ -n "$h" ] || h=$(hostname 2>/dev/null)
  case "$h" in
    ''|*[!A-Za-z0-9._-]*) h=unknown ;;
  esac
  printf '%s' "$h"
}
detect_wayland() {
  # Respeta WAYLAND_DISPLAY si su socket existe; si no, el primer wayland-*
  # del runtime dir. Vacío si no hay sesión Wayland.
  local s
  if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "$runtime_dir/$WAYLAND_DISPLAY" ]; then
    printf '%s' "$WAYLAND_DISPLAY"
    return
  fi
  for s in "$runtime_dir"/wayland-*; do
    [ -S "$s" ] && { basename "$s"; return; }
  done
  printf '%s' "${WAYLAND_DISPLAY:-}"
}
detect_display() {
  local s
  for s in "$x11_dir"/X*; do
    [ -S "$s" ] && { basename "$s" | sed 's/^X/:/'; return; }
  done
  printf '%s' "${DISPLAY:-}"
}

name="" binary="" url="" cwd=""
declare -a extra_args=()
usage() {
  cat <<'EOF'
Uso:
  remote-launch --name <app> --binary <ruta> [--cwd <dir>] [-- <args...>]
  remote-launch --name <app> --url <url>
Lanza desacoplado en la sesión gráfica activa (systemd-run --user) y
devuelve JSON {ok,unit,host}. Logs: journalctl --user -u <unit>.
Nunca mata ni cierra ventanas existentes.
EOF
}
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --name) [ $# -ge 2 ] || err_json "falta valor para --name"; name=$2; shift 2 ;;
    --binary) [ $# -ge 2 ] || err_json "falta valor para --binary"; binary=$2; shift 2 ;;
    --url) [ $# -ge 2 ] || err_json "falta valor para --url"; url=$2; shift 2 ;;
    --cwd) [ $# -ge 2 ] || err_json "falta valor para --cwd"; cwd=$2; shift 2 ;;
    --) shift; extra_args=("$@"); break ;;
    *) err_json "argumento desconocido: $1" ;;
  esac
done

is_valid_name "$name" || err_json "nombre inválido (solo [A-Za-z0-9_-]): $name"
if [ -n "$binary" ] && [ -n "$url" ]; then
  err_json "--binary y --url son excluyentes"
fi
if [ -z "$binary" ] && [ -z "$url" ]; then
  err_json "hace falta --binary o --url"
fi
if [ -n "$cwd" ] && [ ! -d "$cwd" ]; then
  err_json "cwd no es un directorio: $cwd"
fi

target=()
if [ -n "$url" ]; then
  case "$url" in
    *"'"*|*[[:space:]]*)
      err_json "url con caracteres no permitidos" ;;
  esac
  if ! printf '%s' "$url" | grep -qE '^[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+$'; then
    err_json "url con caracteres no permitidos"
  fi
  case "$url" in
    http://*|https://*|file:///*) ;;
    *) err_json "esquema de url no permitido (usa http/https/file): $url" ;;
  esac
  xdg_open=$(command -v xdg-open 2>/dev/null)
  [ -n "$xdg_open" ] || err_json "xdg-open no disponible en PATH"
  target=("$xdg_open" "$url")
else
  case "$binary" in
    */*)
      [ -x "$binary" ] || err_json "binario no ejecutable: $binary"
      target=("$binary")
      ;;
    *)
      resolved=$(command -v "$binary" 2>/dev/null)
      [ -n "$resolved" ] || err_json "binario no encontrado en PATH: $binary"
      target=("$resolved")
      ;;
  esac
  [ ${#extra_args[@]} -gt 0 ] && target+=("${extra_args[@]}")
fi

wayland_display=$(detect_wayland)
display=$(detect_display)
ts=$(date +%s)
unit="pi-remote-${name}-${ts}"

run_args=(--user --unit="$unit" --collect --setenv="XDG_RUNTIME_DIR=$runtime_dir")
[ -n "$cwd" ] && run_args+=("--working-directory=$cwd")
[ -n "$wayland_display" ] && run_args+=("--setenv=WAYLAND_DISPLAY=$wayland_display")
[ -n "$display" ] && run_args+=("--setenv=DISPLAY=$display")

"$systemd_run_bin" "${run_args[@]}" "${target[@]}" >/dev/null 2>&1 \
  || err_json "systemd-run falló al crear la unidad $unit"

jq -cn --arg unit "$unit" --arg host "$(host_name)" '{ok:true,unit:$unit,host:$host}'
