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

    systemd.timers.newtab-dashboard = {
      description = "Refresca el panel de nueva pestaña";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        # Una corrida tarda varios segundos y pide ~150 MB: relee completos los archivos
        # de sesión de Pi que están creciendo, y el árbol de sesiones ronda los 2,4 GB.
        # Con cuatro segundos el servicio se solapaba consigo mismo de forma continua
        # (arrancaba antes de que terminara la corrida anterior), quemaba cerca de un
        # núcleo entero de forma permanente y mantenía la presión de memoria alta. Un
        # minuto deja el panel usable sin que el refresco sea un consumidor de fondo.
        OnUnitActiveSec = "60s";
        # Sin esto systemd puede retrasar el disparo para agruparlo con otros timers, y
        # el intervalo real se estira sin que se note en la definición.
        AccuracySec = "1s";
        Unit = "newtab-dashboard.service";
      };
    };

    # La primera generación no debe esperar al primer disparo del temporizador: si el
    # archivo no existe, la pestaña nueva abre un error de archivo no encontrado.
    systemd.services.newtab-dashboard.wantedBy = [ "multi-user.target" ];
  };
}
