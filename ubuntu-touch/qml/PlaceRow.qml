import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

AbstractButton {
    id: r
    property string name
    property string detail
    property string icon_
    width: parent ? parent.width : 0
    height: detail ? 68 : 56
    Accessible.name: name
    background: Rectangle { color: r.pressed ? Theme.raised : Theme.sheet }
    contentItem: Item {
        Icon { id: i; visible: r.icon_ !== ""; name: r.icon_; tint: "#1f3354"; size: 22; anchors { left: parent.left; leftMargin: Theme.gutter; verticalCenter: parent.verticalCenter } }
        Column {
            anchors { left: i.visible ? i.right : parent.left; leftMargin: i.visible ? 16 : Theme.gutter; right: parent.right; rightMargin: Theme.gutter; verticalCenter: parent.verticalCenter }
            T { width: parent.width; elide: Text.ElideRight; text: r.name; font.pixelSize: 18 }
            T { visible: r.detail !== ""; width: parent.width; elide: Text.ElideRight; text: r.detail; font.pixelSize: 13; color: Theme.sheetInkDim }
        }
    }
}
