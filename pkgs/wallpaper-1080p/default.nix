# Script "wallpaper-1080p": baja a 1080p los videos nuevos de la carpeta de
# wallpapers animados, en el lugar y con el mismo nombre.
#
# Escanea ~/Videos/Wallpapers (o el directorio dado como argumento):
# - salta lo que ya está dentro de 1920x1080 (no toca nada existente),
# - salta lo que todavía se está copiando (mtime reciente o tamaño inestable),
# - codifica el resto a un temporal junto al original (tope de alto 1080 y
#   de ancho 1920, aspecto conservado, nunca agranda), verifica el resultado
#   con ffprobe y recién entonces reemplaza al original: el original solo
#   desaparece tras una conversión verificada, y conserva nombre y contenedor.
#
# Lo disparan una unidad path sobre la carpeta y la pasada inicial de la
# sesión (session-services.nix); cada pasada es idempotente.
# Prueba funcional: test.sh en este directorio.
{ pkgs }:

pkgs.writeShellApplication {
  name = "wallpaper-1080p";

  runtimeInputs = with pkgs; [ ffmpeg util-linux ];

  text = builtins.readFile ./wallpaper-1080p.sh;
}
