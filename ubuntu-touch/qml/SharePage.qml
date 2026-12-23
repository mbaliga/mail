import QtQuick 2.12
import Lomiri.Components 1.3 as Lomiri
import Lomiri.Content 1.3
import "."

// Hands a saved file to an app the person picks. Lomiri's own picker: there is no other way out of confinement.
Page {
    id: page
    property var app
    property string path
    title: "Open with"
    onBack: app.back()
    property var transfer
    Component { id: item; ContentItem { } }
    ContentPeerPicker {
        anchors.fill: parent
        showTitle: false
        contentType: ContentType.All
        handler: ContentHandler.Destination
        onPeerSelected: {
            page.transfer = peer.request()
            page.transfer.items = [item.createObject(page, { url: "file://" + page.path })]
            page.transfer.state = ContentTransfer.Charged
            page.app.back()
        }
        onCancelPressed: page.app.back()
    }
}
