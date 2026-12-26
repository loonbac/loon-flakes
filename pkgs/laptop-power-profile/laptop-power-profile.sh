# Mitad de hardware del perfil automático del Dell Inspiron 15 3520.
# Este paquete solo se activa desde hosts/loon-laptop/power.nix.
# El modo explícito de Moonlight tiene prioridad sobre los eventos AC.
#
# Máquina de estados de CPU con estados explícitos battery | ac_balanced |
# compiling. `transition_state` es pura (recibe las entradas ya medidas y
# devuelve el siguiente estado) para poder probarla sin tocar hardware;
# el bucle `watch` solo mide entradas, lleva las rachas y aplica.
set +e

sysfs=${LAPTOP_POWER_SYSFS_ROOT:-/sys}
procfs=${LAPTOP_POWER_PROCFS_ROOT:-/proc}
moonlight_state=${LAPTOP_POWER_MOONLIGHT_STATE:-/run/moonlight-power/state.json}
state_dir=${LAPTOP_POWER_STATE_DIR:-/run/laptop-power-profile}

err() { echo "laptop-power-profile: $*" >&2; }
read_value() { cat "$1" 2>/dev/null; }
write_checked() {
  local path=$1 value=$2 actual
  printf '%s\n' "$value" > "$path" 2>/dev/null || { err "no se puede escribir $path"; return 1; }
  actual=$(read_value "$path") || return 1
  [ "$actual" = "$value" ] || { err "la verificación de lectura no coincide en $path"; return 1; }
}
write_optional() {
  local path=$1 value=$2
  [ -e "$path" ] || { err "control opcional no disponible: $path"; return 0; }
  write_checked "$path" "$value" || true
}
on_ac() {
  local supply type online
  for supply in "$sysfs"/class/power_supply/*; do
    [ -d "$supply" ] || continue
    type=$(read_value "$supply/type") || continue
    [ "$type" = Mains ] || continue
    online=$(read_value "$supply/online") || continue
    [ "$online" = 1 ] && return 0
  done
  return 1
}
moonlight_active() {
  [ -f "$moonlight_state" ] || return 1
  grep -Eq '"phase"[[:space:]]*:[[:space:]]*"(snapshot|active|restoring|degraded)"' "$moonlight_state"
}
apply_cpu() {
  local governor=$1 epp=$2 profile=$3 turbo=$4 failed=0 policy
  for policy in "$sysfs"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$policy" ] || continue
    grep -qw "$governor" "$policy/scaling_available_governors" 2>/dev/null || { err "gobernador $governor no disponible"; failed=1; continue; }
    grep -qw "$epp" "$policy/energy_performance_available_preferences" 2>/dev/null || { err "EPP $epp no disponible"; failed=1; continue; }
    write_checked "$policy/scaling_governor" "$governor" || failed=1
    write_checked "$policy/energy_performance_preference" "$epp" || failed=1
  done
  grep -qw "$profile" "$sysfs/firmware/acpi/platform_profile_choices" 2>/dev/null || { err "perfil de plataforma $profile no disponible"; failed=1; }
  [ "$failed" -ne 0 ] || write_checked "$sysfs/firmware/acpi/platform_profile" "$profile" || failed=1
  write_checked "$sysfs/devices/system/cpu/intel_pstate/no_turbo" "$turbo" || failed=1
  [ "$failed" -eq 0 ]
}
apply_wifi() {
  local setting=$1 runtime=$2 interface device
  command -v iw >/dev/null 2>&1 || return 0
  while IFS= read -r interface; do
    [ -n "$interface" ] || continue
    iw dev "$interface" link 2>/dev/null | grep -q '^Connected to ' || continue
    iw dev "$interface" set power_save "$setting" >/dev/null 2>&1 || err "no se puede establecer ahorro Wi-Fi $setting en $interface"
    device=$(readlink -f "$sysfs/class/net/$interface/device" 2>/dev/null)
    if [ -n "$device" ] && [ "$(read_value "$device/vendor")" = 0x10ec ] \
      && [ "$(read_value "$device/device")" = 0xc821 ]; then
      write_optional "$device/power/control" "$runtime"
    fi
  done < <(iw dev 2>/dev/null | awk '$1 == "Interface" { print $2 }')
}
apply_pci_runtime() {
  local bdf=$1 vendor=$2 device=$3 target=$4 path
  path="$sysfs/bus/pci/devices/$bdf"
  [ -d "$path" ] || { err "dispositivo PCI opcional ausente: $bdf"; return 0; }
  if [ "$(read_value "$path/vendor")" != "$vendor" ] || [ "$(read_value "$path/device")" != "$device" ]; then
    err "se rechaza runtime PM para un dispositivo inesperado en $bdf"
    return 0
  fi
  write_optional "$path/power/control" "$target"
}
apply_sata() {
  local profile=$1 runtime=$2 standby=$3 host model standby_state
  for host in "$sysfs"/class/scsi_host/host*; do
    [ -e "$host/link_power_management_policy" ] || continue
    write_optional "$host/link_power_management_policy" "$profile"
  done

  model=$(read_value "$sysfs/block/sda/device/model")
  case "$model" in
    TOSHIBA\ MQ01ABD0*)
      write_optional "$sysfs/block/sda/device/power/control" "$runtime"
      standby_state="$state_dir/hdd-standby"
      if [ "$(read_value "$standby_state")" != "$standby" ]; then
        if hdparm -S "$standby" /dev/sda >/dev/null 2>&1; then
          printf '%s\n' "$standby" > "$standby_state"
        else
          err "no se puede establecer el temporizador de reposo del HDD Toshiba"
        fi
      fi
      ;;
    *) err "no se encontró Toshiba MQ01ABD075 en /dev/sda; se omiten sus controles" ;;
  esac
}
bluetooth_connected() {
  local output
  output=$(bluetoothctl devices Connected 2>/dev/null) || return 2
  [ -n "$output" ]
}
apply_bluetooth() {
  local profile=$1 usb runtime
  if [ "$profile" = battery ]; then
    bluetooth_connected
    case $? in
      0) echo 'laptop-power-profile: Bluetooth permanece activo (hay un dispositivo conectado)' >&2 ;;
      1) rfkill block bluetooth >/dev/null 2>&1 || err "no se puede bloquear Bluetooth inactivo" ;;
      *) err "no se pueden consultar conexiones Bluetooth; se mantiene disponible" ;;
    esac
    runtime=auto
  else
    rfkill unblock bluetooth >/dev/null 2>&1 || err "no se puede desbloquear Bluetooth"
    bluetoothctl power on >/dev/null 2>&1 || true
    runtime=on
  fi

  for usb in "$sysfs"/bus/usb/devices/*; do
    [ "$(read_value "$usb/idVendor")" = 0bda ] || continue
    [ "$(read_value "$usb/idProduct")" = c829 ] || continue
    write_optional "$usb/power/control" "$runtime"
  done
}
apply_misc() {
  local nmi=$1 dirty=$2 audio=$3
  write_optional "$procfs/sys/kernel/nmi_watchdog" "$nmi"
  write_optional "$procfs/sys/vm/dirty_writeback_centisecs" "$dirty"
  write_optional "$sysfs/module/snd_hda_intel/parameters/power_save" "$audio"
}

# --- Máquina de estados de CPU -------------------------------------------
# Estados: battery | ac_balanced | compiling (sin estados implícitos).
# El estado vigente aplicado vive en $state_dir/state (state=, base=), así
# el oneshot por evento AC y el bucle watch comparten una sola verdad.

base_state() {
  if on_ac; then printf 'ac_balanced\n'; else printf 'battery\n'; fi
}
state_label() {
  case "$1" in
    battery) printf 'bateria-ahorro\n' ;;
    ac_balanced) printf 'ac-equilibrado\n' ;;
    compiling) printf 'compilando\n' ;;
    *) return 1 ;;
  esac
}
cpu_values_for_state() {
  # governor EPP platform_profile no_turbo, una sola línea por estado.
  case "$1" in
    battery) printf 'powersave power quiet 1\n' ;;
    ac_balanced) printf 'powersave balance_performance balanced 0\n' ;;
    compiling) printf 'performance performance performance 0\n' ;;
    *) return 1 ;;
  esac
}
transition_state() {
  # Pura: <current> <ac_online 0|1> <moonlight 0|1> <compiler 0|1>
  #       <compiler_streak_s> <idle_streak_s> <temp_c>
  # Sin I/O: las rachas y los sensores los mide el bucle watch.
  local current=$1 ac_online=$2 moonlight=$3 compiler=$4
  local compiler_streak=$5 idle_streak=$6 temp_c=$7 base
  if [ "$ac_online" = 1 ]; then base=ac_balanced; else base=battery; fi
  case "$current" in
    compiling)
      if [ "$moonlight" = 1 ] || [ "$temp_c" -ge 90 ] || [ "$idle_streak" -ge 15 ]; then
        printf '%s\n' "$base"
      else
        printf 'compiling\n'
      fi
      ;;
    battery|ac_balanced)
      if [ "$moonlight" != 1 ] && [ "$compiler" = 1 ] \
        && [ "$compiler_streak" -ge 5 ] && [ "$temp_c" -lt 90 ]; then
        printf 'compiling\n'
      else
        printf '%s\n' "$base"
      fi
      ;;
    *)
      printf '%s\n' "$base"
      ;;
  esac
}
compiler_running() {
  # Solo procesos compiladores reales por /proc/<pid>/comm (match exacto):
  # rust-analyzer y similares quedan fuera a propósito.
  local comm_file comm
  for comm_file in "$procfs"/[0-9]*/comm; do
    [ -f "$comm_file" ] || continue
    comm=$(read_value "$comm_file") || continue
    case "$comm" in
      rustc|cargo|cc1|cc1plus|clang|clang++|lld|mold|tsc|esbuild|vite|nix-build|Runner.Worker) return 0 ;;
    esac
  done
  return 1
}
milli_to_c() {
  case "$1" in
    ''|*[!0-9-]*) return 1 ;;
  esac
  printf '%s\n' $(( $1 / 1000 ))
}
hwmon_temp_by_label() {
  # $1 = nombre hwmon, $2 = etiqueta buscada. Imprime °C enteros.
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
read_cpu_temp_c() {
  # Dell Inspiron 15 3520: Package id 0 de coretemp es la referencia de
  # throttling. Respaldo: zona x86_pkg_temp y, por último, el sensor CPU
  # de dell_ddv. Sin sensor legible se devuelve 999 (fail-safe: la máquina
  # de estados nunca entra ni permanece en compiling sin medida térmica).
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
  printf '999\n'
}
write_state_file() {
  local tmp="$state_dir/state.tmp.$$"
  printf 'state=%s\nbase=%s\n' "$1" "$2" > "$tmp" 2>/dev/null || return 1
  mv -f "$tmp" "$state_dir/state"
}
read_state_value() {
  [ -f "$state_dir/state" ] || return 1
  awk -F= -v key="$1" '$1 == key { print $2; exit }' "$state_dir/state"
}
apply_hardware() {
  # Ajustes no-CPU según la fuente (base), iguales en compilación: solo
  # cambia la CPU al pasar a compiling, el resto sigue a AC/batería.
  if [ "$1" = battery ]; then
    apply_wifi on auto
    apply_pci_runtime 0000:00:17.0 0x8086 0x51d3 auto
    # APST sigue gestionado por el kernel; solo se permite runtime PM PCI.
    apply_pci_runtime 0000:01:00.0 0x1e0f 0x001b auto
    # Por debajo de 241 cada unidad equivale a 5 segundos: 180 son 15 minutos,
    # un valor conservador para evitar ciclos repetidos del HDD Toshiba.
    apply_sata med_power_with_dipm auto 180
    apply_bluetooth battery
    apply_misc 0 1500 1
  else
    apply_wifi off on
    apply_pci_runtime 0000:00:17.0 0x8086 0x51d3 on
    apply_pci_runtime 0000:01:00.0 0x1e0f 0x001b on
    apply_sata max_performance on 0
    apply_bluetooth ac
    apply_misc 1 500 0
  fi
}
apply_effective() {
  local state=$1 base governor epp profile turbo values
  mkdir -p "$state_dir"
  base=$(base_state)
  values=$(cpu_values_for_state "$state") || { err "estado desconocido: $state"; return 1; }
  # shellcheck disable=SC2086 # la tupla fija se parte en sus 4 campos
  set -- $values
  governor=$1; epp=$2; profile=$3; turbo=$4
  apply_cpu "$governor" "$epp" "$profile" "$turbo" || err "falló al menos un control de CPU en $state"
  apply_hardware "$base"
  write_state_file "$state" "$base"
  state_label "$state"
}
apply_profile() {
  mkdir -p "$state_dir"
  if moonlight_active; then
    echo 'moonlight-prioritario'
    return 0
  fi
  apply_effective "$(base_state)"
}
status() {
  local state
  state=$(read_state_value state 2>/dev/null)
  case "$state" in
    battery|ac_balanced|compiling) state_label "$state"; return 0 ;;
  esac
  state_label "$(base_state)"
}
watch_loop() {
  # Bucle liviano (systemd, ~3 s): mide entradas reales del kernel, lleva
  # las rachas de compilador/ociosidad y aplica solo cuando la máquina de
  # estados cambia de estado o cambia la base AC/batería. Nunca aplica
  # mientras Moonlight está activo (Moonlight es dueño del hardware).
  local now ac_online moonlight compiler compiler_streak idle_streak temp
  local current next base applied_base prev_compiler=0 compiler_since idle_since
  mkdir -p "$state_dir"
  now=$(date +%s)
  compiler_since=$now
  idle_since=$now
  while :; do
    now=$(date +%s)
    if on_ac; then ac_online=1; base=ac_balanced; else ac_online=0; base=battery; fi
    moonlight=0
    moonlight_active && moonlight=1
    compiler=0
    compiler_running && compiler=1
    if [ "$compiler" = 1 ]; then
      [ "$prev_compiler" = 0 ] && compiler_since=$now
      idle_since=$now
    else
      [ "$prev_compiler" = 1 ] && idle_since=$now
    fi
    compiler_streak=0
    [ "$compiler" = 1 ] && compiler_streak=$((now - compiler_since))
    idle_streak=0
    [ "$compiler" = 0 ] && idle_streak=$((now - idle_since))
    temp=$(read_cpu_temp_c)
    current=$(read_state_value state 2>/dev/null)
    case "$current" in
      battery|ac_balanced|compiling) ;;
      *) current=$base ;;
    esac
    applied_base=$(read_state_value base 2>/dev/null)
    next=$(transition_state "$current" "$ac_online" "$moonlight" "$compiler" \
      "$compiler_streak" "$idle_streak" "$temp")
    if [ "$moonlight" = 1 ]; then
      # La racha de compilación no se acumula bajo Moonlight.
      compiler_since=$now
      idle_since=$now
    elif [ "$next" != "$current" ] || [ "$base" != "$applied_base" ]; then
      apply_effective "$next" >/dev/null
      if [ "$base" != "$applied_base" ] && [ -n "${LAPTOP_POWER_SESSION_TRIGGER:-}" ] \
        && [ -x "$LAPTOP_POWER_SESSION_TRIGGER" ]; then
        "$LAPTOP_POWER_SESSION_TRIGGER" || true
      fi
    fi
    prev_compiler=$compiler
    sleep 3
  done
}

case "${1:-apply}" in
  apply) apply_profile ;;
  watch) watch_loop ;;
  status) status ;;
  transition) transition_state "${2:-battery}" "${3:-0}" "${4:-0}" "${5:-0}" "${6:-0}" "${7:-0}" "${8:-999}" ;;
  compiler-running) if compiler_running; then echo si; else echo no; fi ;;
  cpu-temp) read_cpu_temp_c ;;
  *) echo 'uso: laptop-power-profile {apply|watch|status|transition|compiler-running|cpu-temp}' >&2; exit 2 ;;
esac
