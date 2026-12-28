import QtQuick
import MessageHub

// A floating button over the messages: "24 unread", "Jump to latest".
Rectangle {
    id: b
    property string label
    property string icon: "down"
    property bool shown: false
    property bool strong: false  // there is something new: in the accent colour
    signal clicked()
    width: row.width + 24
    height: 30
    radius: 15
    color: strong ? Theme.accent : Theme.card
    border.width: strong ? 0 : 1
    border.color: Theme.border
    visible: opacity > 0
    opacity: shown ? (ma.containsMouse ? 0.9 : 1) : 0
    Behavior on opacity { NumberAnimation { duration: 140 } }
    Accessible.role: Accessible.Button
    Accessible.name: label
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6
        Glyph { name: b.icon; width: 12; height: 12; stroke: 1.8; color: label.color; anchors.verticalCenter: parent.verticalCenter }
        Text { id: label; text: b.label; color: b.strong ? "white" : Theme.text; font.pixelSize: 12; font.family: Theme.boldFont; font.weight: Font.DemiBold }
    }
    MouseArea { id: ma; anchors.fill: parent; enabled: b.shown; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.clicked() }
}
