import QtQuick 2.12
import QtQuick.Controls 2.12
import QtQml 2.12
import "."

// "You've got / 3 new mail / on iCloud", and the inbox under it. The count is always about the list below.
Page {
    id: page
    property var app
    property string account: ""     // "" is every inbox
    readonly property var accounts: app ? app.accounts : []
    canGoBack: false
    leading: IconButton { icon_: "menu"; label: "Folders"; objectName: "folders"; onClicked: page.app.open("PlacesPage.qml", {}) }
    actions: [
        IconButton { icon_: "search"; label: "Search"; objectName: "search"; onClicked: page.app.open("SearchPage.qml", {}) },
        IconButton { icon_: "settings"; label: "Settings"; objectName: "settings"; onClicked: page.app.open("SettingsPage.qml", {}) }
    ]
    function refresh() { list.refresh() }
    onAccountsChanged: if (account && !accounts.some(function (a) { return a.id === account })) account = ""

    MailList {
        id: list
        objectName: "inbox"
        anchors.fill: parent
        app: page.app
        filter: ({ account: page.account, role: "inbox" })
        onPulled: page.app.sync()
        onReachedEnd: page.app.older("inbox", page.account)
        footer: Item { width: 1; height: 104 }
        header: Column {
            width: list.width
            leftPadding: Theme.gutter; rightPadding: Theme.gutter; topPadding: 28; bottomPadding: 18
            readonly property real px: Theme.headline(width)
            T { text: "You\u2019ve got"; font.pixelSize: parent.px }
            Row {
                spacing: parent.px * 0.25
                T { objectName: "count"; text: list.unread; color: Theme.count; font.pixelSize: parent.parent.px }
                T { text: "new mail"; font.pixelSize: parent.parent.px }
            }
            AbstractButton {
                id: which
                objectName: "account"
                enabled: page.accounts.length > 1
                contentItem: Row {
                    spacing: 6
                    T {
                        text: { var a = page.accounts.filter(function (x) { return x.id === page.account })[0] || (page.accounts.length === 1 ? page.accounts[0] : null); return a ? "on " + page.app.accountName(a) : "in every inbox" }
                        font.pixelSize: which.parent.px; font.underline: which.enabled; color: Theme.accounts
                        width: Math.min(implicitWidth, list.width - 2 * Theme.gutter - 30); elide: Text.ElideRight
                    }
                    Icon { visible: which.enabled; name: "chevronDown"; tint: "#005475"; size: 18; anchors.verticalCenter: parent.verticalCenter }
                }
                onClicked: menu.open()
                Menu {
                    id: menu
                    y: which.height
                    MenuItem { text: "Every inbox"; onTriggered: page.account = "" }
                    Instantiator {
                        model: page.accounts
                        MenuItem { text: modelData.email; onTriggered: page.account = modelData.id }
                        onObjectAdded: menu.insertItem(index + 1, object)
                        onObjectRemoved: menu.removeItem(object)
                    }
                }
            }
            TextAction {
                objectName: "status"
                topPadding: 14; bottomPadding: 0
                width: list.width - 2 * Theme.gutter
                px: 13
                ink: page.app && page.app.problem ? Theme.danger : Theme.sheetInkDim
                text: page.app ? page.app.statusLine : ""
                onClicked: page.app.sync()
            }
            // Mail that did not go is said here, where it cannot be missed.
            TextAction {
                visible: !!page.app && page.app.failed > 0
                text: page.app && page.app.failed === 1 ? "A message wasn\u2019t sent. See why" : page.app ? page.app.failed + " messages weren\u2019t sent. See why" : ""
                ink: Theme.danger
                px: 15
                onClicked: page.app.open("OutgoingPage.qml", {})
            }
        }
        T {
            visible: list.loaded && list.count === 0
            anchors { left: parent.left; right: parent.right; leftMargin: Theme.gutter; rightMargin: Theme.gutter; verticalCenter: parent.verticalCenter; verticalCenterOffset: 60 }
            wrapMode: Text.Wrap; font.pixelSize: 26; color: Theme.navy
            text: page.app && page.app.syncing ? "Fetching your mail" : "Nothing here."
        }
    }
    AbstractButton {
        id: pen
        objectName: "write"
        anchors { right: parent.right; bottom: parent.bottom; margins: Theme.gutter }
        width: 60; height: 60
        Accessible.name: "Write"
        background: Rectangle { radius: 30; opacity: pen.pressed ? 0.8 : 1; gradient: Gradient { GradientStop { position: 0; color: Theme.fabTop } GradientStop { position: 1; color: Theme.fabBottom } } }
        contentItem: Item { Icon { anchors.centerIn: parent; name: "pencil"; tint: "#ffffff"; size: 24 } }
        onClicked: page.app.write("new", null, page.account)
    }
}
