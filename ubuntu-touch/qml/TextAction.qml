import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// A sentence that can be tapped.
AbstractButton {
    id: b
    property color ink: Theme.link
    property int px: 16
    property bool underline: false
    padding: 8
    leftPadding: 0; rightPadding: 0
    opacity: pressed ? 0.5 : enabled ? 1 : 0.4
    Accessible.name: text
    contentItem: T { text: b.text; color: b.ink; font.pixelSize: b.px; font.underline: b.underline; wrapMode: Text.Wrap }
}
