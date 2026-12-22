import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

Page {
    id: page
    property var app
    property var items: []
    title: "Drafts and unsent"
    onBack: app.back()
    function refresh() { var r = app.backend.call("outgoing", {}); if (r.ok) items = r.items }
    Component.onCompleted: refresh()
    function open(o) {
        if (o.state === "sending") return
        if (o.state === "draft") { app.edit(o); return }
        var r = app.backend.call("recall", { id: o.id })
        if (r.ok && r.draft) app.edit(r.draft)
    }
    ListView {
        id: list
        anchors.fill: parent
        clip: true
        model: page.items
        delegate: PlaceRow {
            width: list.width
            height: Math.max(68, why.height + 60)
            name: modelData.subject || modelData.to || "(no subject)"
            detail: modelData.state === "draft" ? "Draft" + (modelData.to ? " to " + modelData.to : "") : modelData.state === "failed" ? "Not sent" : modelData.state === "sending" ? "Sending" : modelData.error ? "Waiting to try again" : "Waiting to go"
            onClicked: page.open(modelData)
            T { id: why; visible: text !== ""; height: visible ? implicitHeight : 0; anchors { left: parent.left; right: parent.right; margins: Theme.gutter; bottom: parent.bottom; bottomMargin: 10 } wrapMode: Text.Wrap; font.pixelSize: 13; color: Theme.danger; text: modelData.error || "" }
        }
        T { visible: list.count === 0; anchors.centerIn: parent; font.pixelSize: 26; color: Theme.navy; text: "Nothing here." }
    }
}
