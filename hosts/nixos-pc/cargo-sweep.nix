# Barrido semanal de artefactos Rust regenerables, exclusivo de nixos-pc
# (la PC de escritorio donde trabajan los agentes; el laptop tiene su
# propia limpieza vía ci-local y no acumula clones de sesiones).
#
# Por qué: los agentes crean worktrees/clones y copias de verificación
# que luego borran, pero sus entradas en /var/cache/rust-target quedan
# para siempre (el 2026-12-11 eran 290 entradas, ~129 GiB), y los builds
# que saltean el wrapper cargo-target-cache dejan target/ dentro de los
# repos (~134G en 18 repos ese día). Esto no se arregla pidiéndole a
# cada agente que se acuerde: el sistema barre solo, una vez por semana.
#
# Solo borra cosas regenerables y solo cuando están muertas o viejas:
#  - entradas centrales (con .workspace-path) cuyo workspace ya no existe
#  - entradas centrales sin un archivo modificado en 45 días
#  - target/ locales en ~/Proyectos sin actividad en 14 días (y nunca
#    mientras hay un cargo/rustc corriendo)
# DRY_RUN=1 imprime lo que borraría sin borrar (para probar a mano).
{ config, pkgs, ... }:

let
  sweep = pkgs.writeShellApplication {
    name = "cargo-cache-sweep";
    runtimeInputs = [ pkgs.findutils pkgs.procps ];
    text = ''
      dry=0
      if [ "''${DRY_RUN:-0}" = "1" ]; then dry=1; fi

      borrar() {
        if [ "$dry" = "1" ]; then
          echo "dry-run: rm -rf $1"
        else
          rm -rf -- "$1"
        fi
      }

      # Devuelve 0 si ningun archivo del arbol se modifico en $2 dias.
      sin_uso_reciente() {
        [ -z "$(find "$1" -type f -newermt "-$2 days" -print -quit 2>/dev/null)" ]
      }

      conteo=0
      for d in /var/cache/rust-target/*/; do
        [ -d "$d" ] || continue
        # Sin .workspace-path no es una entrada del wrapper (p. ej. un
        # CARGO_TARGET_DIR=/var/cache/rust-target literal que dejo
        # release/ y wasm32-unknown-unknown/ en la raiz): nunca se toca.
        if [ ! -f "$d/.workspace-path" ]; then
          echo "sin .workspace-path, se saltea: $d"; continue
        fi
        wp=$(cat "$d/.workspace-path" 2>/dev/null || true)
        if [ -z "$wp" ] || [ ! -d "$wp" ]; then
          echo "entrada muerta: $d (workspace: $wp)"
          borrar "$d"; conteo=$((conteo + 1)); continue
        fi
        if sin_uso_reciente "$d" 45; then
          echo "sin uso por 45 dias: $d (workspace: $wp)"
          borrar "$d"; conteo=$((conteo + 1))
        fi
      done

      if pgrep -x cargo >/dev/null || pgrep -x rustc >/dev/null; then
        echo "build en curso: se saltean los target/ locales en esta corrida"
      else
        while IFS= read -r -d $'\0' t; do
          if sin_uso_reciente "$t" 14; then
            echo "target local sin uso por 14 dias: $t"
            borrar "$t"; conteo=$((conteo + 1))
          fi
        done < <(find ${config.loon.home}/Proyectos -maxdepth 4 -type d -name target -print0 2>/dev/null)
      fi

      echo "barrido terminado: $conteo borrados (dry=$dry)"
    '';
  };
in
{
  systemd.services.cargo-cache-sweep = {
    description = "Barre artefactos Rust duplicados o muertos (cache central y target/ locales)";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${sweep}/bin/cargo-cache-sweep";
      Nice = 10;
      PrivateTmp = true;
      ReadWritePaths = [
        "/var/cache/rust-target"
        "${config.loon.home}/Proyectos"
      ];
    };
  };

  systemd.timers.cargo-cache-sweep = {
    description = "Barrido semanal de la cache de Rust";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      RandomizedDelaySec = "1d";
      Persistent = true;
      Unit = "cargo-cache-sweep.service";
    };
  };
}
