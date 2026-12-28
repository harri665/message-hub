pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// All emoji with a search box; the ones used lately come first. Shift+click keeps it open to pick several.
Item {
    id: p
    property bool shown: false
    property real gap: 60  // how far above the bottom the card sits (the message box is under it)
    signal picked(string emoji)
    signal closed()
    property var into: null  // where the next one goes instead of the message box: function(emoji)
    property var items: []
    function openFor(f) { open(); into = f; }
    function open() { into = null; search.text = ""; fill(); shown = true; search.forceActiveFocus(); }
    function close() { if (!shown) return; shown = false; closed(); }
    function fill() {
        const q = search.text.trim().replace(/\s+/g, "_");
        if (q.length >= 2) items = SearchAssist.emojiSearch(q, 160).map(m => m.emoji);
        else {
            const recent = Hub.recentEmoji();
            items = recent.concat(SearchAssist.emojiPopular(2000).filter(e => recent.indexOf(e) < 0));
        }
        grid.currentIndex = 0;
        grid.positionViewAtBeginning();
    }
    function pick(emoji, keep) {
        if (!emoji) return;
        Hub.noteEmoji(emoji);
        if (into) { const f = into; p.close(); f(emoji); return; }
        p.picked(emoji);
        if (!keep) p.close();
    }
    anchors.fill: parent
    visible: shown
    MouseArea { anchors.fill: parent; onPressed: p.close(); onWheel: wheel => wheel.accepted = true }
    Rectangle {
        id: card
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.bottom: parent.bottom
        anchors.bottomMargin: p.gap
        width: 324
        height: Math.min(320, p.height - p.gap - 60)
        radius: 14
        color: Theme.card
        border.width: 1
        border.color: Theme.border
        MouseArea { anchors.fill: parent }
        Rectangle {
            x: 10
            y: 10
            width: parent.width - 20
            height: 28
            radius: 8
            color: Theme.ctrl
            TextInput {
                id: search
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: Theme.accent
                font.pixelSize: 13
                clip: true
                onTextChanged: if (p.shown) p.fill()
                Keys.onEscapePressed: p.close()
                Keys.onReturnPressed: p.pick(p.items[grid.currentIndex], false)
                Keys.onDownPressed: grid.moveCurrentIndexDown()
                Keys.onUpPressed: grid.moveCurrentIndexUp()
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Right && cursorPosition === length) { grid.moveCurrentIndexRight(); event.accepted = true; }
                    else if (event.key === Qt.Key_Left && !length) { grid.moveCurrentIndexLeft(); event.accepted = true; }
                }
                Text { anchors.verticalCenter: parent.verticalCenter; visible: !search.text; text: p.into ? "React with…" : "Search emoji"; color: Theme.text3; font.pixelSize: 13 }
            }
        }
        Text { anchors.centerIn: parent; visible: grid.count === 0; text: "No emoji found"; color: Theme.text2; font.pixelSize: 13 }
        GridView {
            id: grid
            x: 10
            y: 46
            width: 304
            height: parent.height - y - 8
            cellWidth: 38
            cellHeight: 38
            clip: true
            model: p.items
            boundsBehavior: Flickable.StopAtBounds
            delegate: Item {
                id: cell
                required property string modelData
                required property int index
                width: 38
                height: 38
                Rectangle { anchors.fill: parent; anchors.margins: 2; radius: 8; color: cellMa.containsMouse || cell.GridView.isCurrentItem ? Theme.ctrl : "transparent" }
                Text { anchors.centerIn: parent; text: cell.modelData; font.pixelSize: 22 }
                MouseArea { id: cellMa; anchors.fill: parent; hoverEnabled: true; onClicked: mouse => p.pick(cell.modelData, !!(mouse.modifiers & Qt.ShiftModifier)) }
            }
        }
        ScrollThumb { view: grid; x: parent.width - width }
    }
}
