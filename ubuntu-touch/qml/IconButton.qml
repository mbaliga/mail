import QtQuick 2.12
import QtQuick.Controls 2.12

// 48 units square whatever the icon's size: what a thumb needs.
AbstractButton {
    id: b
    property string icon_
    property string tint: "#ffffff"
    property string label
    implicitWidth: 48; implicitHeight: 48
    Accessible.name: label
    Accessible.role: Accessible.Button
    opacity: !enabled ? 0.3 : pressed ? 0.5 : 1
    contentItem: Item {
        Icon { anchors.centerIn: parent; name: b.icon_; tint: b.tint; size: 24 }
    }
    ToolTip.visible: hovered && label !== ""
    ToolTip.text: label
    ToolTip.delay: 800
}
