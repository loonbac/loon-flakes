# Límite declarativo de carga de la batería Dell BAT0 al arrancar.
# Solo actúa si BAT0 expone los umbrales; sin BAT0 sale 0 sin tocar nada.
# Este paquete solo se activa desde hosts/loon-laptop/power.nix.
set +e

root=${LAPTOP_BATTERY_SYSFS_ROOT:-/sys}
bat="$root/class/power_supply/BAT0"
start_threshold=65
end_threshold=80

err() { echo "laptop-battery-charge-limit: $*" >&2; }
read_value() { cat "$1" 2>/dev/null; }
write_checked() {
  local path=$1 value=$2 actual
  printf '%s\n' "$value" > "$path" 2>/dev/null || { err "no se puede escribir $path"; return 1; }
  actual=$(read_value "$path") || return 1
  [ "$actual" = "$value" ] || { err "la verificación de lectura no coincide en $path"; return 1; }
}
write_charge_type() {
  # charge_types se lee como lista ("Trickle Fast [Standard] ..."); al
  # escribir un tipo, la lectura devuelve la lista con [tipo] seleccionado.
  local path="$bat/charge_types" wanted=$1 actual
  [ -e "$path" ] || return 0
  printf '%s\n' "$wanted" > "$path" 2>/dev/null || { err "no se puede escribir $path"; return 1; }
  actual=$(read_value "$path") || return 1
  case "$actual" in
    "$wanted"|*"[$wanted]"*) return 0 ;;
    *) err "charge_types no quedó en $wanted: $actual"; return 1 ;;
  esac
}

[ -d "$bat" ] || { echo 'laptop-battery-charge-limit: sin BAT0, nada que hacer'; exit 0; }
if [ ! -e "$bat/charge_control_start_threshold" ] && [ ! -e "$bat/charge_control_end_threshold" ]; then
  echo 'laptop-battery-charge-limit: BAT0 sin umbrales configurables, nada que hacer'
  exit 0
fi

# Orden seguro para el EC de Dell: primero Custom, después ensanchar el
# tope a 100 para que ningún estado intermedio tenga start > end (el EC
# rechaza combinaciones inválidas con EINVAL), fijar el inicio en 65 y
# cerrar con el tope en 80.
failed=0
write_charge_type Custom || failed=1
if [ -e "$bat/charge_control_end_threshold" ]; then
  write_checked "$bat/charge_control_end_threshold" 100 || true
fi
if [ -e "$bat/charge_control_start_threshold" ]; then
  write_checked "$bat/charge_control_start_threshold" "$start_threshold" || failed=1
fi
if [ -e "$bat/charge_control_end_threshold" ]; then
  write_checked "$bat/charge_control_end_threshold" "$end_threshold" || failed=1
fi

if [ "$failed" -ne 0 ]; then
  err "no se pudo fijar el límite de carga ${start_threshold}/${end_threshold}"
  exit 1
fi
echo "laptop-battery-charge-limit: BAT0 en Custom ${start_threshold}/${end_threshold}"
