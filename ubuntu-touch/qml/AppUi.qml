import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// What the pages share: the accounts, going from page to page, acting with undo, and talking to the servers.
// `backend` is cpp/mailbackend.h, or a stand-in with the same call/request.
Item {
    id: app
    property var backend
    property bool webView: true
    property var providers: []
    property var accounts: []
    property int drafts: 0
    property int waiting: 0
    property int failed: 0
    property int talking: 0
    readonly property bool syncing: talking > 0
    property string problem: ""
    property real checked: 0
    property int tick: 0
    property string statusLine: { tick; return syncing ? "Checking for mail" : problem ? problem : checked ? "Checked " + ago(checked) : "Check for mail" }
    property alias stack: stack
    property int undoToken: 0
    property int undoSend: 0

    function ago(t) {
        var s = Date.now() / 1000 - t
        return s < 60 ? "just now" : s < 3600 ? Math.floor(s / 60) + " min ago" : "at " + Qt.formatTime(new Date(t * 1000), "HH:mm")
    }
    function accountName(a) { return a.provider === "custom" ? a.label : a.label }

    onBackendChanged: start()
    function start() {
        if (!backend) return
        providers = backend.call("providers", {}).providers || []
        reload()
        stack.clear()
        if (accounts.length === 0) stack.push(firstRun)
        else { stack.push(home); sync() }
    }
    function reload() {
        var s = backend.call("state", {})
        if (!s.ok) { problem = s.error; return }
        accounts = s.accounts
        drafts = s.drafts; waiting = s.waiting; failed = s.failed
        var t = 0, e = ""
        accounts.forEach(function (a) { if (!t || a.lastSync < t) t = a.lastSync; if (a.error && !e) e = accounts.length > 1 ? a.email + ": " + a.error : a.error })
        checked = t
        problem = e
    }
    function refresh() {
        reload()
        for (var i = 0; i < stack.depth; i++) { var p = stack.get(i, StackView.DontLoad); if (p && p.refresh) p.refresh() }
    }

    // ---- pages ----
    Component { id: firstRun; FirstRun { onAdd: app.open("SetupPage.qml", {}) } }
    Component { id: home; HomePage { app: app_ } }
    readonly property var app_: app
    function open(page, props) {
        var p = Object.assign({ app: app }, props)
        var it = stack.push(Qt.resolvedUrl(page), p)
        if (it && it.done) it.done.connect(back)
        return it
    }
    function back() { if (stack.depth > 1) stack.pop(); refresh() }
    function signedIn(id) {
        reload()
        stack.clear()
        stack.push(home)
        sync()
    }
    function signInAgain(a) {
        var p = open("SetupPage.qml", {})
        p.begin(a)
    }
    function removeAccount(id) {
        backend.request("remove_account", { account: id }, function (r) {
            if (!r.ok) { said(r.error); return }
            reload()
            stack.clear()
            stack.push(accounts.length ? home : firstRun)
            said("Account removed")
        })
    }
    function openMessage(m) { open("ReaderPage.qml", { messageId: m.id }) }
    function openLink(url) {
        if (/^mailto:/i.test(url)) {
            var f = backend.call("mailto", { url: url }).fields
            if (!f || accounts.length === 0) return
            var d = backend.call("draft", { kind: "new", tz: Theme.zone() })
            if (!d.ok) return
            edit(Object.assign(d, { to: f.to || "", cc: f.cc || "", bcc: f.bcc || "", subject: f.subject || "", text: f.body || "" }))
        } else if (/^(https?|tel):/i.test(url)) Qt.openUrlExternally(url)
    }

    // ---- writing ----
    function write(kind, m, account) {
        var d = backend.call("draft", { kind: kind, source: m ? m.id : null, account: account || null, tz: Theme.zone(m ? m.date : 0) })
        if (!d.ok) { said(d.error); return }
        d.carry = kind === "forward" && m.attachments.length > 0
        edit(d)
    }
    function edit(d) { open("ComposePage.qml", { draft: d }) }
    function sending(id, hold) {
        undoSend = id
        undoToken = 0
        bar.show("Sending", hold * 1000)
        wake(hold)
        refresh()
    }

    // ---- acting ----
    function act(ids, action) {
        var r = backend.call("act", { ids: ids, action: action })
        if (!r.ok) { said(r.error); return }
        if (r.count === 0) return
        undoToken = r.token
        undoSend = 0
        bar.show(r.label, r.seconds * 1000)
        wake(r.seconds)
        refresh()
    }
    function quietly(ids, action) { var r = backend.call("act", { ids: ids, action: action }); if (r.ok && r.count) wake(r.seconds) }
    function undo() {
        if (undoSend) {
            var r = backend.call("recall", { id: undoSend })
            if (r.ok && r.draft) edit(r.draft)
            else said("It has already gone")
        } else if (undoToken) {
            backend.call("undo", { token: undoToken })
            wake(0)
        }
        undoSend = 0; undoToken = 0
        bar.hide()
        refresh()
    }
    function say(text) { said(text) }
    function said(text) { undoSend = 0; undoToken = 0; bar.show(text, 3500) }

    // What was done is told to the server once undo has passed. One timer, always set for the next thing due.
    function wake(seconds) { var ms = seconds * 1000 + 400; if (!flushTimer.running || flushTimer.interval > ms) { flushTimer.interval = ms; flushTimer.restart() } }
    Timer {
        id: flushTimer
        onTriggered: app.backend.request("flush", {}, function (r) {
            if (r.next) app.wake(r.next)
            if (r.error && r.kind === "sending") app.said(r.error)
            app.refresh()
        })
    }

    // ---- servers ----
    function sync() {
        accounts.forEach(function (a) { talk("sync", { account: a.id }) })
    }
    function talk(method, args) {
        talking++
        backend.request(method, args, function (r) { talking--; refresh() })
    }
    function syncFolder(f) { talk("sync", { account: f.account, mailbox: f.id }) }
    function olderIn(id) {
        var f
        accounts.forEach(function (a) { a.folders.forEach(function (x) { if (x.id === id) f = x }) })
        if (f && !f.complete && !syncing) talk("older", { mailbox: id })
    }
    function older(role, account) {
        accounts.forEach(function (a) { if (!account || a.id === account) a.folders.forEach(function (x) { if (x.role === role) olderIn(x.id) }) })
    }
    function searchServers(words, done) {
        var left = accounts.length, added = 0, error = ""
        accounts.forEach(function (a) {
            backend.request("search_server", { account: a.id, query: words }, function (r) {
                if (r.ok) added += r.added; else error = r.error
                if (--left === 0) done(added, error)
            })
        })
    }
    function handFile(id, file) {
        said("Fetching " + file.name)
        backend.request("save_file", { id: id, part: file.part, dir: backend.cacheDir }, function (r) {
            if (!r.ok) { said(r.error); return }
            bar.hide()
            var page = Qt.createComponent(Qt.resolvedUrl("SharePage.qml"))
            if (page.status === Component.Ready) stack.push(page, { app: app, path: r.path })
            else said("There is no app here to open it with")
        })
    }
    Timer { interval: 180000; repeat: true; running: Qt.application.state === Qt.ApplicationActive && app.accounts.length > 0; onTriggered: app.sync() }
    Timer { interval: 20000; repeat: true; running: true; onTriggered: app.tick++ }
    Connections { target: Qt.application; onStateChanged: if (Qt.application.state === Qt.ApplicationActive && app.accounts.length > 0 && Date.now() / 1000 - app.checked > 60 && !app.syncing) app.sync() }

    StackView {
        id: stack
        anchors { fill: parent; bottomMargin: app.keyboard }
        focus: true
        Keys.onEscapePressed: if (depth > 1) { if (currentItem.back) currentItem.back(); else app.back() }
        pushEnter: Transition { NumberAnimation { property: "x"; from: stack.width * 0.3; to: 0; duration: 180; easing.type: Easing.OutCubic } NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        pushExit: Transition { PauseAnimation { duration: 180 } }
        popEnter: Transition { PauseAnimation { duration: 1 } }
        popExit: Transition { NumberAnimation { property: "x"; from: 0; to: stack.width * 0.3; duration: 160; easing.type: Easing.InCubic } NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 160 } }
    }
    property real keyboard: 0

    Rectangle {
        id: bar
        objectName: "bar"
        property bool up: false
        function show(text, ms) { words.text = text; up = true; hideTimer.interval = ms; hideTimer.restart() }
        function hide() { up = false; hideTimer.stop() }
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 76 + app.keyboard }
        width: Math.min(parent.width - 2 * Theme.gutter, 480); height: Math.max(52, words.height + 24)
        color: Theme.navy
        opacity: up ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
        T { id: words; objectName: "barText"; anchors { left: parent.left; leftMargin: 20; right: undoButton.visible ? undoButton.left : parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } wrapMode: Text.Wrap; color: "white" }
        TextAction { id: undoButton; objectName: "undo"; visible: app.undoToken > 0 || app.undoSend > 0; anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter } text: "Undo"; ink: "#b9c4ff"; onClicked: app.undo() }
        Timer { id: hideTimer; onTriggered: { bar.up = false; app.undoToken = 0; app.undoSend = 0 } }
    }
}
