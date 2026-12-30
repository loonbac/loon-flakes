#!/usr/bin/env bash
# Tests deterministas de remote-launch con un systemd-run falso que graba
# sus argumentos. Uso: test-remote-launch.sh <binario> <script-fuente>
set -euo pipefail

bin="$1"
script_src="$2"
tmp="$(mktemp -d ./rl-test.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FALLO: $*" >&2; exit 1; }

mkdir -p "$tmp/runtime" "$tmp/x11" "$tmp/bin" "$tmp/work"
printf 'testhost\n' > "$tmp/hostname"
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$tmp/runtime/wayland-1"
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$tmp/x11/X0"

# systemd-run falso: graba args (uno por línea) y sale 0 salvo marcador.
{ printf '#!%s\n' "$BASH"; cat <<'EOF'
printf '%s\n' "$@" > "${REMOTE_LAUNCH_STUB_LOG:?}"
exit "${REMOTE_LAUNCH_STUB_RC:-0}"
EOF
} > "$tmp/bin/systemd-run"
{ printf '#!%s\n' "$BASH"; printf 'exit 0\n'; } > "$tmp/bin/xdg-open"
chmod +x "$tmp/bin/systemd-run" "$tmp/bin/xdg-open"
export PATH="$tmp/bin:$PATH"
# Binario real ejecutable del entorno (en el sandbox no existe /bin/true).
true_bin="$(command -v ls)"

run_launch() { # <stub_rc> -- resto args
  local stub_rc=$1
  shift
  shift # el "--" separador de esta función de test
  REMOTE_LAUNCH_STUB_RC="$stub_rc" \
  REMOTE_LAUNCH_STUB_LOG="$tmp/stub.log" \
  REMOTE_LAUNCH_RUNTIME_DIR="$tmp/runtime" \
  REMOTE_LAUNCH_X11_DIR="$tmp/x11" \
  REMOTE_LAUNCH_SYSTEMD_RUN="$tmp/bin/systemd-run" \
  REMOTE_LAUNCH_HOSTNAME_FILE="$tmp/hostname" \
  WAYLAND_DISPLAY='' DISPLAY='' \
    "$bin" "$@"
}
expect_fail() { # <descripcion> <args...>
  local desc=$1
  shift
  rm -f "$tmp/stub.log"
  if run_launch 0 -- "$@" >"$tmp/out.json" 2>"$tmp/err.json"; then
    fail "$desc: debió fallar y no falló"
  fi
  [ ! -f "$tmp/stub.log" ] || fail "$desc: no debió invocar systemd-run"
  jq -e '.ok == false' "$tmp/err.json" >/dev/null 2>&1 || fail "$desc: error sin JSON ok:false ($(cat "$tmp/err.json"))"
}

# Modo binario con cwd y args extra.
rm -f "$tmp/stub.log"
out=$(run_launch 0 -- --name miapp --binary "$true_bin" --cwd "$tmp/work" -- --flag x)
printf '%s' "$out" | jq -e '.ok == true and (.unit | test("^pi-remote-miapp-[0-9]+$")) and .host == "testhost"' >/dev/null \
  || fail "JSON de éxito binario inválido: $out"
for needle in --user "--unit=pi-remote-miapp-" "--setenv=XDG_RUNTIME_DIR=$tmp/runtime" \
  "--setenv=WAYLAND_DISPLAY=wayland-1" "--setenv=DISPLAY=:0" "--working-directory=$tmp/work" \
  "$true_bin" --flag x; do
  grep -qF -- "$needle" "$tmp/stub.log" || fail "stub: falta [$needle]; args: $(tr '\n' ' ' < "$tmp/stub.log")"
done
echo "ok: modo binario arma el comando correcto"

# Modo URL vía xdg-open.
rm -f "$tmp/stub.log"
out=$(run_launch 0 -- --name web --url https://example.com/a?b=1)
printf '%s' "$out" | jq -e '.ok == true and (.unit | test("^pi-remote-web-"))' >/dev/null \
  || fail "JSON de éxito URL inválido: $out"
grep -qF "xdg-open" "$tmp/stub.log" || fail "stub URL: falta xdg-open"
grep -qF "https://example.com/a?b=1" "$tmp/stub.log" || fail "stub URL: falta la URL"
echo "ok: modo URL usa xdg-open"

# Validaciones que deben rechazarse sin invocar systemd-run.
expect_fail "sin nombre" --binary "$true_bin"
expect_fail "nombre con espacios" --name "mi app" --binary "$true_bin"
expect_fail "nombre con slash" --name "../x" --binary "$true_bin"
expect_fail "nombre con punto inicial" --name ".oculto" --binary "$true_bin"
expect_fail "nombre con guion inicial" --name "-oculto" --binary "$true_bin"
expect_fail "binario y url a la vez" --name a --binary "$true_bin" --url https://example.com
expect_fail "ni binario ni url" --name a
expect_fail "binario inexistente" --name a --binary /no/existe/bin
expect_fail "binario no ejecutable" --name a --binary "$tmp/hostname"
expect_fail "cwd inexistente" --name a --binary "$true_bin" --cwd /no/existe/dir
expect_fail "url esquema javascript" --name a --url "javascript:alert(1)"
expect_fail "url con espacio" --name a --url "https://exam ple.com"
expect_fail "argumento desconocido" --name a --binary "$true_bin" --bogus
echo "ok: validaciones de argumentos"

# Fallo de systemd-run => ok:false, rc != 0.
rm -f "$tmp/stub.log"
if run_launch 3 -- --name a --binary "$true_bin" >"$tmp/out.json" 2>"$tmp/err.json"; then
  fail "systemd-run rc=3 debió propagar como error"
fi
jq -e '.ok == false' "$tmp/err.json" >/dev/null || fail "fallo systemd-run sin JSON ok:false"
echo "ok: fallo de systemd-run se reporta"

# Regla estricta: el script jamás mata procesos ni cierra ventanas.
if grep -qwE 'kill|pkill|killall|wmctrl|xdotool' "$script_src"; then
  fail "el script contiene operaciones de cierre/muerte prohibidas"
fi
echo "ok: sin operaciones de cierre"

echo "ok: todas las pruebas de remote-launch"
