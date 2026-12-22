import QtQuick 2.12
import "."

Page {
    id: page
    property var app
    property bool asking: false
    property string answer: ""
    title: "Search"
    onBack: app.back()
    function refresh() { list.refresh() }
    function askServers() {
        asking = true
        answer = ""
        app.searchServers(words.text, function (added, error) {
            asking = false
            answer = error ? error : added === 0 ? "The server has nothing more." : ""
            list.refresh()
        })
    }
    LineField {
        id: words
        objectName: "words"
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.gutter; topMargin: 12 }
        placeholderText: "Words, or from:priya is:unread"
        inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        onTextChanged: { page.answer = ""; later.restart() }
        Component.onCompleted: forceActiveFocus()
        Timer { id: later; interval: 180; onTriggered: list.filter = { query: words.text.trim() } }
    }
    MailList {
        id: list
        objectName: "results"
        anchors { left: parent.left; right: parent.right; top: words.bottom; topMargin: 8; bottom: parent.bottom }
        app: page.app
        role: "search"
        visible: words.text.trim() !== ""
        filter: ({ query: "\uffff" })
        footer: Column {
            width: list.width
            padding: Theme.gutter
            T { visible: list.loaded && list.count === 0; text: "Nothing on this phone."; color: Theme.navy; font.pixelSize: 26; bottomPadding: 12 }
            TextAction { objectName: "server"; enabled: !page.asking; text: page.asking ? "Asking the server" : "Search the server too"; onClicked: page.askServers() }
            T { visible: page.answer !== ""; text: page.answer; width: list.width - 2 * Theme.gutter; wrapMode: Text.Wrap; font.pixelSize: 15; color: Theme.sheetInkDim }
        }
    }
}
