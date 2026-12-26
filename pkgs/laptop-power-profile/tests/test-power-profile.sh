#!/usr/bin/env bash
# Pruebas deterministas de la máquina de estados de CPU de laptop-power-profile
# contra sysfs/procfs falsos (sin root ni hardware). Uso:
#   test-power-profile.sh <binario laptop-power-profile> [binario laptop-battery-charge-limit]
set -euo pipefail

root_bin="$1"
battery_bin="${2:-}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FALLO: $*" >&2; exit 1; }
check_eq() { # <esperado> <actual> <descripcion>
  [ "$1" = "$2" ] || fail "$3: esperado [$1], obtenido [$2]"
}

# --- 1) Transiciones puras: una aserción por transición -------------------
# transition <current> <ac> <moonlight> <compiler> <streak_comp> <streak_idle> <temp>
t() {
  local expected=$1 desc=$2
  shift 2
  local got
  got=$("$root_bin" transition "$@")
  check_eq "$expected" "$got" "transicion $desc"
}
t battery       "base bateria en reposo"            battery 0 0 0 0 999 40
t ac_balanced   "base AC en reposo"                 ac_balanced 1 0 0 0 999 40
t ac_balanced   "base sigue a AC al enchufar"       battery 1 0 0 0 999 40
t battery       "base sigue a bateria al desenchufar" ac_balanced 0 0 0 0 999 40
t ac_balanced   "rafaga corta AC (<5s) no dispara"  ac_balanced 1 0 1 4 0 60
t battery       "rafaga corta bateria (<5s) no dispara" battery 0 0 1 4 0 60
t compiling     "compilar >=5s en AC"               ac_balanced 1 0 1 5 0 60
t compiling     "compilar >=5s en bateria"          battery 0 0 1 5 0 60
t compiling     "compilar sigue con idle <15s"      compiling 1 0 0 0 14 60
t ac_balanced   "cooldown >=15s vuelve a AC"        compiling 1 0 0 0 15 60
t battery       "cooldown >=15s vuelve a bateria"   compiling 0 0 0 0 15 60
t ac_balanced   "techo termico 90C baja ya"         compiling 1 0 1 99 0 90
t battery       "techo termico 91C en bateria baja ya" compiling 0 0 1 99 0 91
t ac_balanced   "Moonlight activo sale de compiling" compiling 1 1 1 99 0 60
t ac_balanced   "Moonlight impide entrar (AC)"      ac_balanced 1 1 1 99 0 60
t battery       "Moonlight impide entrar (bateria)" battery 0 1 1 99 0 60
t ac_balanced   "90C exactos bloquean la entrada"   ac_balanced 1 0 1 99 0 90
t compiling     "89C permite entrar"                battery 0 0 1 5 0 89
t compiling     "89C y compilando se mantiene"      compiling 0 0 1 99 0 89
t ac_balanced   "sensor desconocido (999) no entra" ac_balanced 1 0 1 99 0 999
t battery       "estado corrupto cae a la base"     corrupto 0 0 0 0 0 40

echo "ok: transiciones puras"

# --- Construcción de sysfs/procfs falsos -----------------------------------
make_fake() { # <dir> <ac_online>
  local dir=$1 ac=$2
  mkdir -p "$dir/sys/devices/system/cpu/cpufreq/policy0" \
    "$dir/sys/devices/system/cpu/intel_pstate" \
    "$dir/sys/firmware/acpi" \
    "$dir/sys/class/power_supply/AC" \
    "$dir/sys/class/hwmon/hwmon5" \
    "$dir/proc/sys/kernel" "$dir/proc/sys/vm" "$dir/state"
  printf 'performance powersave\n' > "$dir/sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors"
  printf 'default performance balance_performance balance_power power\n' > "$dir/sys/devices/system/cpu/cpufreq/policy0/energy_performance_available_preferences"
  printf 'performance\n' > "$dir/sys/devices/system/cpu/cpufreq/policy0/scaling_governor"
  printf 'performance\n' > "$dir/sys/devices/system/cpu/cpufreq/policy0/energy_performance_preference"
  printf 'cool quiet balanced performance\n' > "$dir/sys/firmware/acpi/platform_profile_choices"
  printf 'performance\n' > "$dir/sys/firmware/acpi/platform_profile"
  printf '0\n' > "$dir/sys/devices/system/cpu/intel_pstate/no_turbo"
  printf 'Mains\n' > "$dir/sys/class/power_supply/AC/type"
  printf '%s\n' "$ac" > "$dir/sys/class/power_supply/AC/online"
  printf 'coretemp\n' > "$dir/sys/class/hwmon/hwmon5/name"
  printf 'Package id 0\n' > "$dir/sys/class/hwmon/hwmon5/temp1_label"
  printf '59000\n' > "$dir/sys/class/hwmon/hwmon5/temp1"
  printf '1\n' > "$dir/proc/sys/kernel/nmi_watchdog"
  printf '500\n' > "$dir/proc/sys/vm/dirty_writeback_centisecs"
}
run_root() { # <dir> -- resto de args para el binario
  local dir=$1
  shift
  LAPTOP_POWER_SYSFS_ROOT="$dir/sys" \
  LAPTOP_POWER_PROCFS_ROOT="$dir/proc" \
  LAPTOP_POWER_MOONLIGHT_STATE="$dir/sin-moonlight.json" \
  LAPTOP_POWER_STATE_DIR="$dir/state" \
    "$root_bin" "$@"
}
cpu_values() { # <dir> -> "governor|epp|platform|no_turbo"
  local dir=$1
  printf '%s|%s|%s|%s' \
    "$(cat "$dir/sys/devices/system/cpu/cpufreq/policy0/scaling_governor")" \
    "$(cat "$dir/sys/devices/system/cpu/cpufreq/policy0/energy_performance_preference")" \
    "$(cat "$dir/sys/firmware/acpi/platform_profile")" \
    "$(cat "$dir/sys/devices/system/cpu/intel_pstate/no_turbo")"
}

# --- 2) Aplicación por estado base contra sysfs falso ----------------------
ac_dir="$tmp/ac"; make_fake "$ac_dir" 1
out=$(run_root "$ac_dir" apply)
check_eq "ac-equilibrado" "$out" "salida apply en AC"
check_eq "powersave|balance_performance|balanced|0" "$(cpu_values "$ac_dir")" "valores CPU en AC"
check_eq "ac_balanced" "$(awk -F= '$1=="state"{print $2}' "$ac_dir/state/state")" "estado persistido en AC"
check_eq "ac-equilibrado" "$(run_root "$ac_dir" status)" "status tras apply en AC"

bat_dir="$tmp/bat"; make_fake "$bat_dir" 0
out=$(run_root "$bat_dir" apply)
check_eq "bateria-ahorro" "$out" "salida apply en bateria"
check_eq "powersave|power|quiet|1" "$(cpu_values "$bat_dir")" "valores CPU en bateria"
check_eq "battery" "$(awk -F= '$1=="state"{print $2}' "$bat_dir/state/state")" "estado persistido en bateria"

echo "ok: aplicacion de perfiles base"

# --- 3) Detección de compilador en /proc falso -----------------------------
proc_dir="$tmp/proc"
mkdir -p "$proc_dir/111" "$proc_dir/222"
printf 'rust-analyzer\n' > "$proc_dir/111/comm"
printf 'bash\n' > "$proc_dir/222/comm"
check_eq no "$(LAPTOP_POWER_PROCFS_ROOT="$proc_dir" "$root_bin" compiler-running)" "rust-analyzer no cuenta como compilacion"
printf 'cc1plus\n' > "$proc_dir/222/comm"
check_eq si "$(LAPTOP_POWER_PROCFS_ROOT="$proc_dir" "$root_bin" compiler-running)" "cc1plus cuenta como compilacion"
printf 'bash\n' > "$proc_dir/222/comm"
printf 'cargo\n' > "$proc_dir/222/comm"
check_eq si "$(LAPTOP_POWER_PROCFS_ROOT="$proc_dir" "$root_bin" compiler-running)" "cargo cuenta como compilacion"

echo "ok: deteccion de compilador"

# --- 4) Sensor térmico: coretemp, respaldo por zona, fail-safe -------------
check_eq 59 "$(run_root "$ac_dir" cpu-temp)" "coretemp Package id 0"
rm -rf "$ac_dir/sys/class/hwmon/hwmon5"
mkdir -p "$ac_dir/sys/class/thermal/thermal_zone1"
printf 'x86_pkg_temp\n' > "$ac_dir/sys/class/thermal/thermal_zone1/type"
printf '61000\n' > "$ac_dir/sys/class/thermal/thermal_zone1/temp"
check_eq 61 "$(run_root "$ac_dir" cpu-temp)" "respaldo x86_pkg_temp"
rm -rf "$ac_dir/sys/class/thermal"
check_eq 999 "$(run_root "$ac_dir" cpu-temp)" "sin sensor legible es fail-safe"

echo "ok: sensor termico"

# --- 5) Moonlight prioritario: apply no toca la CPU ------------------------
moon_dir="$tmp/moon"; make_fake "$moon_dir" 1
printf '{"phase":"active"}\n' > "$moon_dir/moonlight.json"
out=$(LAPTOP_POWER_SYSFS_ROOT="$moon_dir/sys" LAPTOP_POWER_PROCFS_ROOT="$moon_dir/proc" \
  LAPTOP_POWER_MOONLIGHT_STATE="$moon_dir/moonlight.json" \
  LAPTOP_POWER_STATE_DIR="$moon_dir/state" "$root_bin" apply)
check_eq "moonlight-prioritario" "$out" "apply con Moonlight activo"
check_eq "performance|performance|performance|0" "$(cpu_values "$moon_dir")" "apply con Moonlight no toca la CPU"

echo "ok: prioridad de Moonlight"

# --- 6) Límite de batería (si se pasa el binario) ---------------------------
if [ -n "$battery_bin" ]; then
  bat0_dir="$tmp/bat0"
  mkdir -p "$bat0_dir/sys/class/power_supply/BAT0"
  printf '50\n' > "$bat0_dir/sys/class/power_supply/BAT0/charge_control_start_threshold"
  printf '90\n' > "$bat0_dir/sys/class/power_supply/BAT0/charge_control_end_threshold"
  printf 'Trickle Fast Standard Adaptive Custom\n' > "$bat0_dir/sys/class/power_supply/BAT0/charge_types"
  out=$(LAPTOP_BATTERY_SYSFS_ROOT="$bat0_dir/sys" "$battery_bin")
  # El fake es un archivo plano: la escritura deja "Custom" exacto. El
  # kernel real devuelve la lista con [Custom]; el script acepta ambas.
  case "$(cat "$bat0_dir/sys/class/power_supply/BAT0/charge_types")" in
    Custom|"Trickle Fast Standard Adaptive [Custom]") ;;
    *) fail "charge_types pasa a Custom" ;;
  esac
  check_eq 65 "$(cat "$bat0_dir/sys/class/power_supply/BAT0/charge_control_start_threshold")" "start_threshold 65"
  check_eq 80 "$(cat "$bat0_dir/sys/class/power_supply/BAT0/charge_control_end_threshold")" "end_threshold 80"

  sin_bat="$tmp/sin-bat0"
  mkdir -p "$sin_bat/sys/class/power_supply"
  LAPTOP_BATTERY_SYSFS_ROOT="$sin_bat/sys" "$battery_bin" >/dev/null \
    || fail "sin BAT0 debe salir 0 sin tocar nada"
  [ ! -e "$sin_bat/sys/class/power_supply/BAT0" ] || fail "sin BAT0 no debe crear nada"

  echo "ok: limite de bateria"
fi

echo "ok: todas las pruebas de laptop-power-profile"
