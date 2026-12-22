import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// The list every page shares. `filter` says what is in it; `refresh` reads it again and keeps the place.
ListView {
    id: list
    property var app
    property var filter: ({})
    property string role: "inbox"
    property int total: 0
    property int unread: 0
    property bool loaded: false
    property bool pulling: false
    signal pulled()
    signal reachedEnd()

    clip: true
    property var rows: []
    model: rows
    ScrollBar.vertical: ScrollBar { }

    // Someone at the top stays at the top when what is above the rows grows, as it does when something went wrong.
    property bool atTop: true
    onMovementEnded: atTop = contentY <= originY + 4
    onMovementStarted: atTop = false
    onOriginYChanged: if (atTop && !moving) contentY = originY

    function refresh() {
        if (!app) return
        var f = Object.assign({}, filter)
        f.limit = Math.max(60, rows.length)
        var r = app.backend.call("list", f)
        if (!r.ok) return
        total = r.total
        unread = r.unread
        put(r.rows)
        loaded = true
    }
    // A new list where the old one was, so nothing jumps under a finger.
    function put(next) {
        if (JSON.stringify(next) === JSON.stringify(rows)) return
        var y = contentY
        rows = next
        if (atTop) positionViewAtBeginning()
        else if (rows.length > 0) contentY = Math.min(y, Math.max(originY, originY + contentHeight - height))
    }
    function more() {
        if (rows.length >= total) { reachedEnd(); return }
        var f = Object.assign({}, filter)
        f.limit = 60
        f.offset = rows.length
        var r = app.backend.call("list", f)
        if (r.ok) put(rows.concat(r.rows))
    }
    onFilterChanged: { rows = []; loaded = false; refresh() }
    onAppChanged: refresh()
    onAtYEndChanged: if (atYEnd && loaded && rows.length > 0 && contentHeight > height) more()
    onDraggingChanged: { if (dragging) pulling = false; else if (pulling) { pulling = false; pulled() } }
    onContentYChanged: if (dragging && contentY < originY - 70) pulling = true

    delegate: MessageRow {
        width: list.width
        m: modelData
        archived: list.role === "archive" || list.role === "all" || list.role === "trash" || list.role === "junk"
        onClicked: list.app.openMessage(modelData)
        onAct: list.app.act([modelData.id], action)
    }
}
