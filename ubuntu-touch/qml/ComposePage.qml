import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

Page {
    id: page
    property var app
    property var draft
    property var files: []
    property bool more: false
    property bool busy: false
    property bool finished: false
    property string error: ""
    readonly property string kind: draft ? draft.kind : "new"
    title: kind === "forward" ? "Forward" : kind === "new" ? "New message" : "Reply"
    subtitle: { var a = app && draft ? app.accounts.filter(function (x) { return x.id === draft.account })[0] : null; return a && app.accounts.length > 1 ? a.email : "" }
    onBack: { keep(); app.back() }

    Component.onCompleted: {
        to.text = draft.to; cc.text = draft.cc; bcc.text = draft.bcc; subject.text = draft.subject; body.text = draft.text
        to.cursorPosition = 0; cc.cursorPosition = 0; bcc.cursorPosition = 0; subject.cursorPosition = 0
        files = draft.files || []
        more = draft.cc !== "" || draft.bcc !== ""
        if (draft.to) { body.forceActiveFocus(); body.cursorPosition = 0 } else to.forceActiveFocus()
        if (draft.carry) carry()
    }
    function now() { return Object.assign({}, draft, { to: to.text, cc: cc.text, bcc: bcc.text, subject: subject.text, text: body.text }) }
    function changed() { return to.text !== draft.to || cc.text !== draft.cc || bcc.text !== draft.bcc || subject.text !== draft.subject || body.text !== draft.text }
    // Kept only if something was written, or if it was a draft already.
    function keep() {
        if (finished || (!changed() && !draft.id)) return
        var r = app.backend.call("save_draft", now())
        if (r.ok) app.said("Draft saved")
    }
    // The files of a forwarded message come down now, so that it can be sent offline later.
    function carry() {
        busy = true
        var r = app.backend.call("save_draft", now())
        if (!r.ok) { busy = false; error = r.error; return }
        draft = Object.assign({}, draft, { id: r.id, carry: false })
        app.backend.request("carry", { draft: r.id, source: draft.source }, function (c) {
            busy = false
            var o = app.backend.call("outgoing", {}).items.filter(function (x) { return x.id === draft.id })[0]
            files = o ? o.files : []
            if (!c.ok) error = "Couldn\u2019t fetch the attached files. " + c.error
            else if (c.missing > 0) error = "Couldn\u2019t fetch " + c.missing + (c.missing === 1 ? " file. It is" : " files. They are") + " not in this message."
        })
    }
    function send() {
        error = ""
        var o = now()
        o.hold = 10
        o.tz = Theme.zone()
        var r = app.backend.call("send", o)
        if (!r.ok) { error = r.error; return }
        finished = true
        app.back()
        app.sending(r.id, o.hold)
    }
    Flickable {
        id: f
        anchors { left: parent.left; right: parent.right; top: parent.top; bottom: foot.top }
        contentHeight: col.height
        clip: true
        Column {
            id: col
            x: Theme.gutter
            width: f.width - 2 * Theme.gutter
            topPadding: 8
            Item {
                width: parent.width; height: to.height
                LineField { id: to; objectName: "to"; width: parent.width; rightPadding: page.more ? 0 : 60; placeholderText: "To"; inputMethodHints: Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText }
                TextAction { visible: !page.more; anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: "Cc"; ink: Theme.navy; onClicked: page.more = true }
            }
            LineField { id: cc; objectName: "cc"; visible: page.more; width: parent.width; placeholderText: "Cc"; inputMethodHints: to.inputMethodHints }
            LineField { id: bcc; objectName: "bcc"; visible: page.more; width: parent.width; placeholderText: "Bcc"; inputMethodHints: to.inputMethodHints }
            LineField { id: subject; objectName: "subject"; width: parent.width; placeholderText: "Subject" }
            Repeater {
                model: page.files
                Item {
                    width: col.width; height: 44
                    Icon { id: clip_; name: "paperclip"; tint: "#1f3354"; size: 18; anchors.verticalCenter: parent.verticalCenter }
                    T { anchors { left: clip_.right; leftMargin: 10; right: off.left; verticalCenter: parent.verticalCenter } elide: Text.ElideMiddle; font.pixelSize: 15; text: modelData.name + "  " + Theme.size(modelData.size) }
                    IconButton { id: off; anchors { right: parent.right; rightMargin: -12; verticalCenter: parent.verticalCenter } icon_: "close"; tint: "#707070"; label: "Remove " + modelData.name; onClicked: { page.app.backend.call("detach", { id: modelData.id }); page.files = page.files.filter(function (x) { return x.id !== modelData.id }) } }
                }
            }
            T { objectName: "error"; visible: page.error !== ""; width: parent.width; topPadding: 10; wrapMode: Text.Wrap; font.pixelSize: 15; color: Theme.danger; text: page.error }
            TextArea {
                id: body
                objectName: "text"
                width: parent.width
                height: Math.max(implicitHeight, f.height - y)
                leftPadding: 0; rightPadding: 0; topPadding: 16
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                font.family: Theme.family
                font.pixelSize: 17
                color: Theme.sheetInk
                selectByMouse: true
                background: null
                onCursorRectangleChanged: { var y = body.y + cursorRectangle.y; if (y + cursorRectangle.height > f.contentY + f.height) f.contentY = y + cursorRectangle.height - f.height; else if (activeFocus && y < f.contentY) f.contentY = y }
            }
        }
    }
    Footer {
        id: foot
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        primary: page.busy ? "Fetching files" : "Send"
        secondary: "Discard"
        ready: !page.busy && (to.text + cc.text + bcc.text).trim() !== ""
        onAccepted: page.send()
        onOther: { page.finished = true; if (page.draft.id) page.app.backend.call("discard", { id: page.draft.id }); page.app.back(); page.app.said("Discarded") }
    }
}
