import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

TextField {
    id: f
    font.family: Theme.family
    font.pixelSize: 18
    color: Theme.sheetInk
    placeholderTextColor: Theme.sheetInkDim
    leftPadding: 0; rightPadding: 0; topPadding: 12; bottomPadding: 12
    selectByMouse: true
    background: Rectangle {
        color: "transparent"
        Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: f.activeFocus ? 2 : 1; color: f.activeFocus ? Theme.navy : Theme.line }
    }
}
