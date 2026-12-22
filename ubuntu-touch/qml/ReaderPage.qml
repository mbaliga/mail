import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

Page {
    id: page
    property var app
    property int messageId
    property var m: ({ to: [], cc: [], attachments: [], subject: "", who: "" })
    property bool pictures: false
    property bool details: false
    property bool fetching: false
    property string error: ""
    readonly property bool putAway: ["archive", "all", "trash", "junk"].indexOf(m.role) >= 0
    title: m.subject || "(no subject)"
    onBack: app.back()
    actions: IconButton { icon_: "mail"; label: "Mark unread"; objectName: "unread"; onClicked: { page.app.act([page.messageId], "unread"); page.app.back() } }

    function load() {
        var r = app.backend.call("message", { id: messageId, pictures: pictures })
        if (!r.ok) { error = r.error; return }
        m = r
        show.active = true
        if (show.item) { if ("text" in show.item) show.item.text = r.text; show.item.page = r.page }
        if (r.incomplete && !fetching) {
            fetching = true
            error = ""
            app.backend.request("complete", { id: messageId }, function (c) {
                if (c.ok) { load(); fetching = false }
                else { fetching = false; error = c.error }
            })
        }
    }
    function names(list) { return list.map(function (p) { return p.name ? p.name + " <" + p.address + ">" : p.address }).join(", ") }
    function away(action) { app.act([messageId], action); app.back() }
    Component.onCompleted: { load(); if (m.id && !m.seen) app.quietly([messageId], "read") }

    Column {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: Theme.gutter; rightMargin: Theme.gutter; topMargin: 16 }
        spacing: 10
        AbstractButton {
            width: parent.width; height: Math.max(40, people.height)
            Accessible.name: "Details"
            onClicked: page.details = !page.details
            Monogram { id: face; who: page.m.who }
            Column {
                id: people
                anchors { left: face.right; leftMargin: 12; right: parent.right; verticalCenter: page.details ? undefined : face.verticalCenter }
                T { width: parent.width; elide: Text.ElideRight; text: page.m.who; font.family: Theme.medium.name; font.pixelSize: 17 }
                T { visible: page.details && !!page.m.address; width: parent.width; wrapMode: Text.WrapAnywhere; font.pixelSize: 13; color: Theme.sheetInkDim; text: page.m.address || "" }
                T { visible: page.details; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Theme.sheetInkDim; text: "To " + page.names(page.m.to) }
                T { visible: page.details && page.m.cc.length > 0; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Theme.sheetInkDim; text: "Cc " + page.names(page.m.cc) }
                T { font.pixelSize: 13; color: Theme.sheetInkDim; text: Theme.fullWhen(page.m.date) }
            }
        }
        TextAction { visible: !!page.m.code; text: "Copy code " + page.m.code; onClicked: { page.app.backend.copy(page.m.code); page.app.say("Copied") } }
        TextAction { objectName: "pictures"; visible: page.m.blocked > 0; px: 15; text: (page.m.blocked === 1 ? "1 picture is" : page.m.blocked + " pictures are") + " waiting. Load"; onClicked: { page.pictures = true; page.load() } }
        T { visible: page.error !== ""; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 15; color: Theme.danger; text: page.error }
        T { visible: page.fetching && !page.m.text; text: "Fetching"; font.pixelSize: 15; color: Theme.sheetInkDim }
        Repeater {
            model: page.m.attachments
            AbstractButton {
                width: head.width; height: 40
                Accessible.name: "Open " + modelData.name
                onClicked: page.app.handFile(page.messageId, modelData)
                contentItem: Row {
                    spacing: 10
                    Icon { name: "paperclip"; tint: "#1f3354"; size: 18; anchors.verticalCenter: parent.verticalCenter }
                    T { width: Math.min(implicitWidth, head.width - 110); elide: Text.ElideMiddle; text: modelData.name; color: Theme.navy; anchors.verticalCenter: parent.verticalCenter }
                    T { text: Theme.size(modelData.size); font.pixelSize: 13; color: Theme.sheetInkDim; anchors.verticalCenter: parent.verticalCenter }
                }
            }
        }
        Rectangle { width: parent.width; height: 1; color: Theme.hairline }
    }
    Loader {
        id: show
        objectName: "body"
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: tools.top; leftMargin: Theme.gutter; rightMargin: Theme.gutter; topMargin: 12 }
        active: false
        source: page.app && page.app.webView ? "MailView.qml" : "PlainView.qml"
        onStatusChanged: if (status === Loader.Error) source = "PlainView.qml"
        onLoaded: { if ("text" in item) item.text = page.m.text || ""; item.page = page.m.page || "" }
        Connections { target: show.item; ignoreUnknownSignals: true; onLink: page.app.openLink(url) }
    }
    Rectangle {
        id: tools
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 60
        color: Theme.sheet
        Rectangle { width: parent.width; height: 1; color: Theme.hairline }
        Row {
            anchors.centerIn: parent
            spacing: Math.max(0, (Math.min(tools.width, 480) - 6 * 48 - 16) / 5)
            IconButton { icon_: "reply"; tint: "#1f3354"; label: "Reply"; objectName: "reply"; onClicked: page.app.write("reply", page.m) }
            IconButton { icon_: "replyAll"; tint: "#1f3354"; label: "Reply to all"; objectName: "replyAll"; onClicked: page.app.write("replyAll", page.m) }
            IconButton { icon_: "forward"; tint: "#1f3354"; label: "Forward"; objectName: "forward"; onClicked: page.app.write("forward", page.m) }
            IconButton { icon_: page.m.starred ? "starFilled" : "star"; tint: "#1f3354"; label: page.m.starred ? "Unstar" : "Star"; objectName: "star"; onClicked: { page.app.act([page.messageId], page.m.starred ? "unstar" : "star"); page.load() } }
            IconButton { icon_: page.putAway ? "inbox" : "archive"; tint: "#1f3354"; label: page.putAway ? "Move to Inbox" : "Archive"; objectName: "archive"; onClicked: page.away(page.putAway ? "inbox" : "archive") }
            IconButton { icon_: "trash"; tint: "#1f3354"; label: page.m.role === "trash" ? "Delete forever" : "Delete"; objectName: "trash"; onClicked: page.away("trash") }
        }
    }
}
