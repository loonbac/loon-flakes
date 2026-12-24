//@ pragma UseQApplication
//@ pragma RespectSystemStyle
//@ pragma Env QT_STYLE_OVERRIDE = Adwaita-Dark
//@ pragma Env QT_QUICK_CONTROLS_STYLE = Fusion
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Notifications

// Los menus contextuales de la bandeja se dibujan con QtWidgets. UseQApplication
// los habilita; RespectSystemStyle conserva QT_STYLE_OVERRIDE para que Adwaita-Dark
// les de el mismo aspecto oscuro que el resto del escritorio. Quitar cualquiera
// de los dos pragmas devuelve los menus a el tema claro de Fusion.

// Entrada del shell: el servicio lo arranca con `qs -p /etc/quickshell/loonbar`.
//
// La paleta y el estado se crean una sola vez aquí y se comparten entre todas
// las pantallas. `LOON_BAR_SCREEN` permite elegir una sola salida; si está
// vacío, `Variants` instancia una barra por pantalla como antes.
ShellRoot {
    id: raiz

    // Una sola barra por sesion. Sin esto, un segundo `qs` de esta configuracion
    // (lanzado a mano o por otra unidad) arranca y dibuja una barra encima de la
    // que ya corre: Quickshell solo deduplica con `-n` y comparando la ruta exacta
    // del archivo, asi que dos copias en directorios distintos pasan las dos.
    // El guardian sale con 3 cuando ya hay otra instancia viva y este shell se cierra.
    Process {
        running: true
        command: ["/bin/sh", Quickshell.shellPath("guard.sh")]
        onExited: function (codigo) {
            if (codigo === 3)
                Qt.exit(0);
        }
    }

    readonly property string pantallaDeseada: Quickshell.env("LOON_BAR_SCREEN") || ""
    readonly property var pantallasBarra: pantallaDeseada !== ""
        ? Quickshell.screens.filter(function (pantalla) { return pantalla.name === pantallaDeseada; })
        : Quickshell.screens

    Paleta {
        id: paletaGlobal
    }

    Estado {
        id: estadoGlobal
    }

    Variants {
        model: raiz.pantallasBarra

        delegate: Component {
            Barra {
                paleta: paletaGlobal
                estado: estadoGlobal
            }
        }
    }

    // Notificaciones del propio Quickshell (sustituyen a SwayNC): el
    // servidor DBus lo registra esta ventana; el popup va bajo la barra,
    // es click-through (máscara vacía) y se cierra solo. Sin centro de
    // control ni historial: lo que no se ve a tiempo, a la app.
    NotificationServer {
        id: servidor

        bodySupported: true
        imageSupported: true
        keepOnReload: true

        onNotification: function (notificacion) {
            notificacion.tracked = true;
        }
    }

    PanelWindow {
        id: ventanaNotificaciones

        anchors {
            bottom: true
            right: true
        }

        margins {
            bottom: 12
            right: 12
        }

        implicitWidth: 400
        implicitHeight: columnaNotificaciones.implicitHeight
        color: "transparent"
        focusable: false
        mask: Region {}
        visible: servidor.trackedNotifications.values.length > 0

        WlrLayershell.namespace: "loon:notificaciones"
        // Capa overlay: por encima de ventanas en pantalla completa (juegos).
        // Sigue sin robar foco ni mouse: keyboardFocus None y mascara vacia.
        WlrLayershell.layer: WlrLayer.Overlay
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Column {
            id: columnaNotificaciones

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            spacing: 8

            Repeater {
                model: servidor.trackedNotifications

                delegate: Notificacion {
                    required property var modelData

                    notificacion: modelData
                    paleta: paletaGlobal
                }
            }
        }
    }
}
