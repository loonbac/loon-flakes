# PNGTuber Remix (MudkipWorld, Godot): se empaqueta el ZIP oficial del release.
#
# El ZIP trae el binario Godot (`PNGTube-Remix.x86_64`), el `.pck` con los
# recursos y tres plugins nativos (CustomMesh, GlobalInput, libgodotgif,
# MiniAudio). El binario solo enlaza libc/libm/libpthread: no necesita FHS;
# el wrapper solo fija las libs de grafico y audio del sistema.
#
# Excepcion de la politica de versiones: no esta en nixpkgs ni publica flake;
# upstream solo publica assets de release. La version la mueve
# `nixos-updates apps-apply` en `rebuild update`
# (`pkgs/nixos-updates/apps.json`).
{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  alsa-lib,
  libGL,
  libpulseaudio,
  libx11,
  libxkbcommon,
  wayland,
  vulkan-loader,
  unzip,
  stdenv,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "pngtuber-remix";
  version = "1.4.7";

  src = fetchurl {
    url = "https://github.com/MudkipWorld/PNGTuber-Remix/releases/download/v${finalAttrs.version}/PNGTubeRemixV${finalAttrs.version}.Linux.zip";
    hash = "sha256-gtSo7lBHVDqey3RxCxrYPd/4DM0+O1mDUHhnSf43pgk=";
  };

  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    unzip
  ];

  buildInputs = [
    alsa-lib
    libGL
    libpulseaudio
    libx11
    libxkbcommon
    wayland
    vulkan-loader
    stdenv.cc.cc.lib
  ];

  dontUnpack = true;
  dontBuild = true;
  dontConfigure = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/libexec/pngtuber-remix" "$out/bin" "$out/share/applications"
    # El ZIP trae un unico directorio con espacio en el nombre.
    unzip -q "$src" -d "$TMPDIR/pngtuber"
    cp -a "$TMPDIR/pngtuber"/PNGTubeRemix\ Linux/. "$out/libexec/pngtuber-remix/"
    chmod +x "$out/libexec/pngtuber-remix/PNGTube-Remix.x86_64"

    makeWrapper "$out/libexec/pngtuber-remix/PNGTube-Remix.x86_64" \
      "$out/bin/pngtuber-remix" \
      --chdir "$out/libexec/pngtuber-remix" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ libGL vulkan-loader libpulseaudio alsa-lib libx11 libxkbcommon wayland ]}"

    cat > "$out/share/applications/pngtuber-remix.desktop" <<'EOF'
    [Desktop Entry]
    Name=PNGTuber Remix
    Comment=Open-source PNGTubing app
    Exec=pngtuber-remix
    Icon=applications-graphics
    Terminal=false
    Type=Application
    Categories=AudioVideo;Graphics;
    StartupWMClass=PNGTube-Remix
    EOF
    runHook postInstall
  '';

  meta = {
    description = "PNGTuber Remix, an open-source PNGTubing app";
    homepage = "https://github.com/MudkipWorld/PNGTuber-Remix";
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "pngtuber-remix";
  };
})
