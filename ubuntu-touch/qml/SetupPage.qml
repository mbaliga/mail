import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// Adding an account: the address first, then what that provider needs. A provider that cannot work says so
// before a password is typed. Servers are encrypted (TLS) or not offered.
Page {
    id: page
    property var app
    property bool first: false
    property int step: 0            // 0 the address, 1 the sign-in
    property bool manual: false
    property var provider: null
    property string error: ""
    property bool busy: false
    property string username: ""
    readonly property bool blocked: step === 1 && provider !== null && !!provider.unavailable
    signal done()

    title: step === 0 ? "Add an account" : provider ? provider.name : "Server settings"
    subtitle: step === 0 ? "" : email.text.trim()

    onBack: if (step === 1) { step = 0; reset() } else done()

    function reset() { provider = null; manual = false; error = ""; secret.text = ""; imapHost.text = ""; smtpHost.text = ""; user.text = "" }

    // Signing in again to an account that is here: the same servers, a new password.
    function begin(a) {
        email.text = a.email
        name_.text = a.name
        next()
        if (blocked || provider === null || a.imap !== (provider.imap || {}).host) {
            servers("")
            imapHost.text = a.imap
            smtpHost.text = a.smtp || ""
        }
    }
    function next() {
        reset()
        var found = app.backend.call("lookup", { email: email.text })
        username = found.username
        provider = found.provider || null
        step = 1
        if (!provider) servers("Couldn\u2019t find mail servers for " + email.text.split("@").pop().trim() + ". Check the address, or enter the servers below.")
    }
    function servers(why) {
        var domain = email.text.split("@").pop().trim()
        manual = true
        error = why
        if (provider && provider.imap) { imapHost.text = provider.imap.host; imapPort.text = provider.imap.port; imapTls.on = provider.imap.security === "sslTls" }
        else if (domain) imapHost.text = "imap." + domain
        if (provider && provider.smtp) { smtpHost.text = provider.smtp.host; smtpPort.text = provider.smtp.port; smtpTls.on = provider.smtp.security === "sslTls" }
        else if (domain) smtpHost.text = "smtp." + domain
        user.text = username || email.text.trim()
    }
    function signIn() {
        error = ""
        busy = true
        var typed = secret.text
        var a = { email: email.text, name: name_.text, password: typed, auth: provider ? provider.auth : "password", provider: provider ? provider.id : "" }
        if (manual) {
            a.username = user.text
            a.imap = { host: imapHost.text, port: Number(imapPort.text), security: imapTls.on ? "sslTls" : "startTls" }
            a.smtp = { host: smtpHost.text, port: Number(smtpPort.text), security: smtpTls.on ? "sslTls" : "startTls" }
        } else {
            a.username = username
            a.imap = provider.imap
            a.smtp = provider.smtp
        }
        app.backend.request("sign_in", a, function (r) {
            busy = false
            if (!r.ok || r.refused) { error = r.refused || r.error; return }
            secret.text = ""
            app.signedIn(r.account)
        })
    }

    Flickable {
        id: scroll
        anchors { left: parent.left; right: parent.right; top: parent.top; bottom: foot.top }
        contentHeight: form.height + 48
        clip: true
        Column {
            id: form
            x: Theme.gutter + 8
            width: Math.min(scroll.width - 2 * x, 520)
            topPadding: 24
            spacing: 6

            LineField { id: email; objectName: "email"; visible: page.step === 0; width: parent.width; placeholderText: "you@example.com"; inputMethodHints: Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText; onAccepted: if (foot.ready) page.next() }
            LineField { id: name_; objectName: "name"; visible: page.step === 0; width: parent.width; placeholderText: "Your name, as people see it" }

            T { visible: page.step === 0; width: parent.width; topPadding: 28; bottomPadding: 14; horizontalAlignment: Text.AlignHCenter; text: "WORKS WITH"; color: Theme.navy; font.pixelSize: 14; font.letterSpacing: 0.5 }
            ListView {
                id: strip
                visible: page.step === 0
                x: -form.x; width: scroll.width; height: 56
                orientation: ListView.Horizontal
                leftMargin: form.x; rightMargin: form.x
                spacing: 14
                model: page.app ? page.app.providers.filter(function (p) { return !p.unavailable }) : []
                delegate: AbstractButton {
                    width: 56; height: 56
                    Accessible.name: modelData.name
                    ToolTip.visible: hovered; ToolTip.text: modelData.name
                    onClicked: { var at = email.text.split("@")[0]; email.text = at + "@" + modelData.domain; if (!at) { email.cursorPosition = 0; email.forceActiveFocus() } }
                    background: Rectangle { radius: 28; color: "white"; border.color: "#d9d9d9" }
                    contentItem: Item {
                        Icon { id: mark; anchors.centerIn: parent; size: 26; tint: ""; name: "provider_" + modelData.id; visible: status === Image.Ready }
                        T { anchors.centerIn: parent; visible: !mark.visible; text: modelData.name[0]; font.bold: true; font.pixelSize: 20; color: ({ yahoo: "#6001d2", fastmail: "#0067b9", yandex: "#fc3f1d" })[modelData.id] || Theme.navy }
                    }
                }
            }
            T { visible: page.step === 0; width: parent.width; topPadding: 22; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; font.pixelSize: 13; color: Theme.sheetInkDim; text: "\u2026and any provider with IMAP, such as your company\u2019s server." }

            // ---- step two ----
            T { objectName: "unavailable"; visible: page.blocked; width: parent.width; wrapMode: Text.Wrap; color: Theme.danger; text: page.provider && page.provider.unavailable ? page.provider.unavailable : "" }
            Repeater {
                model: page.step === 1 && page.provider && !page.blocked ? page.provider.steps : []
                Row {
                    width: form.width
                    topPadding: 8
                    T { width: 24; text: index + 1; color: Theme.navy; font.bold: true; font.pixelSize: 15 }
                    T { width: parent.width - 24; wrapMode: Text.Wrap; font.pixelSize: 15; lineHeight: 1.15; text: modelData }
                }
            }
            TextAction { visible: page.step === 1 && !page.blocked && !!page.provider && !!page.provider.url; text: "Create an app password"; onClicked: Qt.openUrlExternally(page.provider.url) }
            LineField { id: secret; objectName: "password"; visible: page.step === 1 && !page.blocked; width: parent.width; echoMode: TextInput.Password; placeholderText: page.provider ? page.provider.secretLabel : "Password"; inputMethodHints: Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase; onAccepted: if (foot.ready) page.signIn() }
            T {
                objectName: "storage"
                visible: page.step === 1 && !page.blocked; width: parent.width; topPadding: 8; wrapMode: Text.Wrap; font.pixelSize: 13; color: Theme.sheetInkDim
                text: "Kept on this phone in a folder other apps can\u2019t open. Ubuntu Touch has no keychain, so it isn\u2019t encrypted."
            }

            Column {
                visible: page.step === 1 && page.manual && !page.blocked
                width: parent.width
                T { topPadding: 22; text: "INCOMING (IMAP)"; color: Theme.navy; font.pixelSize: 14; font.letterSpacing: 0.5 }
                LineField { id: imapHost; objectName: "imapHost"; width: parent.width; placeholderText: "imap.example.com"; inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase }
                Row { spacing: 16; LineField { id: imapPort; objectName: "imapPort"; width: 80; text: "993"; inputMethodHints: Qt.ImhDigitsOnly } SecurityChoice { anchors.verticalCenter: parent.verticalCenter; id: imapTls; onChosen: imapPort.text = on ? "993" : "143" } }
                LineField { id: user; objectName: "username"; width: parent.width; placeholderText: "Username (usually your address)"; inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText }
                T { topPadding: 22; text: "SENDING (SMTP)"; color: Theme.navy; font.pixelSize: 14; font.letterSpacing: 0.5 }
                LineField { id: smtpHost; objectName: "smtpHost"; width: parent.width; placeholderText: "smtp.example.com"; inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase }
                T { visible: smtpHost.text.trim() === ""; topPadding: 6; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Theme.sheetInkDim; text: "Without a sending server this account can only read mail." }
                Row { spacing: 16; LineField { id: smtpPort; objectName: "smtpPort"; width: 80; text: "465"; inputMethodHints: Qt.ImhDigitsOnly } SecurityChoice { anchors.verticalCenter: parent.verticalCenter; id: smtpTls; onChosen: smtpPort.text = on ? "465" : "587" } }
            }
            T { objectName: "error"; visible: page.error !== ""; width: parent.width; topPadding: 14; wrapMode: Text.Wrap; font.pixelSize: 15; color: Theme.danger; text: page.error; onVisibleChanged: if (visible) toEnd.restart() }
            Timer { id: toEnd; interval: 60; onTriggered: scroll.contentY = Math.max(0, scroll.contentHeight - scroll.height) }
        }
    }
    Footer {
        id: foot
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        primary: page.busy ? "Checking" : page.step === 0 ? "Continue" : page.blocked ? "Go back" : "Sign in"
        secondary: page.busy ? "" : page.step === 0 ? "Privacy policy" : page.blocked || page.manual ? "" : "Server settings"
        ready: !page.busy && (page.step === 0 ? /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email.text.trim())
                              : page.blocked || (secret.text !== "" && (!page.manual || imapHost.text.trim() !== "")))
        onAccepted: page.step === 0 ? page.next() : page.blocked ? page.back() : page.signIn()
        onOther: page.step === 0 ? page.app.open("PrivacyPage.qml", {}) : page.servers("")
    }
}
