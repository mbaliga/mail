import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

Page {
    id: page
    property var app
    title: "Folders"
    onBack: app.back()
    readonly property var icons: ({ inbox: "inbox", sent: "sent", drafts: "drafts", archive: "archive", trash: "trash", all: "all", flagged: "star", junk: "alert", important: "important" })
    Flickable {
        id: f
        anchors.fill: parent
        contentHeight: col.height + 32
        clip: true
        Column {
            id: col
            width: f.width
            topPadding: 12
            PlaceRow { visible: !!page.app && page.app.drafts + page.app.waiting + page.app.failed > 0; name: "Drafts and unsent"; icon_: "outbox"; onClicked: page.app.open("OutgoingPage.qml", {}) }
            Repeater {
                model: page.app ? page.app.accounts : []
                Column {
                    width: col.width
                    T { leftPadding: Theme.gutter; topPadding: 24; bottomPadding: 8; text: modelData.email; font.pixelSize: 13; color: Theme.sheetInkDim }
                    Repeater {
                        model: modelData.folders
                        PlaceRow { name: modelData.name; icon_: page.icons[modelData.role] || "folder"; onClicked: page.app.open("FolderPage.qml", { folder: modelData }) }
                    }
                }
            }
        }
    }
}
