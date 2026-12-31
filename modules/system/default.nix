# Módulo "system": arranque, zona horaria, locale, keymap, servicios base de
# sesión y política de paquetes. Los paquetes globales viven en
# `packages.nix` y la presentación del sistema (fuentes, modo oscuro y
# asociaciones MIME) en `theme.nix`.
{ config, lib, pkgs, ... }:
{
  # OJO con el orden de esta lista: `lib/modules.nix` recolecta los módulos
  # por niveles y después invierte la lista (`reverseList (doCollect {}).modules`),
  # así que el orden efectivo de las definiciones —el que decide el resultado
  # del merge de opciones de lista, como `environment.systemPackages`— es el
  # INVERSO de esta lista, y el cuerpo del módulo queda al final.
  #
  # Por eso los módulos se declaran en orden inverso al deseado: se conserva
  # exactamente el mismo orden de merge que cuando `default.nix` definía todo
  # en un solo archivo (coredump → brightness → plymouth → paquetes → tema),
  # de modo que el `drvPath` del sistema no cambia con esta división.
  imports = [
    ./theme.nix
    ./packages.nix
    ./plymouth.nix
    ./brightness.nix
    ./coredump.nix
    ./newtab-dashboard.nix
  ];

  # ---- /tmp en tmpfs ----
  # El screencopy de Wayland (wf-recorder vía ressy-clips) crea archivos
  # compartidos en /tmp por frame capturado; con /tmp sobre el SSD del
  # sistema ese churn llenaba la cola de E/S y disparaba el lag a picos de
  # 100 % de IO%. /tmp es volátil por definición (tmpfiles-clean lo barre
  # igual), así que va a RAM con techo del 50 % para que un temporal grande
  # no se coma la memoria entera.
  boot.tmp.useTmpfs = true;
  boot.tmp.tmpfsSize = "50%";

  # ---- Zona horaria y localización ----
  time.timeZone = "America/Lima";

  # Un proceso resuelve su zona una sola vez al arrancar y la cachea durante
  # toda su vida. ICU —Chromium, Electron, Node, Java— devuelve literalmente
  # la cadena "Etc/Unknown" cuando no logra determinarla, y todo servicio que
  # valide ese campo rechaza la petición aunque el proceso siga vivo horas
  # después. Sin `TZ`, esa resolución depende de que la cadena de enlaces de
  # /etc/localtime esté resuelta en ese instante exacto: un cambio de
  # generación o una recolección de basura la dejan colgando, y el navegador
  # arranca con "Etc/Unknown" para el resto de su vida. Peor aún, un `TZ`
  # vacío se considera presente e inválido y provoca el mismo fallo aunque
  # /etc/localtime esté correcto.
  #
  # `TZ` es la única fuente que no depende de los enlaces de /etc. Se deriva
  # de `time.timeZone`, de modo que cada host sigue declarando su zona una
  # sola vez y aquí no se fija ninguna zona concreta.
  environment.sessionVariables.TZ = config.time.timeZone;

  i18n.defaultLocale = "es_PE.UTF-8";
  i18n.supportedLocales = [
    "C.UTF-8/UTF-8"
    "en_US.UTF-8/UTF-8"
    "es_PE.UTF-8/UTF-8"
    "es_ES.UTF-8/UTF-8"
  ];

  # Keymap de X11 y consola
  services.xserver.xkb = {
    # Los hosts con teclado físico distinto pueden sobrescribir este valor.
    layout = lib.mkDefault "es";
    variant = "";
  };
  console.keyMap = lib.mkDefault "es";

  # ---- Paquetes no libres (ej. microcode Intel) ----
  nixpkgs.config.allowUnfree = true;

  # ---- Configuración de Nix (Flakes y CLI moderno) ----
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # ---- Suavizar el I/O durante las actualizaciones ----
  # El daemon de Nix hace las descargas y escribe en /nix/store. Con clase
  # `idle` y prioridad 7 (la más baja) el disco solo lo usa cuando ninguna
  # otra cosa lo necesita: el sistema sigue respondiendo mientras actualiza.
  nix.daemonIOSchedClass = "best-effort";
  nix.daemonIOSchedPriority = 7;
  nix.daemonCPUSchedPolicy = "batch";
  # Menos descargas simultáneas: por defecto Nix abre 25 conexiones y pide
  # 16 sustituciones a la vez, lo que satura disco y red en una SSD SATA.
  nix.settings.http-connections = 8;
  nix.settings.max-substitution-jobs = 4;

  # ---- Optimización del store (deduplicación por hard links) ----
  # `auto-optimise-store` deduplica los archivos idénticos que aparecen en un
  # store path nuevo, en el momento de construirlo. `optimise` recorre el store
  # completo cada semana, para recuperar el deduplicado retroactivo de todo lo
  # que ya estaba descargado o compilado antes de activar esta opción.
  nix.settings.auto-optimise-store = true;
  nix.optimise.automatic = true;
  nix.optimise.dates = [ "weekly" ];

  # ---- Caché binaria propia (Cachix) ----
  # Los paquetes de este repo (port, nixos-updates, loon-launch...) se publican
  # en una caché pública para que la máquina los descargue en vez de compilarlos.
  # La clave de escritura vive solo en CI (secreto CACHIX_AUTH_TOKEN); aquí va
  # únicamente la clave pública de verificación.
  nix.settings.extra-substituters = [ "https://loon-flakes.cachix.org" ];
  nix.settings.extra-trusted-public-keys = [
    "loon-flakes.cachix.org-1:xsVkmne14tAk2SnsB2PMh9G79tahiPEdytxugEDFoCE="
  ];

  # ---- Compatibilidad FHS para scripts de Node/npm (ej. gentle-pi busca /bin/tar, cline busca /bin/bash) ----
  systemd.tmpfiles.rules = [
    "L+ /bin/tar - - - - ${pkgs.gnutar}/bin/tar"
    "L+ /usr/bin/tar - - - - ${pkgs.gnutar}/bin/tar"
    "L+ /bin/bash - - - - ${pkgs.bash}/bin/bash"
    "L+ /usr/bin/bash - - - - ${pkgs.bash}/bin/bash"

    # /tmp debe ser world-writable con sticky bit (1777, root). gentle-pi
    # rechaza un /tmp con otro modo (phase=registry, unsafe_path) y el
    # transporte de sesiones falla al arrancar. `z` fuerza el modo en cada
    # ejecución de tmpfiles; con `q` solo se fijaba al crear el directorio.
    "z /tmp 1777 root root -"
  ];

  # ---- Keyring del sistema (requisito de Settings Sync de VS Code) ----
  # Sin un Secret Service (org.freedesktop.secrets) en el bus de sesión,
  # VS Code no puede guardar el token de sincronización y Settings Sync
  # falla con "Cannot write to Keychain". Niri no levanta gnome-keyring
  # automáticamente, así que lo declaramos explícitamente.
  services.gnome.gnome-keyring.enable = true;

  # Desbloquear el keyring de login con la contraseña del greeter.
  # `enable = true` solo instala el daemon y el módulo PAM: sin la línea
  # de abajo ningún servicio PAM del login gráfico lo invoca, así que el
  # keyring arranca bloqueado y el agente SSH de gcr no recupera las
  # claves guardadas (de ahí el `ssh-add` que pide la frase de paso
  # «de la nada», ya con la sesión iniciada). El servicio que abre la
  # sesión es `dms-greeter`; `greetd` no lo necesita porque su PAM ya
  # incluye `login`, que sí trae `pam_gnome_keyring`.
  security.pam.services.dms-greeter.enableGnomeKeyring = true;

  # ---- Servicio dconf ----
  # Infraestructura, no presentación: los perfiles de dconf (modo oscuro en
  # `theme.nix`, iconos en `programs/gtk`) necesitan el daemon habilitado.
  programs.dconf.enable = true;

  # ---- Variables de entorno de build y sesión ----
  environment.sessionVariables = {
    PKG_CONFIG_PATH = "${pkgs.openssl.dev}/lib/pkgconfig:${pkgs.libpq.dev}/lib/pkgconfig:/run/current-system/sw/lib/pkgconfig:/run/current-system/sw/share/pkgconfig";
    LD_LIBRARY_PATH = "${pkgs.openssl.out}/lib:${pkgs.libpq.out}/lib";
    SSL_CERT_FILE = "/etc/ssl/certs/ca-bundle.crt";
    SSL_CERT_DIR = "/etc/ssl/certs";
    BROWSER = "helium";
    NPM_CONFIG_PREFIX = "${config.loon.home}/.npm-global";
  };

  # Permite ejecutar binarios instalados con `npm install -g --prefix ~/.npm-global <pkg>`
  environment.extraInit = ''
    export PATH="$PATH:$HOME/.npm-global/bin"
  '';

  # Publica los metadatos de desarrollo de los paquetes Tauri en la ruta del
  # sistema; sus .pc conservan las rutas exactas del store para headers/libs.
  environment.pathsToLink = [ "/lib/pkgconfig" "/share/pkgconfig" ];

  # Un proceso root (sudo nixos-rebuild, o la unidad desacoplada de `rebuild`)
  # debe poder evaluar el flake del usuario: libgit2 rechaza un repositorio git
  # cuyo dueño no es el usuario efectivo, y no respeta las variables
  # GIT_CONFIG_*; esta entrada lo habilita explícitamente sin perder la
  # semántica git (solo archivos trackeados).
  environment.etc."gitconfig".text = ''
    [safe]
    	directory = ${config.loon.home}/.nixos
  '';
}
