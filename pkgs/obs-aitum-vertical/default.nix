{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  binutils,
  gnutar,
  gzip,
  obs-studio,
  curl,
  qt6,
  stdenv,
}:

# Excepcion de la politica de versiones: el plugin se publica como .deb en una
# release, no hay canal; la version la mueve `nixos-updates apps-apply` en
# `rebuild update` (`pkgs/nixos-updates/apps.json`).
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "obs-aitum-vertical";
  version = "1.6.9";

  src = fetchurl {
    url = "https://github.com/Aitum/obs-vertical-canvas/releases/download/${finalAttrs.version}/vertical-canvas-linux-gnu.deb";
    hash = "sha256-AuO0mCMfSdBvp/yc0lPJjJLL7CCzo7Af5EYQxilxKuI=";
  };

  dontUnpack = true;
  # Es una biblioteca que carga OBS, no una aplicación Qt independiente.
  dontWrapQtApps = true;
  nativeBuildInputs = [
    autoPatchelfHook
    binutils
    gnutar
    gzip
  ];
  buildInputs = [
    obs-studio
    curl
    qt6.qtbase
    stdenv.cc.cc
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    ar p "$src" data.tar.gz | tar -xzf - -C "$out" --strip-components=2
    # Desde 1.6.9 el .deb trae tambien obs-modules/plugins/vertically (layout
    # nuevo de OBS 32); se conserva como viene y se quita solo lo que sobre.
    chmod u+w "$out/lib/x86_64-linux-gnu/obs-plugins/vertical-canvas.so"
    mv "$out/lib/x86_64-linux-gnu/obs-plugins" "$out/lib/obs-plugins"
    rm -rf "$out/lib/x86_64-linux-gnu"
    runHook postInstall
  '';

  meta = {
    description = "Aitum Vertical canvas plugin for OBS Studio";
    homepage = "https://github.com/Aitum/obs-vertical-canvas";
    license = lib.licenses.gpl2Only;
    inherit (obs-studio.meta) platforms;
  };
})
