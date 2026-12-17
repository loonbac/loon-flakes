# luciole: explorador de archivos nativo de Wayland (C++23 sobre Meson).
#
# El código viene del input `luciole` del flake (github:noctalia-dev/luciole),
# así que `nix flake update` / `rebuild update` lo mueve como a las demás apps.
# Este archivo es el recetario portado del `nix/package.nix` de upstream, pero
# SIN sus parches históricos de nixpkgs (wayland-protocols, stb y gdk-pixbuf):
# el nixpkgs fijado ya trae wayland-protocols 1.50, stb con
# stb_image_resize2.h y gdk-pixbuf sin Glycin, que es lo que Luciole necesita.
#
# El binario NO se compila en las máquinas del flake: se construye en CI y se
# sirve por la caché binaria (ver .github/workflows/cache.yml).
{
  lib,
  stdenv,
  fetchFromGitHub,
  meson,
  ninja,
  pkg-config,
  python3,
  wayland-scanner,
  wayland,
  wayland-protocols,
  libglvnd,
  libxkbcommon,
  freetype,
  fontconfig,
  cairo,
  glib,
  glib-networking,
  gsettings-desktop-schemas,
  dconf,
  dbus,
  gvfs,
  curl,
  libxml2,
  pango,
  harfbuzz,
  libpng,
  libarchive,
  xz,
  acl,
  libwebp,
  librsvg,
  gdk-pixbuf,
  glycin-loaders,
  stb,
  ffmpeg,
  ffmpegthumbnailer,
  bat,
  bubblewrap,
  poppler-utils,
  _7zz,
  nlohmann_json,
  tomlplusplus,
  autoAddDriverRunpath,
  makeWrapper,
  adwaita-icon-theme,
  shared-mime-info,
  xdg-terminal-exec,
  # Fuente del input del flake (outPath del flake de luciole).
  src,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "luciole";
  version = lib.fileContents "${src}/VERSION";

  src = "${src}";

  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    python3
    wayland-scanner
    autoAddDriverRunpath
    makeWrapper
  ];

  nativeCheckInputs = [
    dbus
    glib
  ];

  buildInputs = [
    wayland
    wayland-protocols
    libglvnd
    libxkbcommon
    freetype
    fontconfig
    cairo
    glib
    curl
    libxml2
    pango
    harfbuzz
    libpng
    libarchive
    xz
    acl
    libwebp
    gdk-pixbuf
    librsvg
    glycin-loaders
    stb
    nlohmann_json
    tomlplusplus
  ];

  # Los archivos LTO de GNU necesitan las herramientas aware del plugin.
  preConfigure = lib.optionalString stdenv.cc.isGNU ''
    export AR="${stdenv.cc.cc}/bin/gcc-ar"
    export RANLIB="${stdenv.cc.cc}/bin/gcc-ranlib"
  '';

  mesonBuildType = "release";
  mesonFlags = [
    "-Dtests=disabled"
    (lib.mesonOption "build_revision" "v${finalAttrs.version}")
  ];

  # El wrapper aporta los ayudantes de runtime y los módulos GIO, TLS, dconf,
  # esquemas, loaders de Glycin, MIME e iconos que el paquete no enlaza pero
  # necesita en ejecución (ver PACKAGING.md).
  postFixup = ''
    wrapProgram "$out/bin/luciole" \
      --suffix PATH : "${
        lib.makeBinPath [
          xdg-terminal-exec
          ffmpeg
          ffmpegthumbnailer
          bat
          bubblewrap
          poppler-utils
          _7zz
        ]
      }" \
      --suffix GIO_EXTRA_MODULES : "${
        lib.makeSearchPath "lib/gio/modules" [
          gvfs
          glib-networking
          dconf.lib
        ]
      }" \
      --suffix XDG_DATA_DIRS : "${glib.getSchemaDataDirPath gsettings-desktop-schemas}:${
        lib.makeSearchPath "share" [
          adwaita-icon-theme
          shared-mime-info
          glycin-loaders
        ]
      }"
  '';

  passthru.glycinLoaders = glycin-loaders;

  meta = {
    description = "Native Wayland file manager with previews, tabs, split view and Miller columns";
    homepage = "https://github.com/noctalia-dev/luciole";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "luciole";
  };
})
