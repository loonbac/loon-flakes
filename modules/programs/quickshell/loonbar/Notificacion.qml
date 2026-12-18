import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// Una notificación del NotificationServer de Quickshell.
//
// Sin interacción a propósito: el popup vive en una ventana con la
// máscara de entrada vacía (click-through), así que nunca atrapa el
// mouse sobre un juego en pantalla completa. Se cierra solo al vencer
// su expireTimeout (o a los 5 s si la app no pide ninguno).
Rectangle {
    id: raiz

    required property var notificacion
    property var paleta: null

    // Avatar si la app lo manda (Discord: foto del usuario), si no el
    // icono temático de la app.
    readonly property string fuenteImagen: notificacion.image !== ""
        ? notificacion.image
        : (notificacion.appIcon !== "" ? Quickshell.iconPath(notificacion.appIcon) : "")

    // Entrada/salida animadas: fundido + desplazamiento desde la derecha.
    // La salida espera al fundido antes de expirar para no cortar en seco.
    property bool entrando: false
    property bool saliendo: false

    opacity: entrando && !saliendo ? 1 : 0

    Behavior on opacity {
        NumberAnimation {
            duration: 220
            easing.type: Easing.OutCubic
        }
    }

    transform: Translate {
        x: entrando && !saliendo ? 0 : 24

        Behavior on x {
            NumberAnimation {
                duration: 250
                easing.type: Easing.OutCubic
            }
        }
    }

    Component.onCompleted: entrando = true

    implicitWidth: 400
    implicitHeight: fila.implicitHeight + 24
    // Mismo lenguaje visual que las píldoras de la barra (Barra.qml):
    // fondo translúcido, borde claro sutil y radio de píldora lateral.
    radius: 10
    color: paleta.alfa(paleta.background, 0.88)
    border.width: 1
    border.color: notificacion.urgency === NotificationUrgency.Critical
        ? paleta.critical
        : paleta.alfa(paleta.foreground, 0.25)

    Row {
        id: fila

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 12
        spacing: 12

        Rectangle {
            id: avatar

            width: 56
            height: 56
            radius: 12
            clip: true
            color: paleta.alfa(paleta.foreground, 0.08)
            visible: imagen.status === Image.Ready

            Image {
                id: imagen

                anchors.fill: parent
                source: raiz.fuenteImagen
                fillMode: Image.PreserveAspectCrop
            }
        }

        Column {
            id: columna

            width: fila.width - (avatar.visible ? 68 : 0)
            spacing: 4

            Text {
                width: parent.width
                text: raiz.notificacion.summary
                color: paleta.foreground
                font.family: paleta.familia
                font.pixelSize: paleta.tamanoTexto
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }

            Text {
                width: parent.width
                text: raiz.notificacion.body
                // muted sits at ~3.8:1 on surface (unreadable small text);
                // faded foreground keeps hierarchy with far better contrast.
                color: Qt.alpha(paleta.foreground, 0.82)
                font.family: paleta.familia
                font.pixelSize: paleta.tamanoTexto
                wrapMode: Text.Wrap
                maximumLineCount: 5
                elide: Text.ElideRight
                textFormat: Text.PlainText
                visible: text.length > 0
            }

            Text {
                width: parent.width
                text: raiz.notificacion.appName
                color: Qt.alpha(paleta.foreground, 0.55)
                font.family: paleta.familia
                font.pixelSize: 11
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                textFormat: Text.PlainText
                visible: text.length > 0
            }
        }
    }

    Timer {
        interval: raiz.notificacion.expireTimeout > 0 ? raiz.notificacion.expireTimeout : 5000
        running: true
        triggeredOnStart: false

        onTriggered: {
            // Start the fade-out; the exit timer expires it once faded.
            raiz.saliendo = true;
            timerSalida.start();
        }
    }

    Timer {
        id: timerSalida

        interval: 230
        running: false
        triggeredOnStart: false

        onTriggered: {
            // expire() closes and the server drops it from the tracked
            // pool itself; touching the object afterwards errors.
            raiz.notificacion.expire();
        }
    }
}
