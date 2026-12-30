# Runner self-hosted de GitHub Actions exclusivo de loon-laptop, para el
# repo Korosoft-Team/mdm-estudiante. Este archivo solo debe importarse
# desde hosts/loon-laptop/default.nix.
#
# Motivo: Korosoft-Team no tiene Pro y los runners alojados no arrancan
# por facturación. Con atestación válida el job remoto solo verifica la
# firma en segundos; este runner es el respaldo pesado para workflows que
# pidan `runs-on: [self-hosted, linux, x64]` (las etiquetas linux/x64 las
# aporta el propio runner; `loon-laptop` es la extra).
#
# El token de registro vive fuera del repo (0600, en el home del laptop;
# este repo es público). Caduca en 1 h, pero solo se usa en el alta: el
# estado persistente del servicio guarda las credenciales del runner y
# los reinicios no lo vuelven a pedir mientras el contenido no cambie.
# Para rotarlo: generar uno nuevo en el mismo fichero y hacer rebuild.
# Sin `ephemeral`: un solo runner persistente, no efímero por job.
# El servicio corre con el usuario dinámico del módulo (no como loonbac),
# así el código de un workflow no tiene acceso al home del usuario.
{ config, lib, pkgs, ... }:

{
  services.github-runners.mdm-estudiante = {
    # Retirado 2026-12-30: sin GitHub Actions en los 3 repos (gate unico
    # ci/ci-local con atestacion firmada, ADR-032 en mdm-gestor) y canal de
    # actualizaciones propio en UNMSM. Aplicar con nixos-rebuild en loon-laptop.
    enable = false;
    url = "https://github.com/Korosoft-Team/mdm-estudiante";
    name = "loon-laptop";
    tokenFile = "${config.loon.home}/.config/github-runners/mdm-estudiante.token";
    extraLabels = [ "loon-laptop" ];
    # Re-registra si ya existe un runner con este nombre (p. ej. tras
    # borrar el estado), en vez de fallar el alta.
    replace = true;
    # Toolchain mínimo en el PATH del servicio (el usuario dinámico no
    # hereda el del home): node para los runtimes de actions, pnpm para
    # el stack del repo, openssh (ssh-keygen) para verificar la atestación
    # de ci-local y curl para los instaladores tipo rustup (curl|sh).
    # Sin ellos el job en el runner fallaba en el paso de atestación
    # ("signature does not verify") y con exit 127 en el respaldo.
    extraPackages = [ pkgs.nodejs pkgs.pnpm pkgs.openssh pkgs.curl ];
    # El módulo trae Restart=no: una carrera de DNS/red al arrancar (pasó
    # en la primera activación, 2026-12-11) dejaría el runner muerto en
    # silencio hasta un restart manual. Con on-failure se reintenta solo:
    # el alta ya está guardada en el estado y no se repite si nada cambió.
    serviceOverrides.Restart = lib.mkForce "on-failure";
    serviceOverrides.RestartSec = "30s";
  };
}
