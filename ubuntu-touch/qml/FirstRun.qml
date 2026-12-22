import QtQuick 2.12
import "."

Rectangle {
    id: page
    signal add()
    color: Theme.sheet
    readonly property real px: Math.min(width, 520) * 0.124
    Column {
        anchors { left: parent.left; leftMargin: page.width * 0.12; bottom: parent.bottom; bottomMargin: 48 }
        T { text: "You\u2019re not\nset up yet.\n\nGet\nstarted by"; color: Theme.navy; font.pixelSize: page.px; lineHeight: 1.15 }
        TextAction { objectName: "addAccount"; padding: 0; text: "adding an\naccount."; underline: true; px: page.px; onClicked: page.add() }
    }
}
