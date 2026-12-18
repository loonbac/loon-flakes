# Host de ejemplo: plantilla para una máquina nueva (leer antes de copiar).
#
# 1. Copia este directorio a `hosts/<tu-host>/` (p. ej. `hosts/mi-pc/`).
# 2. Genera el hardware real y sustituye el import de abajo:
#      nixos-generate-config --show-hardware-config > hosts/<tu-host>/hardware-configuration.nix
# 3. Declara el host en `flake.nix` (`nixosConfigurations`), como indica el
#    comentario de ejemplo que hay allí.
# 4. Ajusta `loon.*` abajo: quién eres y qué áreas personales copias (con TUS
#    claves en TU home, nunca las de otro). Todo lo que no enciendas
#    explícitamente queda apagado y nada de nadie se instala en tu máquina.
# 5. Primer arranque — esto vive FUERA del repo y el flake no te lo crea:
#    - Tu clave pública SSH en `users.users.<tu-usuario>.openssh.authorizedKeys`
#      de TU copia del host (el acceso SSH es solo por clave; sin esto no entras).
#    - Una contraseña inicial para tu usuario (`passwd` tras instalar, o
#      `hashedPassword` generado con `mkpasswd -m yescrypt` en tu copia del
#      host): sin ella no hay sudo interactivo.
#    - Si copias partes personales: tus archivos en `~/.config/loon/` (p. ej.
#      `pi-personal.json`) y las claves de proveedores en
#      `~/.config/<proveedor>/api-key` (0600). Con `personal.enable` apagado el
#      sistema no los lee ni los necesita; nunca los subas a git.
#    - `hardware.brightness.backend` según tu máquina (`ddc`/`intel`): sin
#      elegirlo, el comando de brillo queda sin backend y no hace nada.
#    Los directorios de fondos (`~/Videos/Wallpapers`, `~/Pictures/Wallpaper`)
#    sí se crean solos (tmpfiles); empiezan vacíos: deja ahí tus archivos.
{
  imports = [
    # Lo genera nixos-generate-config en la máquina real. Este archivo no se
    # versiona con contenido ajeno: cada host tiene el suyo.
    ./hardware-configuration.nix
  ];

  networking.hostName = "ejemplo";

  # Quién eres. Sin esto la evaluación falla a propósito (ver
  # `loon.knownHosts` en `modules/loon/default.nix`): es mejor un error claro
  # ahora que el usuario de otro instalado en silencio.
  loon.username = "tu-usuario";
  loon.fullName = "Tu Nombre";

  # Catálogo personal de loonbac, todo apagado por defecto para un host nuevo.
  # Enciende solo lo que copies con tus propios archivos:
  loon.personal.enable = false;
  # loon.personal.piProviders = true;  # + TUS claves en ~/.config/*/api-key (0600)
  # loon.personal.judges = true;       # + TUS logins de Antigravity
  # loon.personal.mcpServers = true;   # + TUS repos/wrappers en tu home

  # Puertos TCP de tus servidores de desarrollo (ejemplo).
  loon.devPorts = [ 5173 8080 ];

  system.stateVersion = "26.05";
}
