# luciole: explorador de archivos nativo de Wayland, escrito en C++23 sobre
# Meson y con una copia estática de la librería de UI de Noctalia. No enlaza ni
# Qt ni GTK de widgets.
#
# El recetario es un port del `nix/package.nix` de upstream (tag v1.0.0). No se
# importa el flake de upstream: traería su propio nixpkgs y duplicaría el cierre
# del sistema. Su recetario ya está escrito contra el `pkgs` del llamante, así
# que se porta aquí y se invoca con `callPackage`.
#
# Tres ajustes son específicos de este nixpkgs y no del paquete:
#
#  1. `meson.build` exige `wayland-protocols >= 1.49` y nixpkgs 26.05 trae
#     1.48, así que el configure aborta. Se fija 1.50 desde freedesktop.
#     Los tres protocolos que usa (xdg-decoration-v1, xdg-foreign-v2,
#     xdg-dialog-v1) están en las dos versiones; el requisito es de Meson.
#  2. El `stb` de nixpkgs es de 2023 y no trae `stb_image_resize2.h`, que
#     upstream exige explícitamente. Se sube al commit que ellos fijan.
#  3. `gdk-pixbuf` 2.44.8 pide Glycin 2.2 y el `libglycin` de nixpkgs es 2.1.5.
#     Se usa 2.44.6 con Glycin habilitado, igual que hace upstream.
#
# El binario NO se compila en las máquinas del flake: se construye en CI y se
# sirve por la caché binaria (ver .github/workflows/cache.yml).
{
  lib,
  stdenv,
  fetchurl,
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
  libglycin,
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
}:

let
  version = "1.0.0";

  # nixpkgs 26.05 trae wayland-protocols 1.48 y Meson exige >= 1.49.
  wayland-protocols' = wayland-protocols.overrideAttrs (_: {
    version = "1.50";
    src = fetchurl {
      url = "https://gitlab.freedesktop.org/wayland/wayland-protocols/-/releases/1.50/downloads/wayland-protocols-1.50.tar.xz";
      hash = "sha256-RGDCDPz2i5lKXuIG7RX8Ga0xLxbJYHUYboOw4/SqSKU=";
    };
  });

  # El stb de nixpkgs es de 2023 y no incluye stb_image_resize2.h.
  stb' = stb.overrideAttrs (_: {
    version = "unstable-2025-10-26";
    src = fetchFromGitHub {
      owner = "nothings";
      repo = "stb";
      rev = "f1c79c02822848a9bed4315b12c8c8f3761e1296";
      hash = "sha256-BlyXJtAI7WqXCTT3ylww8zoG0hBxaojJnQDvdQOXJPE=";
    };
  });

  # 2.44.8 requiere Glycin 2.2; la colección empaquetada expone la API 2.1.
  pixbufWithGlycin = gdk-pixbuf.overrideAttrs (previous: {
    version = "2.44.6";
    src = fetchurl {
      url = "https://download.gnome.org/sources/gdk-pixbuf/2.44/gdk-pixbuf-2.44.6.tar.xz";
      hash = "sha256-FAwtC4mfz4U+6SsmNzydwijbzeCCCkJGaT9DKKJ0Zvo=";
    };
    buildInputs = (previous.buildInputs or [ ]) ++ [
      libglycin
      glycin-loaders
      shared-mime-info
    ];
    preBuild = (previous.preBuild or "") + ''
      export XDG_DATA_DIRS="${glycin-loaders}/share:${shared-mime-info}/share:''${XDG_DATA_DIRS:-}"
    '';
    mesonFlags =
      builtins.filter (
        flag:
        !(lib.any (name: lib.hasPrefix "-D${name}=" flag) [
          "glycin"
          "builtin_loaders"
          "png"
          "jpeg"
          "gif"
          "tiff"
          "others"
          "legacy_xpm"
        ])
      ) previous.mesonFlags
      ++ [
        "-Dglycin=enabled"
        "-Dbuiltin_loaders=glycin"
        "-Dpng=disabled"
        "-Djpeg=disabled"
        "-Dgif=disabled"
        "-Dtiff=disabled"
        "-Dothers=disabled"
        "-Dlegacy_xpm=disabled"
      ];
  });

  svgWithGlycin = librsvg.override { gdk-pixbuf = pixbufWithGlycin; };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "luciole";
  inherit version;

  src = fetchFromGitHub {
    owner = "noctalia-dev";
    repo = "luciole";
    rev = "v${version}";
    hash = "sha256-RG+wFLJzWI58MYYsb4v0D716NYIXMO8vHc/CYX0OqV0=";
  };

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
    wayland-protocols'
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
    pixbufWithGlycin
    svgWithGlycin
    glycin-loaders
    stb'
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
    (lib.mesonOption "build_revision" "v${version}")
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
