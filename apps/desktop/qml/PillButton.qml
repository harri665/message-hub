import QtQuick
import MessageHub

// A small rounded button with a label, as in the approvals list.
Rectangle {
    id: b
    property string label
    property bool primary: false
    property bool danger: false
    property bool busy: false
    signal clicked()
    width: text.implicitWidth + 24
    height: 28
    radius: 14
    color: primary ? Theme.accent : ma.containsMouse ? Theme.ctrlSel : Theme.ctrl
    border.width: primary ? 0 : 1
    border.color: Theme.border
    opacity: busy ? 0.5 : primary && ma.containsMouse ? 0.85 : 1
    activeFocusOnTab: true
    Keys.onReturnPressed: if (!busy) b.clicked()
    Keys.onSpacePressed: if (!busy) b.clicked()
    Accessible.role: Accessible.Button
    Accessible.name: label
    Rectangle { anchors.fill: parent; anchors.margins: -2; radius: 16; color: "transparent"; border.width: 2; border.color: Theme.accent; visible: b.activeFocus }
    Text {
        id: text
        anchors.centerIn: parent
        text: b.label
        color: b.primary ? "white" : b.danger ? Theme.danger : Theme.text
        font.family: b.primary ? Theme.boldFont : Theme.font
        font.weight: b.primary ? Font.DemiBold : Font.Normal
        font.pixelSize: 12
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; enabled: !b.busy; onClicked: b.clicked() }
}
