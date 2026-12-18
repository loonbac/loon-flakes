#!/usr/bin/env bash
# Baja a 1080p los videos nuevos de la carpeta de wallpapers, en el lugar
# y con el mismo nombre. Ver el comentario de default.nix para el criterio.
set -u

dir="${1:-$HOME/Videos/Wallpapers}"
[ -d "$dir" ] || exit 0

# Una sola pasada a la vez: la unidad path y la inicial no deben
# codificar el mismo archivo en paralelo.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/wallpaper-1080p.lock"
flock -n 9 || exit 0

tope_alto=1080
tope_ancho=1920

for f in "$dir"/*.mp4 "$dir"/*.mov "$dir"/*.m4v "$dir"/*.mkv "$dir"/*.webm; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in
    .* | *.1080p-tmp.*) continue ;;
  esac

  dims="$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height \
    -of csv=p=0 "$f" 2>/dev/null)"
  [ -n "$dims" ] || continue
  ancho="$(printf '%s' "$dims" | cut -d, -f1)"
  alto="$(printf '%s' "$dims" | cut -d, -f2)"
  case "$ancho$alto" in *[!0-9]*) continue ;; esac
  if [ "$alto" -le "$tope_alto" ] && [ "$ancho" -le "$tope_ancho" ]; then
    continue
  fi

  # Todavía copiándose: mtime reciente o tamaño inestable entre chequeos.
  ahora="$(date +%s)"
  mtime="$(stat -c %Y "$f")"
  [ $((ahora - mtime)) -ge 10 ] || continue
  tam1="$(stat -c %s "$f")"
  sleep 2
  tam2="$(stat -c %s "$f")"
  [ "$tam1" = "$tam2" ] || continue

  # Destino: encaja en el tope sin agrandar, dimensiones pares (h264/yuv420).
  nuevo_ancho="$ancho"
  nuevo_alto="$alto"
  if [ "$alto" -gt "$tope_alto" ]; then
    nuevo_ancho=$((ancho * tope_alto / alto))
    nuevo_alto="$tope_alto"
  fi
  if [ "$nuevo_ancho" -gt "$tope_ancho" ]; then
    nuevo_alto=$((nuevo_alto * tope_ancho / nuevo_ancho))
    nuevo_ancho="$tope_ancho"
  fi
  nuevo_ancho=$((nuevo_ancho / 2 * 2))
  nuevo_alto=$((nuevo_alto / 2 * 2))

  ext="${f##*.}"
  tmp="${f%.*}.1080p-tmp.$ext"
  escala="scale=$nuevo_ancho:$nuevo_alto"

  movflags=()
  case "$ext" in
    webm)
      codec=(libvpx-vp9 -b:v 0 -crf 32 -cpu-used 5 -row-mt 1)
      ;;
    *)
      codec=(libx264 -preset veryfast -crf 23 -pix_fmt yuv420p)
      case "$ext" in
        mp4 | mov | m4v) movflags=(-movflags +faststart) ;;
      esac
      ;;
  esac

  echo "wallpaper-1080p: $f ${ancho}x${alto} -> ${nuevo_ancho}x${nuevo_alto}"
  if ! ffmpeg -v error -y -i "$f" -vf "$escala" -c:v "${codec[@]}" -c:a copy \
    "${movflags[@]}" "$tmp" 2>/dev/null; then
    # Fallback sin audio copiado (contenedores con audio incompatible).
    if ! ffmpeg -v error -y -i "$f" -vf "$escala" -c:v "${codec[@]}" -an \
      "${movflags[@]}" "$tmp" 2>/dev/null; then
      echo "wallpaper-1080p: FALLO al convertir $f (original intacto)"
      rm -f "$tmp"
      continue
    fi
  fi

  # Verificación antes de reemplazar: legible y dentro del tope.
  dims_tmp="$(ffprobe -v error -select_streams v:0 -show_entries stream=height \
    -of csv=p=0 "$tmp" 2>/dev/null)"
  if [ -z "$dims_tmp" ] || [ "$dims_tmp" -gt "$tope_alto" ]; then
    echo "wallpaper-1080p: salida inválida para $f (original intacto)"
    rm -f "$tmp"
    continue
  fi

  mv -f "$tmp" "$f"
done
