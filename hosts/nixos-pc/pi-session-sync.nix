# Sesiones de Pi de este host publicando al hub pi-session-sync de
# vps-hostbrr vía Tailscale (Slice 4 del plan pi-session-sync/cross-host-peer-plan).
# Solo la URL va declarada aquí; el token vive fuera de git en
# ~/.config/pi-sync/token (0600) y lo sincroniza el usuario a mano.
{ ... }:

{
  environment.sessionVariables.PI_SYNC_URL = "http://100.78.76.81:42771";
}
