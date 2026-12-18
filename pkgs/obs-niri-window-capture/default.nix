{
  lib,
  stdenv,
  meson,
  ninja,
  pkg-config,
  obs-studio,
  glib,
  pipewire,
  json-glib,
}:

stdenv.mkDerivation {
  pname = "obs-niri-window-capture";
  version = "0.4.0";

  src = ./.;

  nativeBuildInputs = [
    meson
    ninja
    pkg-config
  ];

  buildInputs = [
    obs-studio
    glib
    pipewire
    json-glib
  ];

  meta = {
    description = "Windows-style application capture (video + audio) for OBS through niri's direct ScreenCast interface";
    homepage = "https://github.com/niri-wm/niri/wiki/Screencasting";
    license = lib.licenses.gpl2Plus;
    platforms = lib.platforms.linux;
  };
}
