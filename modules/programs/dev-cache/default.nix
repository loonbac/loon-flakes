# Módulo "programs/dev-cache": cachés globales de desarrollo compartidas
# para todos los proyectos (sin config por repo) y binarios del pool de
# runners (host-health, remote-launch).
#
# No sustituye al wrapper cargo-target-cache: CARGO_TARGET_DIR (artefactos
# por workspace) y CARGO_HOME (registro/fuentes) son capas distintas, y
# sccache envuelve a rustc vía RUSTC_WRAPPER sin tocar ese wrapper. El
# barrido semanal de /var/cache/rust-target sigue siendo cargo-sweep
# (nixos-pc); aquí solo se purgan builds remotos viejos en el home.
{ config, lib, pkgs, ... }:

let
  cfg = config.loon.devCache;
  inherit (config.loon) username home;
  cacheRoot = "/var/cache/dev-cache";

  hostHealth = pkgs.callPackage ../../../pkgs/host-health { };
  remoteLaunch = pkgs.callPackage ../../../pkgs/remote-launch { };

  sweep = pkgs.writeShellApplication {
    name = "dev-cache-sweep";
    runtimeInputs = [ pkgs.coreutils pkgs.findutils ];
    text = ''
      dry=0
      if [ "''${DRY_RUN:-0}" = "1" ]; then dry=1; fi
      base="${home}/remote-builds"
      [ -d "$base" ] || { echo "sin $base: nada que barrer"; exit 0; }

      conteo=0
      while IFS= read -r -d $'\0' d; do
        echo "build remoto sin uso por 14 dias: $d"
        if [ "$dry" = "1" ]; then
          echo "dry-run: rm -rf -- $d"
        else
          rm -rf -- "$d"
        fi
        conteo=$((conteo + 1))
      done < <(find "$base" -mindepth 1 -maxdepth 1 -type d -mtime +14 -print0 2>/dev/null)

      echo "barrido de remote-builds terminado: $conteo borrados (dry=$dry)"
    '';
  };
in
{
  options.loon.devCache = {
    enable = lib.mkEnableOption "cachés globales de desarrollo (/var/cache/dev-cache) y binarios del pool de runners";
    sccacheCacheSize = lib.mkOption {
      type = lib.types.str;
      default = "8G";
      description = "Cuota del caché de sccache (SCCACHE_CACHE_SIZE). 30G en el PC, 8G en la laptop.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      hostHealth
      remoteLaunch
      sweep
      pkgs.sccache
    ];

    systemd.tmpfiles.rules = [
      "d ${cacheRoot} 0755 ${username} users -"
      "d ${cacheRoot}/cargo 0755 ${username} users -"
      "d ${cacheRoot}/sccache 0755 ${username} users -"
      "d ${cacheRoot}/pnpm-store 0755 ${username} users -"
      "d ${cacheRoot}/npm 0755 ${username} users -"
      "d ${cacheRoot}/uv 0755 ${username} users -"
      # Padre explícito: sin esta regla tmpfiles crea go/ como root y no
      # llega a crear mod/ ni build/ (visto en vivo en la laptop).
      "d ${cacheRoot}/go 0755 ${username} users -"
      "d ${cacheRoot}/go/mod 0755 ${username} users -"
      "d ${cacheRoot}/go/build 0755 ${username} users -"
    ];

    # Variables de sesión para TODA shell/PAM nueva: cero config por repo.
    # RUSTC_WRAPPER=sccache convive con cargo-target-cache (que solo fija
    # CARGO_TARGET_DIR) y respeta CARGO_TARGET_DIR ya definido.
    environment.sessionVariables = {
      CARGO_HOME = "${cacheRoot}/cargo";
      RUSTC_WRAPPER = "sccache";
      SCCACHE_DIR = "${cacheRoot}/sccache";
      SCCACHE_CACHE_SIZE = cfg.sccacheCacheSize;
      npm_config_cache = "${cacheRoot}/npm";
      npm_config_store_dir = "${cacheRoot}/pnpm-store";
      PNPM_STORE_DIR = "${cacheRoot}/pnpm-store";
      UV_CACHE_DIR = "${cacheRoot}/uv";
      GOMODCACHE = "${cacheRoot}/go/mod";
      GOCACHE = "${cacheRoot}/go/build";
    };

    systemd.services.dev-cache-sweep = {
      description = "Barre builds remotos viejos de ~/remote-builds (>14 días sin actividad)";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${sweep}/bin/dev-cache-sweep";
        Nice = 10;
        PrivateTmp = true;
        ReadWritePaths = [ "${home}/remote-builds" ];
      };
    };

    systemd.timers.dev-cache-sweep = {
      description = "Barrido semanal de remote-builds";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "weekly";
        RandomizedDelaySec = "1d";
        Persistent = true;
        Unit = "dev-cache-sweep.service";
      };
    };
  };
}
