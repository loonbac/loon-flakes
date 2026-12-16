# Módulo "programs": shells y programas de usuario.
# Un "mod" que compone sub-programas.
{ config, lib, pkgs, ... }:

{
  imports = [
    ./fish
    ./ghostty
    ./rust
    ./golang
    ./quickshell
    ./swaync
    ./equibop
    ./luciole
    ./aurora
    ./yazi
    ./wine
    ./gtk
    ./obs-studio
    ./obs-pwvideo
    ./hyprlock
    ./waydroid
    ./virtualbox
    ./gentle-ai
    ./pi-ssh-clipboard
    ./veadotube-mini
    ./pear-desktop
    ./anydesk
  ];
}
