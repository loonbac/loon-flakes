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

    implicitWidth: 400
    implicitHeight: columna.implicitHeight + 24
    radius: 16
    color: paleta.surface
    border.width: 1
    border.color: notificacion.urgency === NotificationUrgency.Critical
        ? paleta.critical
        : Qt.alpha(paleta.accent, 0.35)

    Column {
        id: columna

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 12
        spacing: 4

        Text {
            width: parent.width
            text: raiz.notificacion.summary
            color: paleta.foreground
            font.family: paleta.familia
            font.pixelSize: paleta.tamanoTexto
            font.bold: true
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            text: raiz.notificacion.body
            color: paleta.muted
            font.family: paleta.familia
            font.pixelSize: paleta.tamanoTexto
            wrapMode: Text.Wrap
            maximumLineCount: 5
            elide: Text.ElideRight
            visible: text.length > 0
        }

        Text {
            width: parent.width
            text: raiz.notificacion.appName
            color: paleta.muted
            font.family: paleta.familia
            font.pixelSize: 11
            elide: Text.ElideRight
            visible: text.length > 0
        }
    }

    Timer {
        interval: raiz.notificacion.expireTimeout > 0 ? raiz.notificacion.expireTimeout : 5000
        running: true
        triggeredOnStart: false

        onTriggered: {
            // Untrack first: expire() destroys the object synchronously,
            // so touching it afterwards logs an error.
            raiz.notificacion.tracked = false;
            raiz.notificacion.expire();
        }
    }
}
