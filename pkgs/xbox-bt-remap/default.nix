{ pkgs }:

# El mando Xbox por Bluetooth necesita los códigos de botón de xpad, pero el
# kernel firmado de EAC no puede cargar xpadneo (sin árbol de módulos y con
# `module.sig_enforce=1`). Este servicio toma el nodo de `hid-generic` en
# exclusiva y lo reexpone con el esquema de xpad. Ver xbox_bt_remap.py.
let
  python = pkgs.python3.withPackages (pythonPackages: [ pythonPackages.evdev ]);

  package = pkgs.writeShellApplication {
    name = "xbox-bt-remap";
    runtimeInputs = [ python ];
    text = ''
      exec python3 ${./xbox_bt_remap.py} "$@"
    '';
  };
in
package.overrideAttrs (final: previous: {
  passthru = (previous.passthru or { }) // {
    # Pruebas de la tabla de remapeo. La comprobación con dispositivos reales
    # (`xbox-bt-remap --self-test`) necesita /dev/uinput, así que se ejecuta en
    # el sistema, no en el sandbox de build.
    tests.focused = pkgs.runCommand "xbox-bt-remap-tests" {
      nativeBuildInputs = [ python ];
    } ''
      cd ${./.}
      export PYTHONDONTWRITEBYTECODE=1
      python3 -m unittest -v test_remap.py
      touch $out
    '';
  };
})
