# Interceptor LD_PRELOAD para Aurora: cuando un juego nativo de Steam trae
# librerías viejas de glibc (librt.so.1/libcrypt.so.1/etc.) que chocan con la
# glibc de NixOS, redirige el lanzamiento a un directorio sombra con symlinks
# a todos los archivos del juego excepto esas librerías, y copia los ejecutables
# ELF para que su RPATH $ORIGIN apunte al directorio sombra. Así cualquier
# juego instalado bajo steamapps/common usa las librerías del sistema (con
# libxcrypt-legacy en nix-ld) sin tocar el directorio original.
{ stdenv, lib }:

stdenv.mkDerivation {
  pname = "aurora-native-compat";
  version = "1.0.0";

  dontUnpack = true;

  buildPhase = ''
    runHook preBuild
    $CC -shared -fPIC -O2 -Wall -Wextra \
      -DCOMPAT_SO_PATH="\"$out/lib/libaurora_native_compat.so\"" \
      -o libaurora_native_compat.so ${./native_compat.c} -ldl
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib"
    install -m 0644 libaurora_native_compat.so "$out/lib/libaurora_native_compat.so"
    runHook postInstall
  '';

  meta = {
    description = "Aurora native game glibc compatibility wrapper";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
