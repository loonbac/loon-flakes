{ pkgs }:

# Lichii (Eden) reescribe `~/.config/lichii/qt-config.ini` al cerrar y regenera
# los `player_0_*` desde su tabla SDL embebida, así que el perfil del mando se
# pierde. Este paquete reaplica el perfil verificado por el usuario tocando solo
# esas 15 claves, sin escribir mientras el emulador está abierto. Ver
# lichii_pad_profile.py.
let
  python = pkgs.python3;

  package = pkgs.writeShellApplication {
    name = "lichii-pad-profile";
    # `pgrep` (procps) es como se detecta un Lichii/Eden en ejecución.
    runtimeInputs = [ python pkgs.procps ];
    text = ''
      exec python3 ${./lichii_pad_profile.py} "$@"
    '';
  };
in
package.overrideAttrs (final: previous: {
  passthru = (previous.passthru or { }) // {
    # Pruebas del reescritor: comparan el archivo resultante byte por byte y
    # comprueban que un no-op no escribe (inodo y mtime intactos).
    tests.focused = pkgs.runCommand "lichii-pad-profile-tests" {
      nativeBuildInputs = [ python ];
    } ''
      cd ${./.}
      export PYTHONDONTWRITEBYTECODE=1
      python3 -m unittest -v test_lichii_pad_profile.py
      touch $out
    '';
  };
})
