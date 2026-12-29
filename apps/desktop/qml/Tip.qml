import QtQuick
import MessageHub

// A small label that names an icon button after the pointer has rested on it.
Rectangle {
    id: t
    property string text
    property bool on: false      // the pointer is over the button
    property bool above: false   // above the button instead of under it
    property bool alignRight: false  // for buttons near the window's right edge
    property bool ready: false
    function dismiss() { wait.stop(); ready = false; }
    onOnChanged: { ready = false; if (on) wait.restart(); else wait.stop(); }
    Timer { id: wait; interval: 550; onTriggered: t.ready = true }
    x: !parent ? 0 : alignRight ? parent.width - width : (parent.width - width) / 2
    y: !parent ? 0 : above ? -height - 6 : parent.height + 6
    z: 500
    width: label.implicitWidth + 16
    height: 22
    radius: 6
    color: Theme.dark ? "#48484A" : "#3A3A3C"
    opacity: on && ready && text.length ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: 110 } }
    Text { id: label; anchors.centerIn: parent; text: t.text; color: "white"; font.pixelSize: 11 }
}
