#!/bin/sh
# Una sola barra por sesion.
#
# Dos `qs` de la misma configuracion conviven sin queja y dibujan dos barras
# encima. Este guardian se ejecuta al cargar el shell: escribe su propio PID en
# un cerrojo de la sesion y sale con 3 si otra instancia de quickshell viva ya
# lo tiene, para que el shell se cierre en vez de apilarse.
#
# El cerrojo guarda el PID del proceso `qs` ($PPID), no el del guardian: un
# reload de Quickshell mata al guardian y lo vuelve a lanzar, y el PID de `qs`
# no cambia, asi que la recarga no se bloquea a si misma.
lock="$XDG_RUNTIME_DIR/loonbar.lock"
me="$PPID"
other=$(cat "$lock" 2>/dev/null || true)
if [ -n "$other" ] && [ "$other" != "$me" ] \
   && kill -0 "$other" 2>/dev/null \
   && grep -qa quickshell "/proc/$other/cmdline" 2>/dev/null; then
  exit 3
fi
printf '%s\n' "$me" > "$lock"
