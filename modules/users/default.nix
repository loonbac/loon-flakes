# Módulo "users": definición de usuarios del sistema.
# Quién puede usar qué.
{ config, lib, pkgs, ... }:

let
  inherit (config.loon) username home fullName;
in
{
  users.users.${username} = {
    isNormalUser = true;
    description = fullName;
    # Grupos: networkmanager (GUI de red), wheel (sudo), storage (montaje sin sudo).
    extraGroups = [ "networkmanager" "wheel" "storage" ];
    # Paquetes instalados SOLO para este usuario (home-manager se integra aquí).
    packages = with pkgs; [ ];
    # Shell por defecto: fish.
    shell = pkgs.fish;
    # Llave declarativa del VPS de operaciones (pool de runners). NixOS la
    # escribe en /etc/ssh/authorized_keys.d/<usuario> y sshd la suma a las
    # llaves existentes de ~/.ssh/authorized_keys (verificado en la config
    # generada): declarar esta lista no reemplaza los accesos actuales.
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO7l2eTFaIKg3x0Ujdag6L0qAcwTQpNR+UGcaW1WHHfo vps-hostbrr-remote-ops"
    ];
  };

  # npm global: instala en ~/.npm-global (el prefix del store de Nix es
  # inmutable y no se puede escribir). El PATH se gestiona en system/fish para
  # que los wrappers declarativos de NixOS tengan prioridad.
  systemd.tmpfiles.rules = [
    # Esqueleto mínimo de un home nuevo. Los módulos de aplicaciones declaran
    # sus subdirectorios concretos; estas bases evitan padres creados como root.
    "d ${home}/.config 0755 ${username} users -"
    "d ${home}/.local 0755 ${username} users -"
    "d ${home}/.local/share 0755 ${username} users -"
    "d ${home}/Pictures 0755 ${username} users -"
    "d ${home}/Pictures/Wallpaper 0755 ${username} users -"
    "d ${home}/Videos 0755 ${username} users -"
    "d ${home}/Videos/Wallpapers 0755 ${username} users -"
    "d ${home}/.npm-global 0755 ${username} users -"
    "d ${home}/.npm-global/lib 0755 ${username} users -"
    "d ${home}/.npm-global/bin 0755 ${username} users -"
  ];

  environment.sessionVariables = {
    # Tema de cursor por defecto del sistema (Win11OSX, Xcursor nativo).
    XCURSOR_THEME = "Win11OSX";
    XCURSOR_SIZE = "32";
    # Para apps GTK/Qt/Electron que leen su propio cursor.
    GTK_CURSOR_THEME = "Win11OSX";
    GTK_CURSOR_SIZE = "32";
    # Modo oscuro para apps GTK3/Electron/Chromium (virt-manager, Equibop,
    # VS Code) que leen GTK_THEME en vez de dconf. El nombre DEBE ser un tema
    # instalado: adw-gtk3 (instalado en modules/programs/gtk) provee
    # adw-gtk3-dark. "Adwaita-dark" no estaba instalado y GTK3 caía a Adwaita
    # claro. El nombre termina en -dark para que Electron/Chromium sigan en
    # modo oscuro.
    GTK_THEME = "adw-gtk3-dark";
  };
}
