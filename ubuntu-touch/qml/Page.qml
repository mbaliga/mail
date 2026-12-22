import QtQuick 2.12
import QtQuick.Layouts 1.12
import "."

// A black bar with a centred title over the white sheet, as every page of the Android app has.
Rectangle {
    id: page
    property string title
    property string subtitle
    property bool canGoBack: true
    property alias actions: actionRow.data
    property alias leading: leadingRow.data
    default property alias content: sheet.data
    signal back()
    color: Theme.field

    // Only presses that nothing on the page took: this keeps them from reaching the page beneath.
    MouseArea { anchors.fill: parent }

    Item {
        id: bar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 64
        Row {
            id: leadingRow
            anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
            IconButton { visible: page.canGoBack; icon_: "arrowLeft"; label: "Back"; objectName: "back"; onClicked: page.back() }
        }
        Column {
            anchors.centerIn: parent
            width: parent.width - 2 * Math.max(leadingRow.width, actionRow.width) - 32
            T { width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; maximumLineCount: 1; text: page.title; color: Theme.ink; font.pixelSize: page.title.length > 24 ? 17 : 22; font.family: Theme.medium.name }
            T { width: parent.width; visible: text !== ""; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; text: page.subtitle; color: Theme.inkDim; font.pixelSize: 13 }
        }
        Row { id: actionRow; anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter } }
    }
    Rectangle {
        id: sheet
        anchors { left: parent.left; right: parent.right; top: bar.bottom; bottom: parent.bottom }
        color: Theme.sheet
        clip: true
    }
}
