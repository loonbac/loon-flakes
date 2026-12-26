# Estado del host en un único JSON (<100 ms) para decidir elegibilidad de
# builds en el pool de runners: gaming en el PC, AC/temperatura en la laptop,
# disco/RAM en ambos. Las variables HOST_HEALTH_*_ROOT reorientan las lecturas
# a árboles falsos para los tests deterministas (sin hardware).
set +e

sysfs=${HOST_HEALTH_SYSFS_ROOT:-/sys}
procfs=${HOST_HEALTH_PROC_ROOT:-/proc}
runtime_dir=${HOST_HEALTH_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/run/user/$(id -u 2>/dev/null || echo 1000)}}
x11_dir=${HOST_HEALTH_X11_DIR:-/tmp/.X11-unix}
disk_path=${HOST_HEALTH_DISK_PATH:-/}

read_value() { cat "$1" 2>/dev/null; }
is_number() { case "$1" in ''|*[!0-9.]*|*.*.*) return 1 ;; *) return 0 ;; esac; }
is_int() { case "$1" in ''|*[!0-9-]*|--*) return 1 ;; *) return 0 ;; esac; }

host_name() {
  local h
  h=$(read_value "$procfs/sys/kernel/hostname")
  [ -n "$h" ] || h=$(hostname 2>/dev/null)
  case "$h" in
    ''|*[!A-Za-z0-9._-]*) h=unknown ;;
  esac
  printf '%s' "$h"
}
core_count() {
  local n
  n=$(grep -c '^processor' "$procfs/cpuinfo" 2>/dev/null)
  is_int "$n" && [ "$n" -gt 0 ] && { printf '%s' "$n"; return; }
  n=$(nproc 2>/dev/null)
  is_int "$n" && [ "$n" -gt 0 ] && { printf '%s' "$n"; return; }
  printf '1'
}
avail_ram_gb() {
  local kb
  kb=$(awk '/^MemAvailable:/ {print $2; exit}' "$procfs/meminfo" 2>/dev/null)
  is_int "$kb" || { printf '0'; return; }
  awk -v kb="$kb" 'BEGIN { printf "%g", kb / 1048576 }'
}
free_disk_gb() {
  # HOST_HEALTH_FREE_DISK_GB permite fijar el valor en tests/fakes.
  if is_number "${HOST_HEALTH_FREE_DISK_GB:-}"; then
    printf '%s' "$HOST_HEALTH_FREE_DISK_GB"
    return
  fi
  local kb
  kb=$(df --output=avail -k "$disk_path" 2>/dev/null | tail -n 1 | tr -dc '0-9')
  is_int "$kb" || { printf '0'; return; }
  awk -v kb="$kb" 'BEGIN { printf "%g", kb / 1048576 }'
}
load_1m() {
  local v
  v=$(awk '{print $1; exit}' "$procfs/loadavg" 2>/dev/null)
  is_number "$v" && printf '%s' "$v" || printf '0'
}
has_display() {
  local s
  for s in "$runtime_dir"/wayland-*; do
    [ -S "$s" ] && return 0
  done
  for s in "$x11_dir"/X*; do
    [ -S "$s" ] && return 0
  done
  return 1
}
on_ac() {
  local supply type online found=0
  for supply in "$sysfs"/class/power_supply/*; do
    [ -d "$supply" ] || continue
    type=$(read_value "$supply/type") || continue
    [ "$type" = Mains ] || continue
    found=1
    online=$(read_value "$supply/online") || continue
    [ "$online" = 1 ] && return 0
  done
  # Sin fuente Mains (escritorio sin batería): se asume alimentación de red.
  [ "$found" = 0 ]
}
milli_to_c() {
  case "$1" in
    ''|*[!0-9-]*) return 1 ;;
  esac
  printf '%s' $(( $1 / 1000 ))
}
hwmon_temp_by_label() {
  local wanted_name=$1 wanted_label=$2 hwmon name label milli
  for hwmon in "$sysfs"/class/hwmon/hwmon*; do
    [ -d "$hwmon" ] || continue
    name=$(read_value "$hwmon/name") || continue
    [ "$name" = "$wanted_name" ] || continue
    for label in "$hwmon"/temp*_label; do
      [ -f "$label" ] || continue
      [ "$(read_value "$label")" = "$wanted_label" ] || continue
      milli=$(read_value "${label%_label}")
      milli_to_c "$milli" && return 0
    done
  done
  return 1
}
cpu_temp_c() {
  # Mismo criterio que laptop-power-profile (+ k10temp/Tctl en el PC Ryzen):
  # coretemp Package id 0, zona x86_pkg_temp, dell_ddv CPU, k10temp Tctl.
  local zone type milli
  hwmon_temp_by_label coretemp 'Package id 0' && return 0
  for zone in "$sysfs"/class/thermal/thermal_zone*; do
    [ -d "$zone" ] || continue
    type=$(read_value "$zone/type") || continue
    [ "$type" = x86_pkg_temp ] || continue
    milli=$(read_value "$zone/temp")
    milli_to_c "$milli" && return 0
  done
  hwmon_temp_by_label dell_ddv CPU && return 0
  hwmon_temp_by_label k10temp Tctl && return 0
  return 1
}
resolve_gamemode_bin() {
  # Override de tests, gamemoded en PATH (bin/) y respaldo ../libexec/gamemoded.
  local d
  if [ -n "${HOST_HEALTH_GAMEMODE_BIN:-}" ]; then printf '%s' "$HOST_HEALTH_GAMEMODE_BIN"; return; fi
  command -v gamemoded 2>/dev/null && return
  for d in ${PATH//:/ }; do [ -x "$d/../libexec/gamemoded" ] && printf '%s' "$d/../libexec/gamemoded" && return; done
}
gpu_load_pct() {
  # % ocupado si existe gpu_busy_percent (AMD); 0 en caso contrario.
  local f v
  for f in "$sysfs"/class/drm/card*/device/gpu_busy_percent; do
    [ -f "$f" ] || continue
    v=$(read_value "$f")
    is_int "$v" && { printf '%s' "$v"; return; }
  done
  printf '0'
}
gaming_active() {
  local comm_file comm gpu
  for comm_file in "$procfs"/[0-9]*/comm; do
    [ -f "$comm_file" ] || continue
    comm=$(read_value "$comm_file") || continue
    case "$comm" in
      # gamemoded NO cuenta por sí solo: el demonio vive ocioso sin juego.
      gamescope|wine|wine64|wineserver|lutris|reaper|dolphin-emu|rpcs3|pcsx2|cemu|xemu|yuzu|ryujinx) return 0 ;;
    esac
  done
  # Umbral GPU como disparador único: 80%. Con 35% el escritorio de
  # nixos-pc marca 36-40% sostenido en idle (mpvpaper, Equibop, PORT,
  # gpu-screen-recorder) y quedaba inelegible permanente sin jugar nada;
  # un juego real satura la GPU. Procesos y GameMode activo siguen siendo
  # la señal primaria.
  gpu=$(gpu_load_pct)
  [ "$gpu" -ge 80 ] && return 0
  # Estado real de GameMode: el demonio puede estar vivo sin ningún juego
  # ("gamemode is inactive"). Solo "is active" cuenta como gaming.
  gamemode_bin=$(resolve_gamemode_bin)
  if [ -n "$gamemode_bin" ] && command -v "$gamemode_bin" >/dev/null 2>&1; then
    gm=$(timeout 1 "$gamemode_bin" -s 2>/dev/null)
    case "$gm" in
      *"is active"*) return 0 ;;
    esac
  fi
  # NVIDIA: solo si no hubo gpu_busy_percent legible y existe nvidia-smi.
  if command -v nvidia-smi >/dev/null 2>&1; then
    gpu=$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null | head -n 1 | tr -dc '0-9')
    is_int "$gpu" && [ "$gpu" -ge 80 ] && return 0
  fi
  return 1
}

main() {
  local host cores ram disk load display ac temp gaming eligible reason
  host=$(host_name)
  cores=$(core_count)
  ram=$(avail_ram_gb)
  disk=$(free_disk_gb)
  load=$(load_1m)
  display=false; has_display && display=true
  ac=false; on_ac && ac=true
  if temp=$(cpu_temp_c) && is_int "$temp"; then
    temp_arg=$temp
  else
    temp=json-null
    temp_arg=null
  fi
  gaming=false; gaming_active && gaming=true

  eligible=true
  reason=ok
  if [ "$gaming" = true ]; then
    eligible=false; reason=gaming
  elif awk -v v="$disk" 'BEGIN { exit !(v < 15) }'; then
    eligible=false; reason=low_disk
  elif awk -v v="$ram" 'BEGIN { exit !(v < 2) }'; then
    eligible=false; reason=low_ram
  elif [ "$temp" != json-null ] && [ "$temp" -ge 80 ]; then
    eligible=false; reason=hot
  fi

  jq -cn \
    --arg host "$host" \
    --argjson cores "$cores" \
    --argjson availRamGb "$ram" \
    --argjson freeDiskGb "$disk" \
    --argjson load1m "$load" \
    --argjson hasDisplay "$display" \
    --argjson onAc "$ac" \
    --argjson cpuTempC "$temp_arg" \
    --argjson gaming "$gaming" \
    --argjson eligibleForBuild "$eligible" \
    --arg reason "$reason" \
    '{host:$host,online:true,cores:$cores,availRamGb:$availRamGb,freeDiskGb:$freeDiskGb,load1m:$load1m,hasDisplay:$hasDisplay,onAc:$onAc,cpuTempC:$cpuTempC,gaming:$gaming,eligibleForBuild:$eligibleForBuild,reason:$reason}'
}

main
