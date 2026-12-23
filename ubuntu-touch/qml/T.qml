import QtQuick 2.12
import "."

// Text in the app's face. Never read as markup: most of it is someone else's.
Text {
    font.family: Theme.family
    font.pixelSize: 16
    color: Theme.sheetInk
    textFormat: Text.PlainText
}
