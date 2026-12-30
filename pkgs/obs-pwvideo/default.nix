{ lib
, stdenv
, fetchFromGitHub
, cmake
, ninja
, obs-studio
, pipewire
, libdrm
, libGL
, pkg-config
}:

# Excepcion de la politica de versiones: obs-pwvideo no esta en nixpkgs y su
# release se publica como tag con .deb, no como canal. La version y el rev
# fijados los mueve `nixos-updates apps-apply` en `rebuild update`
# (`pkgs/nixos-updates/apps.json`). Nota: upstream tiene un commit posterior
# al tag 0.2.4 que solo dice «Add maintenance note»; el tag es la referencia.
stdenv.mkDerivation (_finalAttrs: {
  pname = "obs-pwvideo";
  version = "0.2.4";

  src = fetchFromGitHub {
    owner = "hoshinolina";
    repo = "obs-pwvideo";
    rev = "f992e85abea95dfc58e064a47514ae0e433965be";
    hash = "sha256-CCzeK5JyCWnIcty5xaDV5uCxvrMVx50f8SoLZnlF658=";
  };

  # niri casts leave chunk->size 0 until the first frame, which made the
  # early dmabuf import skip every buffer and renegotiate forever (black
  # source). Import by fd instead for DMA-BUF.
  patches = [ ./dmabuf-chunk-size.patch ];

  nativeBuildInputs = [ cmake ninja pkg-config ];
  buildInputs = [ obs-studio pipewire libdrm libGL.dev ];

  # Keep the layout expected by pkgs.wrapOBS: the plugin binary and data live
  # under lib/obs-plugins and share/obs/obs-plugins, respectively.
  cmakeFlags = [
    "-DCMAKE_INSTALL_LIBDIR=lib"
    "-DCMAKE_INSTALL_DATAROOTDIR=share"
  ];

  meta = {
    description = "Generic PipeWire video source for OBS Studio";
    homepage = "https://github.com/hoshinolina/obs-pwvideo";
    license = lib.licenses.gpl2Only;
    inherit (obs-studio.meta) platforms;
  };
})
