import QtQuick 2.12
import "."

Page {
    id: page
    property var app
    property var folder
    title: folder.name
    subtitle: app && app.accounts.length > 1 ? (app.accounts.filter(function (a) { return a.id === folder.account })[0] || {}).email || "" : ""
    onBack: app.back()
    function refresh() { list.refresh() }
    Component.onCompleted: app.syncFolder(folder)
    MailList {
        id: list
        anchors.fill: parent
        app: page.app
        role: page.folder.role
        filter: ({ mailbox: page.folder.id })
        onPulled: page.app.syncFolder(page.folder)
        onReachedEnd: page.app.olderIn(page.folder.id)
        T { visible: list.loaded && list.count === 0; anchors.centerIn: parent; font.pixelSize: 26; color: Theme.navy; text: page.app && page.app.syncing ? "Fetching" : "Nothing here." }
    }
}
