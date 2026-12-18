#!/usr/bin/env bash
# Prueba funcional de helium-pwa-exec-fix contra un directorio temporal.
# Uso: test.sh /ruta/al/bin/helium-pwa-exec-fix
set -u

BIN="$1"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fallos=0

export XDG_DATA_HOME="$WORK/xdg"
mkdir -p "$XDG_DATA_HOME/applications"

check() {
  if [ "$2" = "$3" ]; then
    echo "ok: $1"
  else
    echo "FALLO: $1 (esperado=$3 obtenido=$2)"
    fallos=$((fallos + 1))
  fi
}

# PWA de Helium con ruta de store (principal + acción): debe reescribirse.
cat > "$XDG_DATA_HOME/applications/chrome-abc123-Default.desktop" <<'EOF'
[Desktop Entry]
Name=X
Exec=/nix/store/deadhash-helium-0.19.2.1/opt/helium/helium --profile-directory=Default --app-id=abc123
[Desktop Action A]
Exec=/nix/store/deadhash-helium-0.19.2.1/opt/helium/helium --profile-directory=Default --app-id=abc123 --app-launch-url=https://example.com/
EOF

# PWA de Chromium (no Helium): no debe tocarse.
cat > "$XDG_DATA_HOME/applications/chrome-xyz789-Default.desktop" <<'EOF'
[Desktop Entry]
Name=Otra
Exec=/nix/store/somehash-chromium-1.0/opt/chromium/chromium --profile-directory=Default --app-id=xyz789
EOF
suma_chromium_antes="$(sha256sum "$XDG_DATA_HOME/applications/chrome-xyz789-Default.desktop" | cut -d' ' -f1)"

"$BIN"

check "Exec principal reescrito" \
  "$(grep -c '^Exec=/run/current-system/sw/bin/helium ' "$XDG_DATA_HOME/applications/chrome-abc123-Default.desktop")" "2"
check "PWA de Chromium intacta" \
  "$(sha256sum "$XDG_DATA_HOME/applications/chrome-xyz789-Default.desktop" | cut -d' ' -f1)" "$suma_chromium_antes"

# Segunda pasada: idempotente (mismo contenido, sin reescribir).
suma_tras_primera="$(sha256sum "$XDG_DATA_HOME/applications/chrome-abc123-Default.desktop" | cut -d' ' -f1)"
"$BIN"
check "segunda pasada idempotente" \
  "$(sha256sum "$XDG_DATA_HOME/applications/chrome-abc123-Default.desktop" | cut -d' ' -f1)" "$suma_tras_primera"

if [ "$fallos" -ne 0 ]; then
  echo "FALLARON $fallos comprobaciones"
  exit 1
fi
echo "test PASS"
