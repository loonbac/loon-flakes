# OneLauncher (Polyfrost): no está en Flathub; se instala el bundle oficial del
# release de GitHub. La versión vive en ./version para que `nixos-updates` la
# compare con la última release y avise de actualizaciones.
#
# Excepcion de la politica de versiones: OneClient no esta en nixpkgs y el
# bundle solo existe como asset de release, no como canal. La version queda
# fijada y la mueve `nixos-updates apps-apply` en `rebuild update`
# (`pkgs/nixos-updates/apps.json`).
{ ... }:
let
  version = builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./version);
in
rec {
  inherit version;
  appId = "org.polyfrost.OneClient";
  url = "https://github.com/Polyfrost/OneLauncher/releases/download/oneclient-${version}/OneClient_${version}_linux_x86_64.flatpak";
  hash = "sha256-vYP0ml1pwvipR2dvdns68WujnOx3GNvpqUvmQDCm4NY=";

  # Entrada para `services.flatpak.packages` (nix-flatpak bundle). `bundle` es
  # un store path (builtins.fetchurl devuelve string, no derivación).
  flatpak = {
    inherit appId;
    sha256 = hash;
    bundle = builtins.fetchurl {
      inherit url;
      sha256 = hash;
    };
  };
}
