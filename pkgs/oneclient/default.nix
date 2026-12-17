# OneLauncher (Polyfrost): no está en Flathub; se instala el bundle oficial del
# release de GitHub. La versión vive en ./version para que `nixos-updates` la
# compare con la última release y avise de actualizaciones.
{ ... }:
let
  version = builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./version);
in
rec {
  inherit version;
  appId = "org.polyfrost.OneClient";
  url = "https://github.com/Polyfrost/OneLauncher/releases/download/oneclient-${version}/OneClient_${version}_linux_x86_64.flatpak";
  hash = "sha256-XofHHvY9gjg7YsUg/GJ3rxAT+/ZW0YigyALJuzCDt6g=";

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
