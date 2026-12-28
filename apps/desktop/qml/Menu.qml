pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// A small context menu (Reply, Copy...) in MacShell's menu style. open(x, y, items) with items [{ label, action, icon }].
// A message's menu also gets a bar of reactions floating over it: open(x, y, items, { choices, mine, pick, more }).
Item {
    id: m
    anchors.fill: parent
    visible: false
    z: 1000
    // [{ label, action, icon?, checked?, detail? }], { label, header: true } for a section title or { line: true } for a line
    property var items: []
    readonly property bool checks: items.some(i => i.checked !== undefined)
    readonly property bool icons: items.some(i => i.icon)
    // { choices: [emoji], mine: emoji or "", pick: function(emoji), more: function() to choose any other, or null }
    property var reactions: null
    readonly property int chips: reactions ? reactions.choices.length + (reactions.more ? 1 : 0) : 0

    property int current: -1  // the row the arrow keys are on
    property int chip: -1     // the reaction Left and Right are on
    property Item before: null  // what had the keyboard, to give it back
    function move(d) {
        const n = items.length;
        chip = -1;
        for (let k = 1; k <= n; ++k) {
            const i = current < 0 ? (d > 0 ? k - 1 : n - k) : ((current + d * k) % n + n) % n;
            if (!items[i].header && !items[i].line) { current = i; return; }
        }
    }
    function moveChip(d) {
        if (!chips) return;
        current = -1;
        chip = chip < 0 ? (d > 0 ? 0 : chips - 1) : (chip + d + chips) % chips;
    }
    function run(i) {
        const it = items[i];
        if (!it || it.header || it.line) return;
        close();
        it.action();
    }
    // Picking my current reaction takes it away.
    function react(i) {
        const r = reactions;
        if (!r || i < 0) return;
        close();
        if (i >= r.choices.length) r.more();
        else r.pick(r.choices[i] === r.mine ? "" : r.choices[i]);
    }

    // around: { top, bottom } of the message it is for. The reactions go above it and the rest below, so it stays readable.
    property real gap: 7
    function open(px, py, list, reacts, around) {
        if (!visible) before = m.Window.activeFocusItem;
        current = -1;
        chip = -1;
        reactions = reacts && reacts.choices && reacts.choices.length ? reacts : null;
        items = list;
        visible = true;
        gap = 7;
        // Rows and columns lay out lazily; the sizes are needed now.
        chipRow.forceLayout();
        col.forceLayout();
        col.fit();
        if (around && reactions && around.bottom - around.top < 180) {
            const above = around.top - strip.height - 6;
            if (above >= 8 && (!list.length || around.bottom + 6 + panel.height <= height - 8)) {
                gap = around.bottom - around.top + 12;
                py = above;
            } else if (around.top - strip.height - 13 - (list.length ? panel.height : 0) >= 8) py = around.top - pop.height - 6;
        }
        pop.x = Math.max(8, Math.min(px, width - pop.width - 8));
        pop.y = Math.max(8, Math.min(py, height - pop.height - 8));
        // It grows out of where it was opened.
        pop.originX = Math.max(0, Math.min(pop.width, px - pop.x));
        pop.originY = Math.max(0, Math.min(pop.height, py - pop.y));
        appear.restart();
        m.forceActiveFocus();
    }
    function close() {
        if (!visible) return;
        visible = false;
        if (before) before.forceActiveFocus();
        before = null;
    }
    Keys.onPressed: event => {
        event.accepted = true;
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) move(1);
        else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) move(-1);
        else if (event.key === Qt.Key_Right) moveChip(1);
        else if (event.key === Qt.Key_Left) moveChip(-1);
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { if (chip >= 0) react(chip); else run(current); }
        else if (event.key === Qt.Key_Escape) close();
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true  // nothing underneath lights up
        onPressed: m.close()
        onWheel: m.close()
    }
    component Surface: Rectangle {
        color: Theme.dark ? Qt.rgba(0.17, 0.17, 0.18, 0.98) : Qt.rgba(0.985, 0.985, 0.99, 0.99)
        border.width: 1
        border.color: Theme.border
        // A soft shadow, so it stands off the messages.
        Repeater {
            model: 5
            Rectangle {
                required property int index
                z: -1
                anchors.fill: parent
                anchors.margins: -1 - index * 2
                anchors.topMargin: 2 - index * 2
                anchors.bottomMargin: -4 - index * 2
                radius: parent.radius + 1 + index * 2
                color: Qt.rgba(0, 0, 0, Theme.dark ? 0.07 : 0.028)
            }
        }
    }
    Item {
        id: pop
        property real originX: 0
        property real originY: 0
        width: Math.max(strip.visible ? strip.width : 0, panel.visible ? panel.width : 0)
        height: (strip.visible ? strip.height : 0) + (strip.visible && panel.visible ? m.gap : 0) + (panel.visible ? panel.height : 0)
        transform: Scale { id: grow; origin.x: pop.originX; origin.y: pop.originY; yScale: xScale }
        ParallelAnimation {
            id: appear
            NumberAnimation { target: grow; property: "xScale"; from: 0.86; to: 1; duration: 150; easing.type: Easing.OutBack; easing.overshoot: 1.1 }
            NumberAnimation { target: pop; property: "opacity"; from: 0; to: 1; duration: 90 }
        }

        Surface {
            id: strip
            visible: m.chips > 0
            width: m.chips * 40 + 10
            height: 48
            radius: 24
            Row {
                id: chipRow
                x: 6
                y: 5
                spacing: 2
                Repeater {
                    model: m.chips
                    delegate: Rectangle {
                        id: chip
                        required property int index
                        readonly property bool plus: !m.reactions || index >= m.reactions.choices.length
                        readonly property string emoji: plus ? "" : m.reactions.choices[index]
                        readonly property bool mine: !plus && m.reactions.mine === emoji
                        readonly property bool hot: chipMa.containsMouse || m.chip === index
                        width: 38
                        height: 38
                        radius: 19
                        color: mine ? Theme.accent : hot || plus ? Theme.ctrl : "transparent"
                        Accessible.role: Accessible.Button
                        Accessible.name: plus ? "Another emoji" : mine ? "Remove " + emoji : "React with " + emoji
                        Text {
                            anchors.centerIn: parent
                            visible: !chip.plus
                            text: chip.emoji
                            font.pixelSize: 23
                            scale: chip.hot ? 1.22 : 1
                            Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                        }
                        Glyph { anchors.centerIn: parent; visible: chip.plus; name: "plus"; width: 16; height: 16; color: chip.hot ? Theme.text : Theme.text2 }
                        MouseArea { id: chipMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: m.react(chip.index) }
                    }
                }
            }
        }
    Surface {
        id: panel
        visible: m.items.length > 0
        y: strip.visible ? strip.height + m.gap : 0
        // Wide enough for the longest row, label and detail side by side (e.g. "Check for Updates   Up to date").
        width: Math.max(180, col.need + 10)
        height: col.height + 10
        radius: 12
        Column {
            id: col
            x: 5
            y: 5
            width: parent.width - 10
            property real need: 0
            function fit() {
                let w = 0;
                for (let i = 0; i < rows.count; i++) { const r = rows.itemAt(i); if (r) w = Math.max(w, r.need); }
                need = w;
            }
            Repeater {
                id: rows
                model: m.items
                delegate: Rectangle {
                    id: item
                    required property var modelData
                    required property int index
                    readonly property bool header: !!modelData.header
                    readonly property bool line: !!modelData.line
                    readonly property real need: labelText.x + labelText.implicitWidth
                                                 + (detailText.visible ? 16 + detailText.implicitWidth + 10 : 10)
                    onNeedChanged: col.fit()
                    Component.onCompleted: col.fit()
                    Component.onDestruction: Qt.callLater(col.fit)
                    readonly property bool hot: m.current === index && !header && !line
                    width: col.width
                    height: line ? 9 : header ? 22 : 28
                    radius: 6
                    color: hot ? Theme.accent : "transparent"
                    Glyph {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !!item.modelData.checked
                        name: "check"
                        width: 11
                        height: 11
                        stroke: 1.7
                        color: item.hot ? "white" : Theme.text
                    }
                    Rectangle { visible: item.line; anchors.centerIn: parent; width: parent.width - 16; height: 1; color: Theme.sep }
                    Glyph {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !!item.modelData.icon
                        name: item.modelData.icon ?? ""
                        width: 15
                        height: 15
                        stroke: 1.5
                        color: item.hot ? "white" : Theme.text2
                    }
                    Text {
                        id: labelText
                        x: m.checks ? 24 : m.icons && !item.header ? 34 : 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: item.modelData.label ?? ""
                        color: item.header ? Theme.text2 : item.hot ? "white" : Theme.text
                        font.pixelSize: item.header ? 11 : 13
                        font.family: item.header ? Theme.boldFont : Theme.font
                        font.weight: item.header ? Font.DemiBold : Font.Normal
                    }
                    Text {
                        id: detailText
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        visible: text.length > 0
                        text: item.modelData.detail ?? ""
                        color: item.hot ? Qt.rgba(1, 1, 1, 0.8) : Theme.text3
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        onPositionChanged: m.current = item.index
                        onEntered: m.current = item.index
                        onExited: if (m.current === item.index) m.current = -1
                        onClicked: m.run(item.index)
                    }
                }
            }
        }
    }
    }
}
