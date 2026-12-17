# Módulo "networking/discovery": encontrar las otras máquinas de la red desde
# el explorador de archivos, sin saberse las IPs.
#
# Tres piezas, y hacen falta las tres:
#
#  1. `avahi` — anuncia esta máquina por mDNS (`_sftp-ssh._tcp` y `_ssh._tcp`)
#     y deja ver las demás en el apartado Red. Sin `publish.userServices` el
#     daemon no anuncia nada; sin `openFirewall` el firewall del host tapa el
#     5353 y el anuncio no llega a nadie.
#  2. `gvfsd-dnssd` — es el puente entre Avahi y GVfs: convierte lo descubierto
#     en montajes `sftp://` que Luciole y cualquier app GTK pueden abrir. Sin
#     él, Avahi funciona y el explorador no ve nada. Lo aporta el paquete
#     `gvfs` que ya instala `services.gvfs`.
#  3. `nssmdns4` — permite resolver `loon-laptop.local` como nombre, para que
#     la conexión no dependa de una IP.
#
# Tailscale es otro camino y no se toca aquí: los nombres
# `<host>.tail3d2680.ts.net` ya resuelven por MagicDNS desde cualquier máquina
# de la tailnet, aunque no estén en la misma red local.
{ pkgs, ... }:

{
  services.avahi = {
    enable = true;

    # Publica esta máquina: sus servicios de usuario y sus direcciones.
    settings.publish = {
      disable-publishing = false;
      disable-user-service-publishing = false;
      publish-addresses = true;
    };

    # Resolución de nombres `.local` por mDNS (Avahi como backend de NSS).
    nssmdns4 = true;

    # Anuncia SSH y SFTP, que es lo que convierte la máquina en un destino
    # abrible desde el explorador. Los archivos vienen con el paquete avahi.
    extraServiceFiles = {
      ssh = "${pkgs.avahi}/etc/avahi/services/ssh.service";
      sftp-ssh = "${pkgs.avahi}/etc/avahi/services/sftp-ssh.service";
    };

    # Sin esto el firewall de NixOS bloquea el multicast de descubrimiento y
    # la máquina se anuncia solo a sí misma.
    openFirewall = true;
  };

  # El backend DNS-SD de GVfs se activa por D-Bus al primer uso, así que no
  # necesita unidad propia: `gvfs` trae `gvfsd-dnssd` en su libexec y su
  # servicio D-Bus lo levanta cuando el explorador abre Red. Declararlo aquí
  # como unidad de usuario crearía una unidad vacía que no arranca nada.
}
