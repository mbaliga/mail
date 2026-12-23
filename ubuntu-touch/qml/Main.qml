import QtQuick 2.12
import QtQuick.Window 2.12

// Binds the real backend (set in cpp/main.cpp) to the pages.
Window {
    id: win
    visible: true
    width: 400
    height: 760
    title: "You've got Mail"
    color: "#000000"
    AppUi {
        anchors.fill: parent
        webView: mailBackend ? mailBackend.webView : false
        // The on-screen keyboard covers the window; what is being typed must stay above it.
        keyboard: Qt.inputMethod.visible ? Qt.inputMethod.keyboardRectangle.height / uiScale : 0
        backend: mailBackend
    }
}
