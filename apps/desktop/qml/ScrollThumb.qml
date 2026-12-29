import QtQuick
import MessageHub

// A thin scrollbar that shows while its view moves or the pointer is at the edge, and can be dragged.
// (Qt Quick Controls has one too, but loading that module costs more than this whole file.)
Item {
    id: s
    required property Flickable view
    readonly property bool needed: view.visible && view.visibleArea.heightRatio < 0.999 && view.visibleArea.heightRatio > 0
    x: view.x + view.width - width
    y: view.y
    width: 12
    height: view.height
    visible: needed
    z: 5
    readonly property real thumbH: Math.max(32, view.visibleArea.heightRatio * (height - 6))
    // How far down the view is, 0 to 1.
    readonly property real at: Math.max(0, Math.min(1, view.visibleArea.yPosition / Math.max(0.0001, 1 - view.visibleArea.heightRatio)))
    readonly property bool active: view.moving || ma.containsMouse || ma.pressed || linger.running
    Connections {
        target: s.view
        function onContentYChanged() { linger.restart(); }
    }
    Timer { id: linger; interval: 700 }
    Rectangle {
        anchors.right: parent.right
        anchors.rightMargin: 6  // clear of the window edge, which resizes
        y: 3 + s.at * (s.height - 6 - s.thumbH)
        width: ma.containsMouse || ma.pressed ? 7 : 5
        height: s.thumbH
        radius: width / 2
        color: Theme.text3
        opacity: s.active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on width { NumberAnimation { duration: 90 } }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        property real grab: 0
        function moveTo(y) {
            const room = s.height - 6 - s.thumbH;
            if (room <= 0) return;
            const f = Math.max(0, Math.min(1, (y - 3 - grab) / room));
            s.view.contentY = s.view.originY + f * (s.view.contentHeight - s.view.height);
        }
        onPressed: mouse => {
            const top = 3 + s.at * (s.height - 6 - s.thumbH);
            grab = mouse.y >= top && mouse.y <= top + s.thumbH ? mouse.y - top : s.thumbH / 2;
            moveTo(mouse.y);
        }
        onPositionChanged: mouse => { if (pressed) moveTo(mouse.y); }
        onReleased: s.view.returnToBounds()
    }
}
