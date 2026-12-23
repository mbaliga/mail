pragma Singleton
import QtQuick 2.12

// The Android app's palette and type (ui/theme/Theme.kt), by the same names.
QtObject {
    readonly property color field: "#000000"
    readonly property color ink: "#ffffff"
    readonly property color inkDim: "#8a8a8a"
    readonly property color sheet: "#ffffff"
    readonly property color sheetInk: "#000000"
    readonly property color sheetInkRead: "#5c5c5c"
    readonly property color sheetInkDim: "#707070"
    readonly property color hairline: "#e3e3e3"
    readonly property color line: "#c1c1c1"
    readonly property color raised: "#f2f2f2"
    readonly property color count: "#818aff"
    readonly property color accounts: "#005475"
    readonly property color link: "#1f6fe0"
    readonly property color navy: "#1f3354"
    readonly property color danger: "#b3261e"
    readonly property color fabTop: "#4a5cba"
    readonly property color fabBottom: "#2c3870"

    readonly property int gutter: 24

    property FontLoader regular: FontLoader { source: "../assets/fonts/hyle_grotesk_regular.ttf" }
    property FontLoader medium: FontLoader { source: "../assets/fonts/hyle_grotesk_medium.ttf" }
    property FontLoader bold: FontLoader { source: "../assets/fonts/hyle_grotesk_bold.ttf" }
    // The bold file is the same family at another weight (font.bold); medium is a family of its own.
    readonly property string family: regular.name

    function headline(width) { return Math.max(30, Math.min(48, Math.min(width, 600) * 0.1)) }

    // "14:05" today, "Tue" this week, "3 Nov" this year, "3 Nov 2025" before that.
    function shortWhen(unix) {
        if (!unix) return ""
        var d = new Date(unix * 1000), now = new Date()
        if (d.toDateString() === now.toDateString()) return Qt.formatTime(d, "HH:mm")
        var days = (now - d) / 86400000
        if (days >= 0 && days < 6) return Qt.formatDate(d, "ddd")
        return Qt.formatDate(d, d.getFullYear() === now.getFullYear() ? "d MMM" : "d MMM yyyy")
    }
    function fullWhen(unix) { return unix ? Qt.formatDateTime(new Date(unix * 1000), "ddd d MMM yyyy, HH:mm") : "" }
    // Minutes east of UTC on that day, for dates written into mail.
    function zone(unix) { return -(unix ? new Date(unix * 1000) : new Date()).getTimezoneOffset() }
    function size(bytes) {
        if (bytes < 1000) return bytes + " B"
        if (bytes < 1000000) return Math.round(bytes / 1000) + " KB"
        return (bytes / 1000000).toFixed(1) + " MB"
    }
}
