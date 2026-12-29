import QtQuick
import MessageHub

// A message the search found: whose chat, when, and the words around the match with the match in the accent colour.
Item {
    id: r
    required property int index
    required property var messageId
    required property string tid
    required property string title
    required property string initials
    required property string photo
    required property string time
    required property string who
    required property string snippet
    property bool selected: false
    signal clicked()
    height: Math.max(56, text.y + text.height + 10)

    function marked(s) {
        const c = r.selected ? "white" : String(Theme.accent);
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;")
            .replace(/\u27E6/g, "<b><font color=\"" + c + "\">").replace(/\u27E7/g, "</font></b>");
    }
    Rectangle {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        radius: 10
        color: r.selected ? Theme.accent : ma.containsMouse ? Theme.ctrl : "transparent"
    }
    Avatar {
        x: 18
        y: 11
        size: 32
        initials: r.initials
        photo: r.photo.length ? "image://att/avatar/" + r.tid + "?v=" + r.photo : ""
    }
    Text {
        id: name
        x: 60
        y: 9
        width: stamp.x - x - 6
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: r.title
        color: r.selected ? "white" : Theme.text
        font.family: Theme.boldFont
        font.weight: Font.DemiBold
        font.pixelSize: 13
    }
    Text {
        id: stamp
        x: parent.width - width - 20
        anchors.baseline: name.baseline
        text: r.time
        color: r.selected ? Qt.rgba(1, 1, 1, 0.78) : Theme.text2
        font.pixelSize: 11
    }
    Text {
        id: text
        x: 60
        y: 27
        width: parent.width - x - 20
        textFormat: Text.StyledText
        text: (r.who.length ? r.marked(r.who) + ": " : "") + r.marked(r.snippet)
        color: r.selected ? Qt.rgba(1, 1, 1, 0.85) : Theme.text2
        font.pixelSize: 12
        lineHeight: 1.05
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
    }
    Accessible.role: Accessible.Button
    Accessible.name: r.title + ": " + r.snippet.replace(/[\u27E6\u27E7]/g, "")
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: r.clicked() }
}
