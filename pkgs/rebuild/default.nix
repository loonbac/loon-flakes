# Comando custom `rebuild`: reconstruye la configuración de NixOS
# del host actual usando el flake local (~/.nixos).
# Equivalente al "cargo build && cargo run" del proyecto.
#
# Uso:
#   rebuild            # aplica los cambios (nixos-rebuild switch; sobre SSH se aplica desacoplado)
#   rebuild dry        # prueba sin aplicar
#   rebuild update     # actualiza y prepara el próximo arranque con boot (conserva boot sin switch)
#   rebuild update force  # actualiza aunque falten binarios publicados
{ pkgs, lib }:

let
  nixosUpdates = pkgs.callPackage ../nixos-updates { };

  script = pkgs.writeShellScriptBin "rebuild" ''
    set -euo pipefail

    FLAKE_DIR="$HOME/.nixos"
    HOST="''${NIXOS_HOST:-$(< /proc/sys/kernel/hostname)}"

    cd "$FLAKE_DIR"

    case "$HOST" in
      ""|*[!A-Za-z0-9_-]*)
        echo "Hostname no válido para seleccionar el flake: '$HOST'" >&2
        exit 1
        ;;
    esac

    configured_host="$(${pkgs.nix}/bin/nix eval --raw \
      "$FLAKE_DIR#nixosConfigurations.$HOST.config.networking.hostName" 2>/dev/null)" || {
      echo "El flake no contiene nixosConfigurations.$HOST" >&2
      exit 1
    }
    if [[ "$configured_host" != "$HOST" ]]; then
      echo "La configuración '$HOST' declara el hostname '$configured_host'." >&2
      exit 1
    fi

    case "''${1:-switch}" in
      dry)
        sudo nixos-rebuild dry-run --flake ".#$HOST"
        ;;
      update)
        # 1) Apps locales (Aurora, OneClient, ...): se aplican siempre, aunque
        #    nixpkgs esté bloqueado, porque su binario se descarga directo y no
        #    depende de lo publicado por NixOS. Si no hay red, no rompe nada.
        apps_out="$(${nixosUpdates}/bin/nixos-updates apps-apply 2>&1 || true)"
        echo "$apps_out"
        apps_changed=0
        case "$apps_out" in
          *"actualizado a "*|*"apps actualizadas"* ) apps_changed=1 ;;
        esac

        # 1b) Kernel CachyOS-EAC: se aplica solo (ya no pregunta), pero si
        #     algo falla se revierte sources.json y se sigue con lo demas.
        kernel_snapshot="$(${pkgs.coreutils}/bin/mktemp /tmp/cachyos-eac-sources.XXXXXX.json)"
        ${pkgs.coreutils}/bin/cp -f "$FLAKE_DIR/pkgs/cachyos-eac/sources.json" "$kernel_snapshot"
        kernel_ok=1
        if ! kernel_out="$(${nixosUpdates}/bin/nixos-updates kernel-apply --yes 2>&1)"; then
          kernel_ok=0
        fi
        echo "$kernel_out"
        eval_err="$(${pkgs.coreutils}/bin/mktemp /tmp/cachyos-eac-eval.XXXXXX.err)"
        if [ "$kernel_ok" -eq 1 ]; then
          # Verificar que la configuracion evalua con el kernel nuevo antes
          # de darla por buena (hashes, modulo nvidia, modDirVersion...).
          if ! ${pkgs.nix}/bin/nix eval --raw "$FLAKE_DIR#nixosConfigurations.$HOST.config.system.build.toplevel.drvPath" \
              > /dev/null 2>"$eval_err"; then
            kernel_ok=0
          fi
        fi
        if [ "$kernel_ok" -eq 0 ]; then
          ${pkgs.coreutils}/bin/cp -f "$kernel_snapshot" "$FLAKE_DIR/pkgs/cachyos-eac/sources.json"
          echo
          echo "ERROR: la actualizacion del kernel CachyOS-EAC fallo; se revirtio sources.json."
          echo "--------------------------------------------------------------------"
          echo "$kernel_out"
          if [ -s "$eval_err" ]; then
            ${pkgs.coreutils}/bin/cat "$eval_err"
          fi
          echo "--------------------------------------------------------------------"
          echo "El resto de la actualizacion (apps y nixpkgs) continua."
          echo
        else
          case "$kernel_out" in
            *"actualizado a"*|*"actualizada a"*) apps_changed=1 ;;
          esac
        fi
        ${pkgs.coreutils}/bin/rm -f "$kernel_snapshot" "$eval_err"
        # 2) Nixpkgs: antes de mover el lock se comprueba que lo que trae la
        #    actualización tenga binario publicado; si no, no se aplica nada de
        #    nixpkgs y se informa qué falta. "rebuild update force" lo saltea.
        force="''${2:-}"
        gate_rc=0
        gate_out="$(${nixosUpdates}/bin/nixos-updates gate 2>&1)" || gate_rc=$?
        if [ "$gate_rc" -eq 3 ] && [ "$force" != "force" ]; then
          echo "$gate_out"
          echo
          if [ "$apps_changed" -eq 1 ]; then
            echo "Apps locales actualizadas; NixOS sigue sin binarios publicados."
            sudo nixos-rebuild boot --flake ".#$HOST"
            echo "Las apps locales ya están en el próximo arranque (no reinicié la sesión)."
          else
            echo "No se aplicó la actualización: hay paquetes sin binario publicado."
            echo "Si querés forzarla igualmente: 'rebuild update force'."
          fi
          exit 1
        fi
        echo "$gate_out"

        nix flake update
        # Una actualización de inputs puede cambiar componentes fundamentales
        # (greetd, PAM, systemd, drivers...). Aplicarlos con `switch` mientras
        # hay una sesión gráfica activa puede quitarle el seat/DRM a niri y
        # dejar un compositor viejo vivo, provocando un bucle de login.
        # `boot` instala y firma la generación sin tocar la sesión actual.
        sudo nixos-rebuild boot --flake ".#$HOST"
        echo
        echo "Actualización preparada de forma segura."
        echo "La sesión actual no fue reiniciada; reinicia cuando quieras aplicarla."
        ;;
      switch)
        # `nixos-rebuild switch` ejecuta `switch-to-configuration` a través de
        # `systemd-run --pipe`. Si el comando corre por SSH y la conexión cae,
        # systemd cancela la activación a mitad de camino y puede dejar servicios
        # críticos detenidos (como ocurrió con NetworkManager el 2026-09-22).
        # Para evitarlo, sobre SSH desacoplamos la activación en una unidad transitoria
        # propia de systemd y seguimos su log con journalctl. Si la sesión SSH muere,
        # el seguimiento termina pero la unidad sigue corriendo hasta completarse.
        if [[ -n "''${SSH_CONNECTION:-}" ]]; then
          sudo -v
          unit="loon-rebuild-$(date +%s)"
          echo "Ejecutando switch desacoplado en la unidad systemd '$unit'..."
          echo "Si la conexión SSH se interrumpe, la activación continuará sin detenerse."
          echo "Para seguir los registros más tarde: sudo journalctl -u $unit -f"
          echo
          sudo systemd-run \
            --unit="$unit" \
            --collect \
            --no-block \
            --property=Type=oneshot \
            --property=WorkingDirectory="$FLAKE_DIR" \
            --property=Environment=PATH=/run/current-system/sw/bin:/run/wrappers/bin:/usr/bin:/bin \
            /run/current-system/sw/bin/nixos-rebuild switch --flake ".#$HOST"
          sudo journalctl -u "$unit" -f --no-pager || true
        else
          sudo nixos-rebuild switch --flake ".#$HOST"
        fi
        ;;
      *)
        echo "Uso: rebuild [switch|dry|update]" >&2
        exit 1
        ;;
    esac
  '';
in
script
