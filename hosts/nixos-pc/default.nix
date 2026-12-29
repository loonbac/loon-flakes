# Host de escritorio ASRock B550 Pro4 (Ryzen 7 5700X + NVIDIA).
{ ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./platform.nix
    ./eac.nix
    ./audio.nix
    ./games-disk.nix
    ./projects-disk.nix
    ./gaming.nix
    ./streaming.nix
    ./sunshine.nix
    ./cross-toolchain.nix
    ./kalamar-toolchain.nix
    ./cargo-sweep.nix
    ./cloudflared.nix
    ./creator.nix
    ./mdm-respaldo.nix
    ./virtualisation.nix
    ./pi-session-sync.nix
  ];

  networking.hostName = "nixos-pc";
  # Identidad del usuario principal (loon.username/fullName ya no tienen
  # defaults personales en el módulo compartido).
  loon.username = "loonbac";
  loon.sshHosts = [ "nixos-pc" "loon-laptop" ];
  loon.fullName = "Joshua Rosales";
  # Catálogo personal de Pi (providers, jueces, MCP) leído de
  # ~/.config/loon/pi-personal.json (fuera de git).
  loon.personal.enable = true;
  loon.programs.wine.enable = true;
  # Pool de runners + cachés globales: el PC es el builder grande (30G sccache).
  loon.devCache.enable = true;
  loon.devCache.sccacheCacheSize = "30G";

  # La barra solo se muestra en el monitor principal horizontal; el vertical
  # secundario (HDMI-A-2) queda libre.
  loon.quickshell.screen = "DP-2";

  # Este equipo usa un teclado físico ANSI estadounidense.
  services.xserver.xkb.layout = "us";
  console.keyMap = "us";

  # Servidores de desarrollo expuestos: 5173 = Vite (tele-owo), 8080 = API axum.
  loon.devPorts = [ 5173 8080 ];

  # Gentle Shell estable: canal release, la última versión publicada. El
  # bootstrap converge el prefijo mutable a ese canal en cada activación.
  programs.gentle-ai.gentleShell.channel = "release";

  # Minecraft: el mundo abierto al LAN desde PrismLauncher escucha en *:25565.
  # Se abre solo a la tailnet, no a la LAN ni a internet: la regla se limita a
  # la interfaz tailscale0 en vez de sumar el puerto a allowedTCPPorts, que lo
  # expondría a cualquier equipo de la red local.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 25565 ];

  system.stateVersion = "26.05";
}
