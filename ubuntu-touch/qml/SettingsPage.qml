import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

Page {
    id: page
    property var app
    property string asking: ""      // the account about to be removed
    title: "Settings"
    onBack: app.back()
    Flickable {
        id: f
        anchors.fill: parent
        contentHeight: col.height + 32
        clip: true
        Column {
            id: col
            width: f.width
            topPadding: 12
            Repeater {
                model: page.app ? page.app.accounts : []
                Column {
                    width: col.width
                    PlaceRow { name: modelData.email; detail: modelData.error ? modelData.error : page.app.accountName(modelData) + (modelData.canSend ? "" : ", reading only"); icon_: "person"; onClicked: page.asking = page.asking === modelData.id ? "" : modelData.id }
                    Column {
                        visible: page.asking === modelData.id
                        leftPadding: Theme.gutter + 38
                        TextAction { text: "Sign in again"; onClicked: page.app.signInAgain(modelData) }
                        TextAction { objectName: "remove"; text: "Remove this account and its mail from this phone"; width: col.width - 2 * Theme.gutter - 38; ink: Theme.danger; onClicked: page.app.removeAccount(modelData.id) }
                    }
                }
            }
            PlaceRow { name: "Add an account"; icon_: "plus"; onClicked: page.app.open("SetupPage.qml", {}) }
            PlaceRow { name: "Privacy policy"; icon_: "lock"; onClicked: page.app.open("PrivacyPage.qml", {}) }
            T { leftPadding: Theme.gutter; topPadding: 24; font.pixelSize: 13; color: Theme.sheetInkDim; text: "Version " + (page.app ? page.app.backend.version : "") }
        }
    }
}
