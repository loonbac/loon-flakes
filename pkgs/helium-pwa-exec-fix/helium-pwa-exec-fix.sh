#!/usr/bin/env bash
# Reescribe los Exec de las PWA de Helium que apuntan al store a la ruta
# estable del wrapper del sistema. Ver default.nix para el porqué.
set -euo pipefail

apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
stable_helium="/run/current-system/sw/bin/helium"

[ -d "$apps_dir" ] || exit 0

for f in "$apps_dir"/chrome-*-Default.desktop; do
  [ -e "$f" ] || continue
  grep -qE '^Exec=/nix/store/[^ ]*/opt/helium/helium( |$)' "$f" || continue
  tmp="$(mktemp)"
  sed -E 's|^Exec=/nix/store/[^ ]*/opt/helium/helium|Exec='"$stable_helium"'|g' \
    "$f" > "$tmp"
  # cat > conserva inode, dueño y permisos del archivo original.
  cat "$tmp" > "$f"
  rm -f "$tmp"
done
