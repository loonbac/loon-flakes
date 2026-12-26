# remote-launch: lanza binarios/URLs en la sesión gráfica vía systemd-run --user.
{ pkgs }:

let
  main = pkgs.writeShellApplication {
    name = "remote-launch";
    runtimeInputs = with pkgs; [ coreutils gnugrep jq systemd xdg-utils ];
    text = builtins.readFile ./remote-launch.sh;
  };

  focusedTests = pkgs.runCommand "remote-launch-focused-tests" {
    nativeBuildInputs = with pkgs; [ bash coreutils gnugrep jq python3 ];
  } ''
    ${pkgs.bash}/bin/bash ${./tests/test-remote-launch.sh} ${main}/bin/remote-launch ${./remote-launch.sh}
    touch "$out"
  '';
in
pkgs.symlinkJoin {
  name = "remote-launch";
  paths = [ main ];
  passthru.tests.focused = focusedTests;
}
