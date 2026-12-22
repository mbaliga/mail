import QtQuick 2.12

// An interface icon in any colour (cpp/icons.h draws it), or a provider's mark in its own when `tint` is "".
Image {
    property string name
    property string tint: "#000000"
    property int size: 24
    width: size; height: size
    sourceSize: Qt.size(size, size)
    fillMode: Image.PreserveAspectFit
    source: name ? "image://icon/" + name + (tint ? "/" + String(tint).replace("#", "") : "") : ""
}
