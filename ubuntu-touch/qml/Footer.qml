import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// The page's one action at the foot: a text link on the left, the square navy button on the right.
Item {
    id: f
    property string primary
    property string secondary
    property bool ready: true
    signal accepted()
    signal other()
    height: 58 + 40
    TextAction {
        anchors { left: parent.left; leftMargin: Theme.gutter + 8; right: go.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
        visible: f.secondary !== ""
        objectName: "secondary"
        text: f.secondary
        ink: Theme.navy
        onClicked: f.other()
    }
    AbstractButton {
        id: go
        objectName: "primary"
        anchors { right: parent.right; rightMargin: Theme.gutter + 8; verticalCenter: parent.verticalCenter }
        width: Math.min(220, Math.max(148, parent.width * 0.42)); height: 58
        enabled: f.ready
        text: f.primary
        Accessible.name: text
        background: Rectangle { color: Theme.navy; opacity: go.enabled ? (go.pressed ? 0.8 : 1) : 0.3 }
        contentItem: T { text: go.text; color: "white"; elide: Text.ElideRight; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
        onClicked: f.accepted()
    }
}
