{ pkgs
, hyperemia
, hyperemiaVideoShim ? pkgs.callPackage ../hyperemia-video-shim {
    accent-wallpaper = pkgs.callPackage ../accent-wallpaper { };
    inherit hyperemia;
  }
}:

let
  rootProfile = pkgs.writeShellApplication {
    name = "laptop-power-profile";
    runtimeInputs = with pkgs; [
      bluez coreutils gawk gnugrep hdparm iw networkmanager procps systemd util-linux
    ];
    text = builtins.readFile ./laptop-power-profile.sh;
  };

  sessionProfile = pkgs.writeShellApplication {
    name = "laptop-power-profile-session";
    runtimeInputs = with pkgs; [ coreutils jq niri hyperemiaVideoShim ];
    text = builtins.readFile ./laptop-power-profile-session.sh;
  };

  batteryChargeLimit = pkgs.writeShellApplication {
    name = "laptop-battery-charge-limit";
    runtimeInputs = with pkgs; [ coreutils ];
    text = builtins.readFile ./laptop-battery-charge-limit.sh;
  };

  focusedTests = pkgs.runCommand "laptop-power-profile-focused-tests" {
    nativeBuildInputs = with pkgs; [ bash coreutils gnugrep gawk ];
  } ''
    ${pkgs.bash}/bin/bash ${./tests/test-power-profile.sh} \
      ${rootProfile}/bin/laptop-power-profile \
      ${batteryChargeLimit}/bin/laptop-battery-charge-limit
    touch "$out"
  '';
in
pkgs.symlinkJoin {
  name = "laptop-power-profile";
  paths = [ rootProfile sessionProfile batteryChargeLimit ];
  passthru.tests.focused = focusedTests;
}
