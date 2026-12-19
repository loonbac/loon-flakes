{ config, pkgs, lib, helium-browser, ... }:

# Panel de nueva pestaña de Helium — CONFIGURACIÓN PERSONAL (loon.personal).
#
# No es parte del sistema compartido: es mi tablero (consumo de Pi, cuotas,
# agentes). Por eso el generador y su plantilla viven fuera de git en
# ~/.config/loon/newtab-dashboard/ y este módulo solo existe cuando
# loon.personal.enable está activo; un clon sin la capa personal no recibe
# ni el panel ni los flags personales del navegador.
#
# Dos piezas que tienen que ir juntas: el archivo de política que le dice al navegador
# qué abrir en una pestaña nueva, y el servicio que reescribe ese archivo con el estado
# actual. Sin el servicio la página queda congelada en el momento en que se instaló.
#
# La política es una política gestionada, así que Helium no deja cambiarla desde su
# interfaz. Es deliberado: la página es la misma para todas las pestañas y para las
# ventanas de incógnito, así que no hay nada que elegir por perfil.
let
  # El escritorio lo genera `accent-wallpaper`; este servicio lo vuelve a correr cuando
  # cambia el fondo de pantalla para que el acento de la página siga al del escritorio en
  # lugar de esperar al siguiente ciclo del temporizador.
  user = config.loon.username;
  home = "${config.loon.home}";
  pagePath = "${home}/.local/share/newtab/index.html";
  generador = "${home}/.config/loon/newtab-dashboard/generate.py";
in
{
  config = lib.mkIf config.loon.personal.enable {
    environment.systemPackages = [
      # Helium tal como lo lanza el escritorio. --allow-file-access-from-files deja a la
      # pagina leer su propio archivo de datos; sin el, cada file:// es un origen distinto
      # y el panel solo puede refrescarse recargandose. El puerto CDP local permite que
      # flow-mcp se adjunte a ESTA sesion (con la cuenta ya iniciada) en lugar de abrir
      # su perfil privado headless. Queda enlazado a 127.0.0.1, no a todas las interfaces.
      (pkgs.symlinkJoin {
        name = "helium";
        paths = [ helium-browser ];
        postBuild = ''
          for desktop in $out/share/applications/*.desktop; do
            sed -i "s|^Exec=helium|Exec=${helium-browser}/bin/helium --allow-file-access-from-files --remote-debugging-port=9222 --remote-debugging-address=127.0.0.1|" "$desktop"
            sed -i "s|^TryExec=helium|TryExec=${helium-browser}/bin/helium|" "$desktop"
          done
        '';
      })
    ];

    # La ruta la lee el propio Helium: el binario contiene literalmente
    # "/etc/chromium/policies", así que no hay que adivinar dónde buscar.
    environment.etc."chromium/policies/managed/00-newtab.json".text = builtins.toJSON {
      NewTabPageLocation = "file://${pagePath}";
    };

    systemd.services.newtab-dashboard = {
      description = "Genera el panel de nueva pestaña de Helium";
      serviceConfig = {
        Type = "oneshot";
        User = user;
        Group = "users";
        Environment = [ "HOME=${home}" ];
        ExecStart = "${pkgs.python3}/bin/python3 ${generador} --quiet";
        # El generador lee las sesiones de Pi, que pueden estar escribiéndose mientras
        # corre. Es lectura, así que lo único que importa es que no se acumulen corridas
        # si una tarda más que su intervalo.
        # El intervalo del temporizador tiene que quedar holgadamente por encima de la
        # duración real de una corrida; ver la nota del temporizador.
        Nice = 10;
      };
    };

    # Respaldo, no el mecanismo principal (ese es el path unit de abajo): si una
    # entrada cambia sin disparar el path (p. ej. appends a un archivo de sesión
    # existente), el panel igual se actualiza en la hora. Las edades relativas y
    # la bandera de vivo ya no dependen de este temporizador: las calcula el JS
    # de la propia página contra su reloj, así que entre corridas el panel sigue
    # latiendo sin que el generador corra. Antes el respaldo era cada 60 s y
    # quemaba ~1,6 s de CPU por corrida, todo el día, para sostener ese reloj.
    systemd.timers.newtab-dashboard = {
      description = "Respaldo horario del panel de nueva pestaña";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        OnCalendar = "hourly";
        AccuracySec = "1min";
        Unit = "newtab-dashboard.service";
      };
    };

    # El generador corre cuando cambian sus entradas de verdad: archivos del
    # router (JSONL de recibos/observaciones/cuota, control, catálogo),
    # perfiles de agentes, cuentas, el directorio de sesiones (archivos nuevos)
    # y la paleta del escritorio. Los appends a sesiones existentes no disparan
    # inotify sobre el directorio; los recoge el respaldo horario de arriba.
    systemd.paths.newtab-dashboard = {
      description = "Regenera el panel de nueva pestaña cuando cambian sus entradas";
      wantedBy = [ "paths.target" ];
      pathConfig = {
        PathChanged = [
          "${home}/.pi/agent/state/natural-adaptive-routing/control.json"
          "${home}/.pi/agent/state/natural-adaptive-routing/model-catalog.json"
          "${home}/.pi/agent/state/natural-adaptive-routing/route-receipts.jsonl"
          "${home}/.pi/agent/state/natural-adaptive-routing/route-observations.jsonl"
          "${home}/.pi/agent/state/natural-adaptive-routing/quota-cache.jsonl"
          "${home}/.pi/agent/subagents.json"
          "${home}/.pi/agent/antigravity-accounts.json"
          "${home}/.pi/agent/sessions"
          "${home}/.config/loon-shell/colors.css"
          "${home}/.config/mpvpaper/accent.txt"
          "${home}/.config/hypr/colors.conf"
        ];
      };
    };

    # La primera generación no debe esperar al primer disparo del temporizador: si el
    # archivo no existe, la pestaña nueva abre un error de archivo no encontrado.
    systemd.services.newtab-dashboard.wantedBy = [ "multi-user.target" ];
  };
}
