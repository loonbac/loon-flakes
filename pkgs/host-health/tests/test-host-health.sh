#!/usr/bin/env bash
# Tests deterministas de host-health contra /proc y /sys falsos.
# Uso: test-host-health.sh <binario host-health>
set -euo pipefail

bin="$1"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FALLO: $*" >&2; exit 1; }

make_fake() { # <dir> <ac_online|-1 sin mains> <mem_kb> <temp_milli|-1>
  local dir=$1 ac=$2 memkb=$3 temp=$4 i
  mkdir -p "$dir/proc/sys/kernel" "$dir/sys/class/power_supply" "$dir/runtime" "$dir/x11"
  printf 'fakehost\n' > "$dir/proc/sys/kernel/hostname"
  printf '0.42 0.10 0.05 1/100 1234\n' > "$dir/proc/loadavg"
  printf 'MemTotal:        16384000 kB\nMemAvailable:    %s kB\n' "$memkb" > "$dir/proc/meminfo"
  : > "$dir/proc/cpuinfo"
  for i in 0 1 2 3 4 5 6 7; do printf 'processor\t: %s\n' "$i" >> "$dir/proc/cpuinfo"; done
  mkdir -p "$dir/proc/111" "$dir/proc/222"
  printf 'bash\n' > "$dir/proc/111/comm"
  printf 'sshd\n' > "$dir/proc/222/comm"
  if [ "$ac" != -1 ]; then
    mkdir -p "$dir/sys/class/power_supply/AC"
    printf 'Mains\n' > "$dir/sys/class/power_supply/AC/type"
    printf '%s\n' "$ac" > "$dir/sys/class/power_supply/AC/online"
  fi
  if [ "$temp" != -1 ]; then
    mkdir -p "$dir/sys/class/hwmon/hwmon5"
    printf 'coretemp\n' > "$dir/sys/class/hwmon/hwmon5/name"
    printf 'Package id 0\n' > "$dir/sys/class/hwmon/hwmon5/temp1_label"
    printf '%s\n' "$temp" > "$dir/sys/class/hwmon/hwmon5/temp1"
  fi
}
run_health() { # <dir> [freeDiskGb]
  local dir=$1 disk=${2:-100}
  HOST_HEALTH_PROC_ROOT="$dir/proc" \
  HOST_HEALTH_SYSFS_ROOT="$dir/sys" \
  HOST_HEALTH_RUNTIME_DIR="$dir/runtime" \
  HOST_HEALTH_X11_DIR="$dir/x11" \
  HOST_HEALTH_DISK_PATH="$dir" \
  HOST_HEALTH_FREE_DISK_GB="$disk" \
  HOST_HEALTH_GAMEMODE_BIN="$dir/bin/gamemoded" \
    "$bin"
}
field() { # <json> <jq expr>
  printf '%s' "$1" | jq -r "$2"
}

# Caso base AC: elegible, valores exactos del fake.
d="$tmp/base"; make_fake "$d" 1 8388608 55000
out=$(run_health "$d")
printf '%s' "$out" | jq -e . >/dev/null || fail "salida no es JSON válido: $out"
check() { [ "$1" = "$2" ] || fail "$3: esperado [$1] obtenido [$2] (json: $out)"; }
check fakehost "$(field "$out" .host)" host
check true "$(field "$out" .online)" online
check 8 "$(field "$out" .cores)" cores
check 8 "$(field "$out" .availRamGb)" availRamGb
check 100 "$(field "$out" .freeDiskGb)" freeDiskGb
check 0.42 "$(field "$out" .load1m)" load1m
check false "$(field "$out" .hasDisplay)" hasDisplay sin sockets
check true "$(field "$out" .onAc)" onAc enchufado
check 55 "$(field "$out" .cpuTempC)" cpuTempC coretemp
check false "$(field "$out" .gaming)" gaming en reposo
check true "$(field "$out" .eligibleForBuild)" eligible en reposo
check ok "$(field "$out" .reason)" reason ok

# Batería: onAc false pero sigue elegible (no bloquea por salir de AC).
d="$tmp/bat"; make_fake "$d" 0 8388608 55000
out=$(run_health "$d")
check false "$(field "$out" .onAc)" onAc en bateria
check true "$(field "$out" .eligibleForBuild)" elegible en bateria

# Sin fuente Mains (escritorio): onAc true por defecto.
d="$tmp/desk"; make_fake "$d" -1 8388608 -1
out=$(run_health "$d")
check true "$(field "$out" .onAc)" onAc sin mains
check null "$(field "$out" .cpuTempC)" cpuTempC null sin sensor

# Gaming por proceso.
d="$tmp/game"; make_fake "$d" 1 8388608 55000
printf 'gamescope\n' > "$d/proc/222/comm"
out=$(run_health "$d")
check true "$(field "$out" .gaming)" gaming por gamescope
check false "$(field "$out" .eligibleForBuild)" no elegible gaming
check gaming "$(field "$out" .reason)" reason gaming

# GPU ocupada sostenida sin procesos de juego: NO es gaming (el escritorio
# de nixos-pc marca 36-40% en idle; un juego real satura la GPU).
d="$tmp/gpu"; make_fake "$d" 1 8388608 55000
mkdir -p "$d/sys/class/drm/card0/device"
printf '72\n' > "$d/sys/class/drm/card0/device/gpu_busy_percent"
out=$(run_health "$d")
check false "$(field "$out" .gaming)" gpu 72% sin juego no es gaming
check true "$(field "$out" .eligibleForBuild)" elegible con gpu 72% sin juego

# GPU saturada (>=80%) sí cuenta aunque no matchee ningún proceso.
d="$tmp/gpu80"; make_fake "$d" 1 8388608 55000
mkdir -p "$d/sys/class/drm/card0/device"
printf '85\n' > "$d/sys/class/drm/card0/device/gpu_busy_percent"
out=$(run_health "$d")
check true "$(field "$out" .gaming)" gaming por gpu_busy_percent saturada
check gaming "$(field "$out" .reason)" reason gaming por GPU

# low_disk tiene prioridad sobre low_ram.
d="$tmp/disk"; make_fake "$d" 1 1048576 55000
out=$(run_health "$d" 10)
check false "$(field "$out" .eligibleForBuild)" no elegible low_disk
check low_disk "$(field "$out" .reason)" reason low_disk

# low_ram.
d="$tmp/ram"; make_fake "$d" 1 1048576 55000
out=$(run_health "$d" 100)
check low_ram "$(field "$out" .reason)" reason low_ram

# Perfectamente en el límite: 2 GiB y 15 GB NO bloquean.
d="$tmp/limite"; make_fake "$d" 1 2097152 55000
out=$(run_health "$d" 15)
check true "$(field "$out" .eligibleForBuild)" elegible justo en los limites

# Hot: 85 °C bloquea.
d="$tmp/hot"; make_fake "$d" 1 8388608 85000
out=$(run_health "$d" 100)
check 85 "$(field "$out" .cpuTempC)" cpuTempC hot
check false "$(field "$out" .eligibleForBuild)" no elegible hot
check hot "$(field "$out" .reason)" reason hot

# Display por socket Wayland falso.
d="$tmp/disp"; make_fake "$d" 1 8388608 55000
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$d/runtime/wayland-1"
out=$(run_health "$d")
check true "$(field "$out" .hasDisplay)" hasDisplay con wayland-1

# GameMode: el demonio vivo pero inactivo NO es gaming (falso positivo real
# medido en nixos-pc); solo "gamemode is active" cuenta.
d="$tmp/gamemode-off"; make_fake "$d" 1 8388608 55000
mkdir -p "$d/bin"
printf 'gamemoded\n' > "$d/proc/222/comm"
{ printf '#!%s\n' "$BASH"; printf 'echo "gamemode is inactive"\n'; } > "$d/bin/gamemoded"
chmod +x "$d/bin/gamemoded"
out=$(run_health "$d")
check false "$(field "$out" .gaming)" gamemoded vivo pero inactive no es gaming
check true "$(field "$out" .eligibleForBuild)" elegible con gamemode inactive

# GameMode activo sí es gaming.
d="$tmp/gamemode-on"; make_fake "$d" 1 8388608 55000
mkdir -p "$d/bin"
printf 'gamemoded\n' > "$d/proc/222/comm"
{ printf '#!%s\n' "$BASH"; printf 'echo "gamemode is active"\n'; } > "$d/bin/gamemoded"
chmod +x "$d/bin/gamemoded"
out=$(run_health "$d")
check true "$(field "$out" .gaming)" gamemode is active es gaming
check gaming "$(field "$out" .reason)" reason gaming con gamemode activo

# Sin binario de gamemode disponible: no es gaming por sí solo.
d="$tmp/gamemode-absent"; make_fake "$d" 1 8388608 55000
printf 'gamemoded\n' > "$d/proc/222/comm"
out=$(run_health "$d")
check false "$(field "$out" .gaming)" comm gamemoded sin binario no es gaming

echo "ok: todas las pruebas de host-health"
