# Módulo "programs": shells y programas de usuario.
# Un "mod" que compone sub-programas.
{ config, lib, pkgs, ... }:

{
  imports = [
    ./fish
    ./ghostty
    ./rust
    ./quickshell
    ./swaync
    ./equibop
    ./omafiles
    ./yazi
    ./wine
    ./gtk
    ./obs-studio
    ./obs-pwvideo
    ./hyprlock
    ./virtualbox
    ./gentle-ai
    ./pi-ssh-clipboard
    ./veadotube-mini
    ./pear-desktop
    ./xbox-bt-remap
    ./lichii-pad-profile
  ];
}
