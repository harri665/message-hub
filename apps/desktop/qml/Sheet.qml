import QtQuick
import MessageHub

// A card over a dimmed window with a title and Done; what is put inside scrolls when it is taller than the window.
// Esc, Done and a click outside close it.
Item {
    id: p
    property string title
    property bool shown: false
    default property alias content: col.data
    signal closed()
    function open() { shown = true; flick.contentY = 0; }
    function close() { if (!shown) return; shown = false; closed(); }

    anchors.fill: parent
    z: 900
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 120 } }

    MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: p.close(); onWheel: wheel => wheel.accepted = true }
    Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.45 : 0.25); radius: Platform.windowRadius }
    Shortcut { sequence: "Escape"; enabled: p.shown; onActivated: p.close() }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(460, p.width - 48)
        height: Math.min(66 + col.height + 18, p.height - 60)
        radius: 14
        color: Theme.dark ? Qt.rgba(0.17, 0.17, 0.18, 0.98) : Qt.rgba(0.97, 0.97, 0.98, 0.99)
        border.width: 1
        border.color: Theme.border
        MouseArea { anchors.fill: parent }  // clicks on the card don't close it
        Text {
            x: 18
            y: 18
            text: p.title
            color: Theme.text
            font.family: Theme.boldFont
            font.weight: Font.DemiBold
            font.pixelSize: 15
        }
        PillButton { anchors.right: parent.right; anchors.rightMargin: 18; y: 14; label: "Done"; onClicked: p.close() }
        Flickable {
            id: flick
            x: 18
            y: 56
            width: parent.width - 36
            height: parent.height - y - 14
            contentHeight: col.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column { id: col; width: flick.width; spacing: 10 }
        }
        ScrollThumb { view: flick; x: parent.width - width }
    }
}
