# host-health: estado del host en un único JSON para el pool de runners.
{ pkgs }:

let
  main = pkgs.writeShellApplication {
    name = "host-health";
    runtimeInputs = with pkgs; [ coreutils gamemode gawk gnugrep jq procps ];
    text = builtins.readFile ./host-health.sh;
  };

  focusedTests = pkgs.runCommand "host-health-focused-tests" {
    nativeBuildInputs = with pkgs; [ bash coreutils gnugrep jq python3 ];
  } ''
    ${pkgs.bash}/bin/bash ${./tests/test-host-health.sh} ${main}/bin/host-health
    touch "$out"
  '';
in
pkgs.symlinkJoin {
  name = "host-health";
  paths = [ main ];
  passthru.tests.focused = focusedTests;
}
