# Módulo "programs/aurora": cliente de Steam nativo en Rust (Aurora).
# Reemplaza al cliente `steam` de nixpkgs. El motor de Valve en disco
# (~/.local/share/Steam) se instala de forma privada para Aurora: no se
# expone `steam` ni `steam-run` en el sistema.
{ config, lib, pkgs, ... }:

let
  cfg = config.programs.aurora;
in
{
  options.programs.aurora = {
    enable = lib.mkEnableOption "Aurora";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.aurora or (pkgs.callPackage ../../../pkgs/aurora {
        nativeCompat = pkgs.callPackage ../../../pkgs/aurora-native-compat { };
      });
      defaultText = lib.literalExpression "pkgs.aurora";
      description = "Aurora package to install.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isx86_64;
        message = "programs.aurora only supports x86_64-linux.";
      }
    ];

    environment.systemPackages = [ cfg.package ];

    # GE-Proton para juegos Windows bajo Aurora. Aurora descubre los compat
    # tools en `<root>/compatibilitytools.d` (root = ~/.local/share/Steam) y en
    # nixpkgs solo `programs.steam` los instala; aquí se enlaza el output
    # `steamcompattool`, que ya trae su `compatibilitytool.vdf`.
    systemd.tmpfiles.rules = [
      "d ${config.loon.home}/.local/share/Steam/compatibilitytools.d 0755 ${config.loon.username} users -"
      "L+ ${config.loon.home}/.local/share/Steam/compatibilitytools.d/GE-Proton - - - - ${pkgs.proton-ge-bin.steamcompattool}"
    ];
  };
}
