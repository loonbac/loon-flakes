# Procesos persistentes de la sesión Niri.
#
# No se lanzan desde `spawn-at-startup`: systemd los supervisa, evita
# duplicados, los reinicia tras un fallo y los detiene junto con la sesión.
{ config, lib, pkgs, loonLaunch, hyperemia, ... }:

let
  accentWallpaper = pkgs.callPackage ../../../pkgs/accent-wallpaper { };
  hyperemiaVideoStart = pkgs.writeShellScriptBin "hyperemia-video-start" ''
    vid=""
    state="$HOME/.config/mpvpaper/current.txt"
    dir="$HOME/Videos/Wallpapers"
    if [ -f "$state" ]; then
      cand="$dir/$(cat "$state")"
      [ -f "$cand" ] && vid="$cand"
    fi
    if [ -z "$vid" ]; then
      vid=$(find "$dir" -maxdepth 1 -type f \( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.mov' \) | sort | head -1)
    fi
    [ -n "$vid" ] || exit 0
    exec ${hyperemia}/bin/hyperemia --image "$vid" --effect random --duration-ms 1500 --fps 60
  '';
  wallpaper1080p = pkgs.callPackage ../../../pkgs/wallpaper-1080p { };
  # En un host con NVIDIA la barra debe ver solo el vendor de EGL de NVIDIA. El
  # directorio compartido del sistema trae tambien el de mesa: cargarlo mete
  # libgallium y libLLVM (~100 MB de PSS) aunque la barra renderice en la GPU.
  usaNvidia = lib.elem "nvidia" config.services.xserver.videoDrivers;
  eglVendorDirs =
    if usaNvidia then "${config.hardware.nvidia.package}/share/glvnd/egl_vendor.d" else null;
  sessionUnit = {
    wantedBy = [ "loon-niri-session.target" ];
    after = [ "niri.service" ];
    partOf = [ "loon-niri-session.target" ];
  };
  resilientService = {
    Restart = "on-failure";
    RestartSec = "1s";
    Environment = [
      "HOME=${config.loon.home}"
      # Las unidades NixOS reciben por defecto un PATH mínimo. La barra y los
      # Exec de los .desktop necesitan los wrappers y paquetes del sistema
      # completo, igual que los procesos lanzados por Niri.
      "PATH=/run/wrappers/bin:/run/current-system/sw/bin"
    ];
  };
in
{
  systemd.user.targets.loon-niri-session = {
    description = "Servicios persistentes del escritorio Niri de Loon";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" "niri.service" ];
    partOf = [ "graphical-session.target" ];
  };

  systemd.user.services.quickshell = sessionUnit // {
    description = "Barra custom de la sesión Niri";
    serviceConfig = resilientService // {
      ExecStart = "${pkgs.quickshell}/bin/qs -p /etc/quickshell/loonbar";
      # Reaplicar la paleta cacheada del wallpaper antes de arrancar: cualquier
      # rebuild puede dejar los archivos en los valores sembrados por tmpfiles.
      # El guion delante la hace opcional si no hay wallpaper activo.
      ExecStartPre = "-${accentWallpaper}/bin/accent-wallpaper";
      # La barra no debe adivinar el backend de brillo del host.
      Environment = resilientService.Environment ++ [
        "LOON_BRIGHTNESS_COMMAND=${config.hardware.brightness.command}"
        # Salida elegida por cada host; vacío significa «todas las pantallas».
        "LOON_BAR_SCREEN=${if config.loon.quickshell.screen == null then "" else config.loon.quickshell.screen}"
        # QStyle usado por los menus QtWidgets de la bandeja. El wrapper de
        # Quickshell anade sus propios QT_PLUGIN_PATH delante de este valor.
        "QT_PLUGIN_PATH=${pkgs.adwaita-qt6}/lib/qt-6/plugins"
      ] ++ lib.optional (eglVendorDirs != null) "__EGL_VENDOR_LIBRARY_DIRS=${eglVendorDirs}";
    };
  };

  # programs.hyprlock ya declara esta unidad y su ExecStart; aquí cambiamos
  # únicamente su pertenencia al target. El symlink de configuración se crea
  # declarativamente antes de que pueda comenzar la sesión.
  systemd.user.services.hypridle = sessionUnit // {
    wantedBy = lib.mkForce [ "loon-niri-session.target" ];
    description = "Bloqueo por inactividad de la sesión Niri";
    serviceConfig = resilientService;
  };

  systemd.user.services.loon-launch = sessionUnit // {
    description = "Launcher persistente de la sesión Niri";
    serviceConfig = resilientService // {
      ExecStart = "${loonLaunch}/bin/loon-launch";
    };
  };

  # Fondo animado (video) en la capa Background, encima del estatico del
  # backdrop: instancia Hyperemia separada (namespace/socket propios). El
  # video sale del state de mpvpaper (current.txt) o el primero de la carpeta.
  systemd.user.services.hyperemia-video = sessionUnit // {
    description = "Fondo animado (video) Hyperemia en capa Background";
    serviceConfig = resilientService // {
      Environment = resilientService.Environment ++ [
        "HYPEREMIA_NAMESPACE=loon:blood-video"
        "HYPEREMIA_SOCKET=%t/hyperemia-video.sock"
      ];
      ExecStart = "${hyperemiaVideoStart}/bin/hyperemia-video-start";
    };
  };

  # Videos nuevos en la carpeta de wallpapers: si superan 1080p se bajan a
  # 1080 en el lugar (mismo nombre); lo que ya cabe en el tope no se toca.
  # La pasada inicial cubre lo subido con la sesión apagada; la unidad path
  # dispara ante cada cambio de la carpeta.
  systemd.user.services.wallpaper-1080p = sessionUnit // {
    description = "Baja a 1080p los wallpapers animados nuevos";
    serviceConfig = resilientService // {
      ExecStart = "${wallpaper1080p}/bin/wallpaper-1080p";
    };
  };

  systemd.user.paths.wallpaper-1080p = {
    description = "Vigila Videos/Wallpapers para bajar videos nuevos a 1080p";
    wantedBy = [ "loon-niri-session.target" ];
    pathConfig.PathModified = [ "${config.loon.home}/Videos/Wallpapers" ];
  };

  # Google Drive como partición de red (rclone mount). La caché VFS va en
  # modo full (acotada a 512M / 48h): el archivo se descarga local al leerse
  # y de ahi sirven seeks/demux de reproductores como VLC, que con streaming
  # minimal se quedan sin poder prellenar su buffer sobre FUSE. Directorios/atributos casi en vivo:
  # caché de 10s más polling de cambios de Drive cada minuto, para que lo
  # creado en la web aparezca en el montaje en segundos, no en horas. No
  # arranca hasta que existe la
  # configuración del remoto (el OAuth se crea una vez, aparte).
  systemd.user.services.rclone-gdrive = sessionUnit // {
    description = "Google Drive montado con rclone (caché completa acotada)";
    unitConfig.ConditionPathExists = "${config.loon.home}/.config/rclone/rclone.conf";
    serviceConfig = resilientService // {
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${config.loon.home}/GoogleDrive";
      ExecStart = "${pkgs.rclone}/bin/rclone mount gdrive: ${config.loon.home}/GoogleDrive --vfs-cache-mode full --vfs-cache-max-size 512M --vfs-cache-max-age 48h --dir-cache-time 10s --attr-timeout 10s --poll-interval 1m --buffer-size 16M --drive-chunk-size 64M --umask 022";
    };
  };

  systemd.user.services.udiskie = sessionUnit // {
    description = "Automontaje de medios extraíbles de la sesión Niri";
    serviceConfig = resilientService // {
      ExecStart = "${pkgs.udiskie}/bin/udiskie --automount --notify";
    };
  };

  systemd.user.services.wl-clip-persist = sessionUnit // {
    description = "Persistencia del portapapeles Wayland";
    serviceConfig = resilientService // {
      ExecStart = "${pkgs.wl-clip-persist}/bin/wl-clip-persist --clipboard both";
    };
  };

  systemd.user.services.cliphist-text = sessionUnit // {
    description = "Historial de texto del portapapeles Wayland";
    serviceConfig = resilientService // {
      ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type text --watch ${pkgs.cliphist}/bin/cliphist store";
    };
  };

  systemd.user.services.cliphist-image = sessionUnit // {
    description = "Historial de imágenes del portapapeles Wayland";
    serviceConfig = resilientService // {
      ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type image --watch ${pkgs.cliphist}/bin/cliphist store";
    };
  };
}
