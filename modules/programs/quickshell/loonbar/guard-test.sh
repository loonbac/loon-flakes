#!/usr/bin/env bash
# Prueba el guardian: una sola barra por sesion, y el reload no se bloquea a si mismo.
set -euo pipefail

guard="$(cd "$(dirname "$0")" && pwd)/guard.sh"
work="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$work"' EXIT
export XDG_RUNTIME_DIR="$work/run"
mkdir -p "$XDG_RUNTIME_DIR"

# Impostor de `qs`: si el nombre accesible en /proc es `quickshell`, se comporta
# como el proceso real. Ejecuta el guardian dos veces seguidas (arranque y
# reload) y anota los codigos; despues se queda vivo.
printf '#!%s\n' "$(command -v bash)" > "$work/quickshell"
cat >> "$work/quickshell" <<'EOF'
sh "$1"; uno=$?
sh "$1"; dos=$?
printf 'uno=%s dos=%s\n' "$uno" "$dos" > "$2"
sleep 60
EOF
chmod +x "$work/quickshell"

impostor() {
  rm -f "$1"
  "$work/quickshell" "$guard" "$1" &
  for _ in $(seq 60); do [ -s "$1" ] && return 0; sleep 0.1; done
  echo "FALLO: el impostor no respondio"; exit 1
}

# 1 y 2. Sin cerrojo: arranca, y el reload del mismo proceso no se bloquea.
impostor "$work/a"
[ "$(cat "$work/a")" = "uno=0 dos=0" ] || { echo "FALLO: $(cat "$work/a")"; exit 1; }

# 3. Con la primera viva, una segunda sale con 3 (su shell se cerrara).
impostor "$work/b"
[ "$(cat "$work/b")" = "uno=3 dos=3" ] || { echo "FALLO segunda: $(cat "$work/b")"; exit 1; }

# 4. Cerrojo viejo de un proceso muerto: no bloquea.
printf '%s\n' 999999 > "$XDG_RUNTIME_DIR/loonbar.lock"
impostor "$work/c"
[ "$(cat "$work/c")" = "uno=0 dos=0" ] || { echo "FALLO cerrojo viejo: $(cat "$work/c")"; exit 1; }

# 5. Cerrojo de un proceso vivo que no es quickshell: tampoco bloquea.
sleep 60 &
ajeno=$!
printf '%s\n' "$ajeno" > "$XDG_RUNTIME_DIR/loonbar.lock"
impostor "$work/d"
[ "$(cat "$work/d")" = "uno=0 dos=0" ] || { echo "FALLO ajeno: $(cat "$work/d")"; exit 1; }
kill "$ajeno" 2>/dev/null || true

echo "ok"
