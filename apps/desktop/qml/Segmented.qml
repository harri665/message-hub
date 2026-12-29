pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// A row of choices, one of them on, like the inbox filters. options: [{ key, label }].
Rectangle {
    id: s
    property var options: []
    property var value
    signal picked(var key)
    height: 26
    radius: 8
    color: Theme.ctrl
    Row {
        anchors.fill: parent
        anchors.margins: 2
        Repeater {
            model: s.options
            delegate: Item {
                id: seg
                required property var modelData
                readonly property bool on: s.value === modelData.key
                width: parent.width / s.options.length
                height: parent.height
                Accessible.role: Accessible.RadioButton
                Accessible.name: modelData.label
                Accessible.checked: on
                Rectangle { anchors.fill: parent; radius: 6; color: seg.on ? Theme.ctrlSel : "transparent" }
                Text {
                    anchors.centerIn: parent
                    text: seg.modelData.label
                    color: seg.on ? Theme.text : Theme.text2
                    font.family: seg.on ? Theme.boldFont : Theme.font
                    font.weight: seg.on ? Font.DemiBold : Font.Normal
                    font.pixelSize: 11
                }
                MouseArea { anchors.fill: parent; onClicked: s.picked(seg.modelData.key) }
            }
        }
    }
}
