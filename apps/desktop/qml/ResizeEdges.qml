pragma ComponentBehavior: Bound
import QtQuick

// The window has no frame of its own: its edges and corners resize it here.
Item {
    id: r
    required property Window window
    visible: window.visibility === Window.Windowed
    Repeater {
        model: [
            { e: Qt.TopEdge, c: Qt.SizeVerCursor }, { e: Qt.BottomEdge, c: Qt.SizeVerCursor },
            { e: Qt.LeftEdge, c: Qt.SizeHorCursor }, { e: Qt.RightEdge, c: Qt.SizeHorCursor },
            { e: Qt.TopEdge | Qt.LeftEdge, c: Qt.SizeFDiagCursor }, { e: Qt.BottomEdge | Qt.RightEdge, c: Qt.SizeFDiagCursor },
            { e: Qt.TopEdge | Qt.RightEdge, c: Qt.SizeBDiagCursor }, { e: Qt.BottomEdge | Qt.LeftEdge, c: Qt.SizeBDiagCursor },
        ]
        delegate: MouseArea {
            required property var modelData
            readonly property int e: modelData.e
            readonly property bool across: !!(e & (Qt.LeftEdge | Qt.RightEdge))
            readonly property bool upright: !!(e & (Qt.TopEdge | Qt.BottomEdge))
            readonly property bool corner: across && upright
            width: corner ? 10 : across ? 5 : r.width - 24
            height: corner ? 10 : upright ? 5 : r.height - 24
            x: !across ? 12 : e & Qt.LeftEdge ? 0 : r.width - width
            y: !upright ? 12 : e & Qt.TopEdge ? 0 : r.height - height
            cursorShape: modelData.c
            onPressed: r.window.startSystemResize(e)
        }
    }
}
