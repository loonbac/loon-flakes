# Shim "mpvpaper-wallpaper" sobre la instancia hyperemia-video.
#
# loon-launch (picker Super+B) sigue llamando `mpvpaper-wallpaper set NOMBRE`
# para los videos. Este script conserva ese nombre y esa CLI, pero delega en
# el daemon Hyperemia de video (socket propio, namespace Background). El state
# del video elegido sigue en ~/.config/mpvpaper/current.txt, que es el mismo
# archivo que lee el servicio hyperemia-video al arrancar.
{ pkgs, hyperemia, accent-wallpaper }:

pkgs.writeShellScriptBin "mpvpaper-wallpaper" ''
  export HYPEREMIA_SOCKET="''${HYPEREMIA_SOCKET:-''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hyperemia-video.sock}"
  HYPEREMIA="${hyperemia}/bin/hyperemia"
  VIDEOS="$HOME/Videos/Wallpapers"

  # El daemon de video se cuelga tras un rato (loop de present que no
  # responde IPC; visto en vivo con minutos de CPU en spin). Si no responde
  # a status en 3s, se reinicia el servicio y se reintenta una vez.
  ensure_daemon() {
    if ! timeout 3 "$HYPEREMIA" status >/dev/null 2>&1; then
      ${pkgs.systemd}/bin/systemctl --user restart hyperemia-video.service >/dev/null 2>&1 || true
      for _ in $(seq 1 20); do
        timeout 3 "$HYPEREMIA" status >/dev/null 2>&1 && break
        sleep 0.25
      done
    fi
  }

  # La CLI histórica devolvía una palabra (playing/paused/stopped); Hyperemia
  # informa `ok mode=... paused=<motivos|none>`. Traducimos para que los
  # consumidores existentes (laptop-power-profile-session) sigan funcionando.
  status_word() {
    local out
    out=$(timeout 3 "$HYPEREMIA" status 2>/dev/null) || { echo stopped; return 0; }
    case "$out" in
      *" paused=none"*) echo playing ;;
      *" paused="*) echo paused ;;
      *) echo unavailable ;;
    esac
  }

  case "''${1:-}" in
    "")
      ensure_daemon
      ;;
    set)
      name="''${2:-}"
      [ -n "$name" ] || { echo "Uso: mpvpaper-wallpaper set NOMBRE" >&2; exit 1; }
      vid="$VIDEOS/$name"
      [ -f "$vid" ] || { echo "No existe el video: $name" >&2; exit 1; }
      mkdir -p "$HOME/.config/mpvpaper"
      printf '%s\n' "$name" > "$HOME/.config/mpvpaper/current.txt"
      ${accent-wallpaper}/bin/accent-wallpaper from "$vid" >/dev/null 2>&1 || true
      ensure_daemon
      exec ${pkgs.coreutils}/bin/timeout 15 "$HYPEREMIA" set "$vid" random
      ;;
    pause)
      exec "$HYPEREMIA" pause "''${2:-manual}"
      ;;
    resume)
      if [ -n "''${2:-}" ]; then
        exec timeout 3 "$HYPEREMIA" resume "$2"
      fi
      status_out=$(timeout 3 "$HYPEREMIA" status 2>/dev/null) || exit 1
      reasons=$(printf '%s\n' "$status_out" | sed -n 's/.* paused=\([^ ]*\).*/\1/p')
      [ -n "$reasons" ] && [ "$reasons" != none ] || exit 0
      IFS=, read -r -a pause_reasons <<< "$reasons"
      for reason in "''${pause_reasons[@]}"; do
        timeout 3 "$HYPEREMIA" resume "$reason" >/dev/null || exit 1
      done
      [ "$(status_word)" = playing ] || exit 1
      ;;
    status)
      status_word
      ;;
    list)
      find "$VIDEOS" -maxdepth 1 -type f \( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.gif' \) -printf '%f\n' | sort
      ;;
    stop)
      exec ${pkgs.systemd}/bin/systemctl --user stop hyperemia-video.service
      ;;
    *)
      echo "Uso: mpvpaper-wallpaper [set NOMBRE|pause [MOTIVO]|resume [MOTIVO]|status|list|stop]" >&2
      exit 1
      ;;
  esac
''
