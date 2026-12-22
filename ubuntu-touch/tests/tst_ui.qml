// The pages against a stand-in for the core with the same two calls. The real core, app and mail server
// together are tests/driver.cpp.
import QtQuick 2.12
import QtTest 1.2
import "../qml"

TestCase {
    id: tc
    name: "AppUi"
    width: 400; height: 760
    when: windowShown
    visible: true

    QtObject {
        id: mock
        property string version: "1"
        property string policy: "policy"
        property string cacheDir: ""
        property var said: []
        property var waiting: []
        property var answers: ({})
        function call(method, args) {
            said = said.concat([[method, args]])
            if (answers[method]) return answers[method](args)
            return { ok: true }
        }
        function request(method, args, done) { waiting = waiting.concat([[method, args, done]]) }
        function answer(method, r) {
            for (var i = 0; i < waiting.length; i++) if (waiting[i][0] === method) { var w = waiting[i]; waiting = waiting.filter(function (x) { return x !== w }); w[2](r); return w[1] }
            fail("nobody asked for " + method + ", only " + waiting.map(function (w) { return w[0] }).join(", "))
        }
        function last(method) { var l = said.filter(function (s) { return s[0] === method }); return l.length ? l[l.length - 1][1] : null }
    }

    Component { id: uiComp; AppUi { width: 400; height: 760; webView: false } }

    readonly property var icloud: ({ id: "icloud", name: "iCloud", domain: "icloud.com", unavailable: null, auth: "appPassword", secretLabel: "App password", steps: ["step one", "step two"], url: "https://example.test/ap",
        imap: { host: "imap.mail.me.com", port: 993, security: "sslTls" }, smtp: { host: "smtp.mail.me.com", port: 587, security: "startTls" } })
    readonly property var outlook: ({ id: "outlook", name: "Outlook.com", domain: "outlook.com", unavailable: "Microsoft lets mail apps in only through its own page.", auth: null, steps: [] })
    property var accounts: []
    property var rows: []

    function row(id, over) { return Object.assign({ id: id, account: "a", who: "Priya", address: "priya@example.test", subject: "Subject " + id, preview: "Preview " + id, date: 1793714709, seen: false, starred: false, files: 0, code: null }, over) }

    function init() {
        mock.said = []; mock.waiting = []
        accounts = []; rows = []
        mock.answers = {
            providers: function () { return { ok: true, providers: [icloud, outlook] } },
            lookup: function (a) { var d = a.email.split("@")[1]; return { ok: true, username: a.email.trim(), provider: d === "icloud.com" ? icloud : d === "outlook.com" ? outlook : null } },
            state: function () { return { ok: true, accounts: accounts, drafts: 0, waiting: 0, failed: 0 } },
            list: function () { return { ok: true, rows: rows, total: rows.length, unread: rows.filter(function (r) { return !r.seen }).length } },
            act: function (a) { return { ok: true, token: 7, label: "Archived", count: a.ids.length, seconds: 6 } },
            message: function (a) { return Object.assign({ ok: true, page: "<html></html>", text: "Body", blocked: 2, incomplete: false, to: [{ address: "me@icloud.com" }], cc: [], attachments: [], role: "inbox" }, rows[0]) },
            draft: function (a) { return { ok: true, id: 0, account: "a", kind: a.kind, to: a.kind === "new" ? "" : "priya@example.test", cc: "", bcc: "", subject: "Re: Subject 1", text: "\n\nOn Tue, Priya wrote:\n> Body", files: [], references: [], tz: 0 } },
            send: function (a) { return a.to.indexOf("@") > 0 ? { ok: true, id: 3 } : { ok: false, error: "\"" + a.to + "\" isn't an email address." } },
            recall: function () { return { ok: true, draft: { id: 3, account: "a", kind: "reply", to: "priya@example.test", cc: "", bcc: "", subject: "s", text: "t", files: [] } } }
        }
    }
    function anAccount() { return { id: "a", email: "me@icloud.com", name: "Me", label: "iCloud", provider: "icloud", canSend: true, lastSync: Date.now() / 1000, error: null, imap: "imap.mail.me.com", smtp: "smtp.mail.me.com",
        folders: [{ id: 1, account: "a", name: "Inbox", role: "inbox", complete: true }, { id: 2, account: "a", name: "Archive", role: "archive", complete: true }] } }
    function make() { return createTemporaryObject(uiComp, tc, { backend: mock }) }

    // Only what can be seen, the page on top first.
    function find(item, name) {
        if (!item.visible) return null
        for (var i = item.children.length - 1; i >= 0; i--) { var r = find(item.children[i], name); if (r) return r }
        return item.objectName === name ? item : null
    }
    function get(ui, name) { var r = null; tryVerify(function () { r = find(ui, name); return r !== null }, 2000, name); return r }
    function current(ui) { tryCompare(ui.stack, "busy", false); return ui.stack.currentItem }

    function test_a_provider_that_cannot_work_says_so_before_a_password() {
        var ui = make()
        get(ui, "addAccount").clicked()
        var page = current(ui)
        verify(!get(ui, "primary").enabled)
        get(ui, "email").text = "me@outlook.com"
        get(ui, "primary").clicked()
        verify(get(ui, "unavailable").text.indexOf("Microsoft") === 0)
        compare(find(ui, "password"), null)
        get(ui, "primary").clicked()
        compare(page.step, 0)
    }

    function test_signing_in() {
        var ui = make()
        get(ui, "addAccount").clicked()
        current(ui)
        get(ui, "email").text = "me@icloud.com"
        get(ui, "name").text = "Me"
        get(ui, "primary").clicked()
        verify(!get(ui, "primary").enabled)
        get(ui, "password").text = "abcd"
        get(ui, "primary").clicked()
        verify(!get(ui, "primary").enabled)
        var a = mock.answer("sign_in", { ok: true, refused: "The server didn't accept that sign-in." })
        compare([a.email, a.password, a.provider, a.auth, a.imap.host, a.smtp.security], ["me@icloud.com", "abcd", "icloud", "appPassword", "imap.mail.me.com", "startTls"])
        compare(get(ui, "error").text, "The server didn't accept that sign-in.")
        compare(ui.stack.currentItem.step, 1)
        get(ui, "primary").clicked()
        accounts = [anAccount()]
        rows = [row(1), row(2, { seen: true })]
        mock.answer("sign_in", { ok: true, account: "a" })
        current(ui)
        compare(get(ui, "count").text, "1")
        compare(get(ui, "inbox").count, 2)
        compare(mock.answer("sync", { ok: true, "new": 0 }).account, "a")
    }

    function test_an_unknown_domain_asks_for_servers_and_offers_only_encrypted_ones() {
        var ui = make()
        get(ui, "addAccount").clicked()
        current(ui)
        get(ui, "email").text = "me@example.org"
        get(ui, "primary").clicked()
        verify(get(ui, "error").text.indexOf("Couldn\u2019t find mail servers for example.org") === 0)
        compare(get(ui, "imapHost").text, "imap.example.org")
        get(ui, "password").text = "x"
        get(ui, "primary").clicked()
        var a = mock.answer("sign_in", { ok: false, error: "no" })
        compare([a.imap.security, a.smtp.security, a.imap.port], ["sslTls", "sslTls", 993])
    }

    function home() {
        accounts = [anAccount()]
        rows = [row(1), row(2)]
        var ui = make()
        current(ui)
        return ui
    }

    function test_reading_archiving_and_undo() {
        var ui = home()
        ui.openMessage(rows[0])
        var page = current(ui)
        compare(mock.last("act"), { ids: [1], action: "read" })
        verify(get(ui, "pictures").text.indexOf("2 pictures are waiting") === 0)
        compare(mock.last("message").pictures, false)
        get(ui, "pictures").clicked()
        compare(mock.last("message").pictures, true)
        get(ui, "archive").clicked()
        compare(mock.last("act"), { ids: [1], action: "archive" })
        current(ui)
        compare(ui.stack.depth, 1)
        compare(get(ui, "barText").text, "Archived")
        get(ui, "undo").clicked()
        compare(mock.last("undo"), { token: 7 })
    }

    function test_writing_undo_send_and_a_wrong_address() {
        var ui = home()
        ui.openMessage(rows[0])
        current(ui)
        get(ui, "reply").clicked()
        current(ui)
        compare(get(ui, "to").text, "priya@example.test")
        get(ui, "to").text = "priya"
        get(ui, "primary").clicked()
        compare(get(ui, "error").text, "\"priya\" isn't an email address.")
        get(ui, "to").text = "priya@example.test"
        get(ui, "text").text = "Yes.\n" + get(ui, "text").text
        get(ui, "primary").clicked()
        var sent = mock.last("send")
        compare([sent.to, sent.hold, sent.text.split("\n")[0]], ["priya@example.test", 10, "Yes."])
        current(ui)
        compare(get(ui, "barText").text, "Sending")
        get(ui, "undo").clicked()
        compare(mock.last("recall"), { id: 3 })
        current(ui)
        compare(get(ui, "text").text, "t")
    }

    function test_leaving_a_message_half_written_keeps_it_and_an_untouched_one_does_not() {
        var ui = home()
        get(ui, "write").clicked()
        current(ui).back()
        current(ui)
        compare(mock.last("save_draft"), null)
        get(ui, "write").clicked()
        current(ui)
        get(ui, "subject").text = "Later"
        ui.stack.currentItem.back()
        compare(mock.last("save_draft").subject, "Later")
    }

    function test_search_and_removal() {
        var ui = home()
        get(ui, "search").clicked()
        current(ui)
        get(ui, "words").text = "lease"
        tryVerify(function () { var l = mock.last("list"); return l && l.query === "lease" }, 2000)
        get(ui, "server").clicked()
        compare(mock.answer("search_server", { ok: true, added: 0 }).query, "lease")
        ui.stack.currentItem.back()
        current(ui)
        get(ui, "settings").clicked()
        var page = current(ui)
        page.asking = "a"
        get(ui, "remove").clicked()
        accounts = []
        mock.answer("remove_account", { ok: true })
        verify(get(ui, "addAccount") !== null)
    }
}
