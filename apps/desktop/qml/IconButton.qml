import QtQuick
import MessageHub

// An icon on a soft background when hovered, with its name as a tooltip.
Rectangle {
    id: b
    property string icon
    property string label
    property real iconSize: 16
    property real stroke: 1.5
    property bool filled: false   // has a background of its own
    property bool rotated: false  // the icon turned around (the back arrow as a forward one)
    property bool light: false    // over a photo: white on dark
    property bool tipAbove: false
    property bool tipRight: false
    readonly property alias hovered: ma.containsMouse
    signal clicked()
    width: 30
    height: 30
    radius: 8
    opacity: enabled ? 1 : 0.35
    color: light ? Qt.rgba(1, 1, 1, ma.pressed ? 0.32 : ma.containsMouse ? 0.24 : filled ? 0.14 : 0)
        : ma.containsMouse ? (filled ? Theme.ctrlSel : Theme.ctrl) : filled ? Theme.ctrl : "transparent"
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: b.clicked()
    Glyph {
        anchors.centerIn: parent
        name: b.icon
        width: b.iconSize
        height: b.iconSize
        stroke: b.stroke
        rotation: b.rotated ? 180 : 0
        color: b.light ? "white" : ma.containsMouse ? Theme.text : Theme.text2
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onPressed: tip.dismiss(); onClicked: b.clicked() }
    Tip { id: tip; text: b.label; on: ma.containsMouse; above: b.tipAbove; alignRight: b.tipRight }
}
