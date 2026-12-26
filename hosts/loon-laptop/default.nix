# host "loon-laptop": como `src/main.rs` — solo compone,
# no define lógica. La lógica vive en ../modules.
#
# TODO: los drivers/firmware de este host están aquí abajo y NO en
# ../modules, porque son específicos del hardware de esta laptop
# (Dell Inspiron 15 3520). Otros hosts que usen este flake no deben
# heredarlos.
{ config, lib, pkgs, ... }:

{
  imports = [
    ./github-runner.nix
    ./hardware-configuration.nix
    ./platform.nix
    ./power.nix
  ];

  # Identidad del host (análogo al `[package] name` del Cargo.toml).
  networking.hostName = "loon-laptop";
  # Identidad del usuario principal (loon.username/fullName ya no tienen
  # defaults personales en el módulo compartido).
  loon.username = "loonbac";
  loon.sshHosts = [ "nixos-pc" "loon-laptop" ];
  loon.fullName = "Joshua Rosales";
  # Catálogo personal de Pi (providers, jueces, MCP) leído de
  # ~/.config/loon/pi-personal.json (fuera de git).
  loon.personal.enable = true;
  # Pool de runners + cachés globales (sccache 8G por defecto, disco chico).
  loon.devCache.enable = true;
  system.stateVersion = "26.05";

  # Bypass antiguo desfasado; se reemplaza por Cloudflare Tunnel (bypass.loonbac-dev.moe)
  services.ts-bypass.enable = false;

  # Servidores de desarrollo expuestos: 5173 = Vite (tele-owo), 8080 = API axum.
  loon.devPorts = [ 5173 8080 ];

  # Gentle Shell desde fuente: compila Shell (pnpm) + Gentle AI (Go) con los
  # últimos commits de main en cada activación que cambie la declaración.
  programs.gentle-ai.gentleShell.channel = "main";

  environment.systemPackages = [
    pkgs.cloudflared
  ];
}
