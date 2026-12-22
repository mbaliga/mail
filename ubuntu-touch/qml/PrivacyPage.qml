import QtQuick 2.12
import "."

Page {
    id: page
    property var app
    title: "Privacy policy"
    onBack: app.back()
    Flickable {
        id: f
        anchors.fill: parent
        contentHeight: t.height + 48
        clip: true
        T { id: t; x: Theme.gutter; y: 20; width: f.width - 2 * x; wrapMode: Text.Wrap; font.pixelSize: 15; lineHeight: 1.3; text: page.app ? page.app.backend.policy : "" }
    }
}
