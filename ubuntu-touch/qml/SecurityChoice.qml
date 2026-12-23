import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// TLS from the first byte, or STARTTLS. There is no third choice.
Row {
    id: r
    property bool on: true
    signal chosen()
    spacing: 8
    Repeater {
        model: [{ t: "TLS", v: true }, { t: "STARTTLS", v: false }]
        AbstractButton {
            height: 44; width: label.implicitWidth + 28
            text: modelData.t
            onClicked: { r.on = modelData.v; r.chosen() }
            background: Rectangle { color: r.on === modelData.v ? Theme.navy : Theme.raised }
            contentItem: T { id: label; text: modelData.t; font.pixelSize: 14; color: r.on === modelData.v ? "white" : Theme.navy; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
        }
    }
}
