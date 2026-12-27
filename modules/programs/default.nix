# Módulo "programs": shells y programas de usuario.
# Un "mod" que compone sub-programas.
{ config, lib, pkgs, ... }:

{
  imports = [
    ./fish
    ./fastfetch
    ./ghostty
    ./rust
    ./golang
    ./dev-cache
    ./quickshell
    ./equibop
    ./luciole
    ./aurora
    ./yazi
    ./wine
    ./gtk
    ./obs-studio
    ./obs-pwvideo
    ./hyprlock
    ./gentle-ai
    ./pi-ssh-clipboard
    ./computer-use
    ./pear-desktop
    ./ytm-rs
    ./anydesk
    ./helium
    ./ressy-clips
  ];
}
