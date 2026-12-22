import QtQuick 2.12
import "."

Rectangle {
    property string who
    width: 40; height: 40; radius: 20
    color: Theme.raised
    T {
        anchors.centerIn: parent
        font.pixelSize: 17
        font.family: Theme.medium.name
        color: Theme.navy
        text: { var m = who.match(/[^\s"'<(\[]/); return m ? m[0].toUpperCase() : "?" }
    }
}
