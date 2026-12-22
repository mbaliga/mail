import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

SwipeDelegate {
    id: row
    property var m
    property bool archived: false      // where it is, archiving means nothing: swiping brings it back
    signal act(string action)
    height: 88
    padding: 0
    Accessible.name: (m.seen ? "" : "Unread. ") + (m.starred ? "Starred. " : "") + m.who + ". " + m.subject
    background: Rectangle { color: row.pressed ? Theme.raised : Theme.sheet }

    swipe.transition: Transition { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    swipe.left: Rectangle {
        width: parent.width; height: parent.height; color: Theme.navy
        Row { anchors { left: parent.left; leftMargin: 24; verticalCenter: parent.verticalCenter } spacing: 10
            Icon { name: row.archived ? "inbox" : "archive"; tint: "#ffffff"; size: 22 }
            T { text: row.archived ? "Inbox" : "Archive"; color: "white"; font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter } }
    }
    swipe.right: Rectangle {
        width: parent.width; height: parent.height; color: Theme.danger
        Row { anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter } spacing: 10
            T { text: "Delete"; color: "white"; font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
            Icon { name: "trash"; tint: "#ffffff"; size: 22 } }
    }
    swipe.onCompleted: { row.act(swipe.position > 0 ? (row.archived ? "inbox" : "archive") : "trash"); swipe.close() }

    contentItem: Item {
        Monogram { id: face; who: row.m.who; anchors { left: parent.left; leftMargin: Theme.gutter; verticalCenter: parent.verticalCenter } }
        Column {
            anchors { left: face.right; leftMargin: 14; right: parent.right; rightMargin: Theme.gutter; verticalCenter: parent.verticalCenter }
            spacing: 2
            Item {
                width: parent.width; height: who.height
                T { id: who; anchors { left: parent.left; right: marks.left; rightMargin: 8 } elide: Text.ElideRight; text: row.m.who; color: row.m.seen ? Theme.sheetInkRead : Theme.sheetInk; font.family: row.m.seen ? Theme.family : Theme.bold.name }
                Row {
                    id: marks
                    anchors { right: parent.right; verticalCenter: who.verticalCenter }
                    spacing: 6
                    Icon { visible: row.m.starred; name: "starFilled"; tint: "#000000"; size: 13; anchors.verticalCenter: parent.verticalCenter }
                    Icon { visible: row.m.files > 0; name: "paperclip"; tint: "#707070"; size: 13; anchors.verticalCenter: parent.verticalCenter }
                    T { text: Theme.shortWhen(row.m.date); font.pixelSize: 13; color: Theme.sheetInkDim }
                }
            }
            T { width: parent.width; elide: Text.ElideRight; text: row.m.subject || "(no subject)"; color: row.m.seen ? Theme.sheetInkRead : Theme.sheetInk }
            T { width: parent.width; elide: Text.ElideRight; font.pixelSize: 13; color: Theme.sheetInkDim; text: row.m.code ? "Code " + row.m.code : row.m.preview }
        }
        Rectangle { anchors { left: parent.left; right: parent.right; leftMargin: Theme.gutter; rightMargin: Theme.gutter; bottom: parent.bottom } height: 1; color: Theme.hairline }
    }
}
