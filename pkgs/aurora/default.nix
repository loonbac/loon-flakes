# Aurora: cliente de Steam nativo en Rust (https://github.com/mollie2999/Aurora).
# Se empaqueta el tarball oficial del release; los sidecars (steamhost, overlay
# Vulkan, helper html, libSDL3.so.0 y los DLL de steamclient) tienen que quedar
# junto a `aurora` porque el binario los busca en `current_exe().parent()`.
# El root de Valve (~/.local/share/Steam o STEAM_ROOT) solo se usa como motor:
# si falta el runtime de steam, el wrapper extrae el bootstrap de steam-unwrapped
# sin instalar ni exponer el cliente `steam`.
#
# Excepcion de la politica de versiones: Aurora no esta en nixpkgs ni publica
# flake; upstream tiene codigo en la rama `main` pero los sidecars (DLL de
# steamclient y overlay Vulkan) solo vienen armados en sus releases. La
# version es reproducible a proposito; la mueve `nixos-updates apps-apply` en
# cada `rebuild update` (`pkgs/nixos-updates/apps.json`), no una mano.
{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  writeShellScript,
  writeText,
  steam-unwrapped,
  nativeCompat,
  ffmpeg,
  libpulseaudio,
  dbus,
  openssl,
  systemd,
  libglvnd,
  vulkan-loader,
  libxkbcommon,
  libx11,
  libxcursor,
  libxi,
  libxrandr,
  wayland,
  stdenv,
}:

let
  runtimeLibs = [
    dbus
    openssl
    systemd
    libglvnd
    vulkan-loader
    libxkbcommon
    libx11
    libxcursor
    libxi
    libxrandr
    wayland
    stdenv.cc.cc
  ];
  libPath = lib.makeLibraryPath runtimeLibs;

  wrapper = writeShellScript "aurora-wrapper" ''
    set -e
    ROOT="${"$"}{STEAM_ROOT:-$HOME/.local/share/Steam}"
    # Motor de Valve privado para Proton/Steamworks: si falta el runtime, se
    # extrae el bootstrap de steam-unwrapped en el root. No expone el cliente.
    if [ ! -f "$ROOT/ubuntu12_32/steam-runtime/run.sh" ]; then
      mkdir -p "$ROOT"
      tar -xJf ${steam-unwrapped}/lib/steam/bootstraplinux_ubuntu12_32.tar.xz \
        -C "$ROOT" 2>/dev/null || true
    fi
    export STEAM_ROOT="$ROOT"
    # Libs dlopen-eadas que autoPatchelf no ve (Wayland/X11/xkbcommon) y las de
    # buildInputs, presentes en el cierre aunque no sean NEEDED del binario.
    export LD_LIBRARY_PATH="@libs@''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    # Compatibilidad de juegos nativos con librerías glibc viejas (ver
    # pkgs/aurora-native-compat): intercepta exec/spawn solo dentro de Aurora.
    export LD_PRELOAD="@compat@''${LD_PRELOAD:+:$LD_PRELOAD}"
    exec "@out@/libexec/aurora/aurora" "$@"
  '';

  desktop = writeText "aurora.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Aurora
    GenericName=Steam client
    Comment=Unofficial Steam client written in Rust
    Exec=aurora
    Icon=aurora
    Terminal=false
    Categories=Game;
    StartupWMClass=SteamInRust
  '';
in

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "aurora";
  version = "1.0.0-rc7";

  src = fetchurl {
    url = "https://github.com/mollie2999/Aurora/releases/download/v${finalAttrs.version}/Aurora-Linux-x86_64.tar.gz";
    hash = "sha256-jZb9HPmmue3nzPZSJV5RoIuXq4vnMG35SeFEXpvdXOY=";
  };

  # El tarball trae el directorio Aurora-Linux-x86_64/.
  sourceRoot = "Aurora-Linux-x86_64";

  nativeBuildInputs = [
    autoPatchelfHook
  ];

  # libSDL3.so.0 declara libsteam_api.so como dependencia opcional cargada por
  # dlopen (soporte de Steam Storage); el juego la aporta en tiempo de ejecución.
  autoPatchelfIgnoreMissingDeps = [ "libsteam_api.so" ];

  buildInputs = runtimeLibs;

  # Dependencias cargadas en tiempo de ejecución sin NEEDED directo.
  runtimeDependencies = [
    ffmpeg
    libpulseaudio
  ];

  dontUnpack = true;
  dontBuild = true;
  dontConfigure = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/libexec/aurora" "$out/bin" \
             "$out/share/applications" \
             "$out/share/icons/hicolor/256x256/apps"
    tar -xzf "$src" -C "$TMPDIR"
    cp -a "$TMPDIR/Aurora-Linux-x86_64"/. "$out/libexec/aurora/"
    chmod +x "$out/libexec/aurora/aurora" "$out/libexec/aurora/steamhost" \
             "$out/libexec/aurora/aurora-html-helper"

    # El wrapper se sustituye @out@ por la ruta final; así el heredoc no
    # interpreta ${"$"}{STEAM_ROOT}.
    sed -e "s|@out@|$out|g" \
        -e "s|@libs@|${libPath}|g" \
        -e "s|@compat@|${nativeCompat}/lib/libaurora_native_compat.so|g" \
        ${wrapper} > "$out/bin/aurora"
    chmod +x "$out/bin/aurora"

    install -Dm644 "$out/libexec/aurora/icon-256.png" \
      "$out/share/icons/hicolor/256x256/apps/aurora.png"
    install -Dm644 ${desktop} "$out/share/applications/aurora.desktop"
    runHook postInstall
  '';

  meta = {
    description = "Aurora, an unofficial Steam client written in Rust";
    homepage = "https://github.com/mollie2999/Aurora";
    license = lib.licenses.mit;
    mainProgram = "aurora";
    platforms = lib.platforms.linux;
  };
})
