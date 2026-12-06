# Host "saitina": MSI PRO B550M-P + Ryzen 5 5500 + GeForce GTX 1070.
# Dual boot Windows + NixOS. Solo compone; la lógica vive en ../../modules.
{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./monitor.nix
    ./platform.nix
    ./eac.nix
    ./epic-fortnite.nix
    ./audio.nix
    ./gaming.nix
    ./games-disk.nix
    ./gpu-fan.nix
  ];

  networking.hostName = "saitina";
  system.stateVersion = "26.05";

  # El módulo loon del fork mantiene el catálogo personal de Pi; este host
  # usa saito, no el usuario por defecto, para que pase la aserción de identidad.
  loon.username = "saito";
  loon.knownHosts = [ "saitina" ];

  # ------------------------------------------------------------- identidad
  # Los módulos del repo fijan locale/zona/teclado del autor; aquí mandan
  # los de este host (mkForce porque esos módulos no usan mkDefault).
  i18n.defaultLocale = lib.mkForce "en_US.UTF-8";
  console.keyMap = lib.mkForce "us";
  services.xserver.xkb.layout = lib.mkForce "us";
  time.timeZone = lib.mkForce "America/Argentina/Buenos_Aires";
  # Windows guarda el RTC en hora local.
  time.hardwareClockInLocalTime = true;

  # Usuario y root con la misma contraseña.
  users.users.saito.initialPassword = "saito";
  users.users.root.initialPassword = "saito";

  # -------------------------------------------------------------- arranque
  # El cargador ya no es GRUB: EAC Linux v2 exige Secure Boot y un bootloader
  # firmado por la CA de CachyOS. Todo el arranque (kernel CachyOS EAC,
  # systemd-boot firmado, parámetros de kernel) vive en ./eac.nix.
  #
  # Windows tiene su PROPIA ESP (nvme0n1p1), así que systemd-boot no lo
  # autodetecta: `./eac.nix` replica `\EFI\Microsoft` en esta ESP y declara la
  # entrada del menú, sin tocar la ESP original (sigue disponible por F11).

  # FAT32 no tiene permisos POSIX: sintetizarlos restrictivos.
  fileSystems."/boot".options = lib.mkForce [ "umask=0077" ];

  # El módulo de Equibop trae un servicio para el Razer Basilisk V3 del equipo
  # original (F13 → mute). Este host usa otro mouse: la unidad queda fuera.
  systemd.services.equibop-basilisk-mic-hotkey.enable = false;

  # Compartir pantalla: niri implementa org.gnome.Mutter.ScreenCast, así que el
  # backend correcto es xdg-desktop-portal-gnome (lo instala programs.niri). Su
  # selector "Share Screen" lista monitores y ventanas y es el que abren
  # Equibop/Discord al compartir. No fijar ScreenCast al portal wlr: su chooser
  # es fuzzel y no ofrece el selector gráfico de fuentes.
  xdg.portal.config.niri."org.freedesktop.impl.portal.ScreenCast" = "gnome";

  # El portal GNOME dibuja su diálogo con GTK4 y en la GTX 1070 bajo niri el
  # renderer Vulkan no logra presentar (vkAcquireNextImageKHR: OUT_OF_DATE_KHR):
  # el selector no llega a verse y la petición termina cancelada. Con OpenGL se
  # dibuja bien y la negociación PipeWire con niri completa.
  systemd.user.services.xdg-desktop-portal-gnome.environment.GSK_RENDERER = "gl";

  # ------------------------------------------------------------- bluetooth
  # GUI de Bluetooth: blueman (manager para emparejar/conectar + applet en la
  # bandeja de Waybar, que es quien registra el agente de BlueZ). El servicio
  # de usuario del applet vive en modules/wayland/niri/session-services.nix
  # y solo arranca si esta opción está activa.
  services.blueman.enable = true;

  # La barra ya tiene el módulo nativo `bluetooth` a la derecha (con
  # on-click → blueman-manager), que es el que se usa. El icono que el applet
  # pone en el `tray` (izquierda) duplica esa función, así que se deshabilita.
  #
  # Hay que apagar ShowConnected además de StatusIcon: ShowConnected depende
  # de StatusIcon y su carga lo arrastraría de vuelta aunque esté en la lista.
  # Ambos siguen siendo unloadable (ningún plugin no-descargable depende de
  # ellos), y PowerManager/KillSwitch ya guardan con "StatusIcon in
  # get_loaded()", así que nada más se rompe.
  #
  # Va como default del file-db de dconf: el user-db va primero en el profile,
  # así que si algún día se cambia un plugin desde el diálogo de Blueman, esa
  # elección propia pisa este default (dconf no fusiona arrays).
  programs.dconf.profiles."user".databases = [
    {
      settings = {
        "org/blueman/general" = {
          plugin-list = [
            "!ShowConnected"
            "!StatusIcon"
          ];
        };
      };
    }
  ];

  # --------------------------------------------------------------- discos
  # Soporte para sistemas de archivos NTFS (discos secundarios y Windows):
  # DATA / HELL / NAH, todos NTFS y compartidos con Windows. Se montan y
  # usan tal cual están, sin formatear.
  boot.supportedFilesystems = [ "ntfs" "vfat" ];
  boot.initrd.supportedFilesystems = [ "vfat" ];

  # Windows deja los volumenes NTFS "dirty" al apagar sin desmontaje limpio
  # (Inicio rapido) y el driver ntfs3 se niega a montarlos sin `force`: el
  # usuario ve un error generico de "bad superblock" y el disco desaparece.
  # Sin esto, cada sesion de Windows vuelve a dejar HELL (y DATA/NAH) fuera.
  # `force` es opcion del driver ntfs3; la lista allow es la builtin completa
  # mas esa opcion. El volumen del sistema Windows no se automonta (udisks
  # lo marca HintSystem), asi que queda fuera de este camino.
  environment.etc."udisks2/mount_options.conf".text = ''
    [defaults]
    ntfs:ntfs3_defaults=uid=$UID,gid=$GID,force
    ntfs:ntfs3_allow=uid=$UID,gid=$GID,umask,dmask,fmask,iocharset,discard,nodiscard,sparse,nosparse,hidden,nohidden,sys_immutable,nosys_immutable,showmeta,noshowmeta,prealloc,noprealloc,hide_dot_files,nohide_dot_files,windows_names,nocase,case,force
  '';

  # Utilidad gráfica para montar/desmontar esos discos (Disks de GNOME).
  # Nautilus (Super+E) ya se declara en modules/system/packages.nix y ntfs3g
  # en modules/services/udisks2: una sola dueña por paquete.
  environment.systemPackages = with pkgs; [
    gnome-disk-utility
  ];


  # --------------------------------------------------------------- audio
  # El repo configura extras de PipeWire en varios módulos, pero no lo
  # habilita: sin esto los binds de volumen de niri (wpctl) no tienen servidor.
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Cambio automático de salida al conectar los audífonos Bluetooth: cuando
  # aparece un sink nuevo (HAYLOU S30, por ejemplo) pasa a ser el default y
  # los streams en curso se mueven con él. PipeWire trae el módulo
  # `module-switch-on-connect` pero comentado en pipewire-pulse.conf, así que
  # aquí se carga explícitamente.
  #
  # Sin esta línea la salida no cambia sola: hay que elegirla a mano en
  # waybar/pavucontrol en cada conexión. WirePlumber sí cambia solo el PERFIL
  # (A2DP ↔ HSP/HFP) cuando una app pide el micrófono, pero eso no mueve el
  # sink por defecto.
  #
  # `ignore_virtual` (default true) deja fuera los sinks virtuales del repo
  # (pear_twitch, dolphin_stream) y `blocklist` deja fuera el HDMI de la GTX
  # (default "hdmi") más `bluez_input`: sin eso, al conectar los audífonos el
  # módulo mueve TAMBIÉN la fuente por defecto al micrófono del Bluetooth, y
  # una fuente Bluetooth activa dispara el perfil HFP, que degrada la salida
  # A2DP a calidad de teléfono. La entrada sigue siendo el PD100X (decisión
  # del dueño) y se puede elegir a mano si algún día hace falta.
  # `only_from_unavailable` está sin implementar en PipeWire.
  services.pipewire.extraConfig.pipewire-pulse."30-switch-on-connect" = {
    "pulse.cmd" = [
      {
        cmd = "load-module";
        args = "module-switch-on-connect blocklist=hdmi|bluez_input";
        flags = [ ];
      }
    ];
  };

  # Al desconectar los audífonos Bluetooth la salida debe volver al monitor,
  # no al jack del PD100X. WirePlumber elige el fallback por `priority.session`
  # y el jack del micrófono (1109) le ganaba al HDMI del monitor (696). Bajarlo
  # deja el orden natural Bluetooth (1010) > monitor (696) > PD100X (600).
  # Pero WirePlumber también recuerda el último default elegido y le suma 20000
  # al restaurarlo: con los audífonos desconectados eso devolvía el PD100X
  # aunque su prioridad ya fuera menor. Desactivar ese historial deja decidir a
  # la prioridad; `module-switch-on-connect` sigue poniendo los audífonos como
  # default al volver a conectarlos. Efecto colateral: una selección manual hecha
  # a mano no se recuerda al reiniciar la sesión.
  #
  # La ENTRADA tiene el mismo problema por empate: el PD100X y la webcam
  # (GENERAL WEBCAM) publican ambos `priority.session = 2100`, así que el
  # default lo decidía el orden de enumeración y tras reiniciar WirePlumber la
  # webcam se quedaba con el micrófono. Al desactivar el historial de defaults
  # la prioridad es la única regla, así que el PD100X (decisión del dueño) se
  # sube por encima de 2100. No se toca la webcam: si el PD100X no está
  # conectado, debe poder ganar sola.
  services.pipewire.wireplumber.extraConfig."51-audio-default-targets" = {
    "wireplumber.settings" = {
      "node.restore-default-targets" = false;
    };
    "monitor.alsa.rules" = [
      {
        matches = [
          {
            "node.name" =
              "alsa_output.usb-352f_PD100X_Podcast_Microphone_214b206000000178-00.analog-stereo";
          }
        ];
        actions.update-props = {
          "priority.session" = 600;
        };
      }
      {
        matches = [
          {
            "node.name" =
              "alsa_input.usb-352f_PD100X_Podcast_Microphone_214b206000000178-00.mono-fallback";
          }
        ];
        actions.update-props = {
          "priority.session" = 2600;
        };
      }
    ];
  };
  # PORT compila los plugins en un arbol temporal y el [patch] del repo de
  # plugins apunta a ../port, que desde /tmp resuelve a /tmp/port. El clon del
  # codigo (tag que fija el workspace de plugins) vive en el home y este
  # enlace lo recrea en cada arranque; sin el, `port plugin add` falla con
  # "failed to load source for dependency port-plugin-api".
  systemd.tmpfiles.rules = [
    "L+ /tmp/port - - - - /home/saito/.local/share/port-sdk/port"
  ];

  # --------------------------------------------------------------- limpieza
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # Deduplicación del store: reemplaza archivos idénticos por hardlinks.
  # Sin esto (auto-optimise-store=false por defecto) cada paquete que repite
  # un mismo binario o librería paga su copia completa. Semanal, a la par del
  # GC, y con Nice/IO idle de fábrica: no compite con nada.
  nix.optimise = {
    automatic = true;
    dates = "weekly";
  };
}
