import QtQuick 2.12
import QtQuick.Controls 2.12
import "."

// The same message as text, for a device without the web view.
Flickable {
    id: f
    property string page
    property string text
    signal link(string url)
    contentHeight: t.height + 32
    clip: true
    TextEdit { id: t; width: f.width; readOnly: true; selectByMouse: true; wrapMode: Text.Wrap; textFormat: TextEdit.PlainText; text: f.text; font.family: Theme.family; font.pixelSize: 16; color: Theme.sheetInk }
}
