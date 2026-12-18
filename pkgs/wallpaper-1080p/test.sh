#!/usr/bin/env bash
# Prueba funcional de wallpaper-1080p contra un directorio temporal.
# Uso: test.sh /ruta/al/bin/wallpaper-1080p
set -u

BIN="$1"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fallos=0

alto() {
  ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$1"
}

check() {
  if [ "$2" = "$3" ]; then
    echo "ok: $1"
  else
    echo "FALLO: $1 (esperado=$3 obtenido=$2)"
    fallos=$((fallos + 1))
  fi
}

# grande.mp4: 2560x1440 ya asentado -> debe convertirse a 1080 de alto.
ffmpeg -v error -y -f lavfi -i testsrc2=size=2560x1440:rate=30:duration=2 \
  -c:v libx264 -preset ultrafast -pix_fmt yuv420p "$WORK/grande.mp4"
touch -d '1 min ago' "$WORK/grande.mp4"

# chico.mp4: 1280x720 -> no debe tocarse (checksum idéntico).
ffmpeg -v error -y -f lavfi -i testsrc2=size=1280x720:rate=30:duration=2 \
  -c:v libx264 -preset ultrafast -pix_fmt yuv420p "$WORK/chico.mp4"
touch -d '1 min ago' "$WORK/chico.mp4"
suma_chico="$(sha256sum "$WORK/chico.mp4" | cut -d' ' -f1)"

# fresco.mp4: 2560x1440 recién creado -> todavía copiándose, se salta.
ffmpeg -v error -y -f lavfi -i testsrc2=size=2560x1440:rate=30:duration=2 \
  -c:v libx264 -preset ultrafast -pix_fmt yuv420p "$WORK/fresco.mp4"

"$BIN" "$WORK"

check "grande.mp4 baja a 1080" "$(alto "$WORK/grande.mp4")" "1080"
check "chico.mp4 intacto" "$(sha256sum "$WORK/chico.mp4" | cut -d' ' -f1)" "$suma_chico"
check "fresco.mp4 (recién creado) se salta" "$(alto "$WORK/fresco.mp4")" "1440"
check "sin temporales sobrevivientes" \
  "$(find "$WORK" -name '*.1080p-tmp.*' | wc -l)" "0"

# Al asentarse, fresco.mp4 también se convierte en la pasada siguiente.
touch -d '1 min ago' "$WORK/fresco.mp4"
"$BIN" "$WORK"
check "fresco.mp4 asentado baja a 1080" "$(alto "$WORK/fresco.mp4")" "1080"

if [ "$fallos" -eq 0 ]; then
  echo "PASS: wallpaper-1080p"
  exit 0
fi
echo "FAIL: wallpaper-1080p ($fallos casos)"
exit 1
