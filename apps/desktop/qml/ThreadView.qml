pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

Item {
    id: view
    objectName: "threadView"
    required property Window window
    required property Menu menu
    property var replyTo: null  // { id, name, body }

    readonly property var conversations: Hub.current.conversations ?? []
    readonly property bool open: Hub.currentTid.length > 0
    readonly property bool group: !!Hub.current.isGroup

    property real flashId: 0
    signal imageRequested(var id)
    signal photosRequested(var items, var id)
    signal searchRequested()
    function toggleDetails() { if (details.shown) details.close(); else if (view.open) details.open(); }
    function openEmoji() { if (view.open) emoji.open(); }
    function toNewest() { landed.stop(); Hub.showLatest(); list.positionViewAtBeginning(); list.follow = true; Qt.callLater(list.look); }
    readonly property real captionSpace: Platform.windowControls === "windows" ? 146 : 10
    Connections {
        target: Hub
        function onRevealRequested(row, id) {
            list.follow = false;
            list.positionViewAtIndex(row, ListView.Center);
            // Row heights are only estimates until the rows are built, so settle on it once they are.
            landed.key = "m" + id;
            landed.rounds = 0;
            landed.restart();
            view.flashId = id;
            flashTimer.restart();
        }
    }
    Timer { id: flashTimer; interval: 2200; onTriggered: view.flashId = 0 }
    Timer {
        id: landed
        property string key
        property int rounds: 0
        interval: 60
        onTriggered: {
            if (list.moving) return;
            for (let i = 0; i < list.count; ++i)
                if (Hub.messages.get(i).key === key) { list.positionViewAtIndex(i, ListView.Center); break; }
            if (++rounds < 4) restart();
        }
    }

    // Stepping through the search results, while the one on screen came from the search.
    property int resultIndex: -1
    property int resultCount: 0
    signal resultStep(int d)
    signal resultsDone()

    function focusComposer() { composer.focusInput(); }
    function devSchedule(text) { composer.scheduleRequested(text, composer.conversationId, 0); }  // for `--dev schedule-ui`

    // Start each conversation at its newest message (also when the window opens on one that is already loaded).
    property string shownTid
    function showNewest() {
        if (Hub.currentTid === shownTid) return;
        shownTid = Hub.currentTid;
        replyTo = null;
        list.positionViewAtBeginning();
        list.follow = true;
        list.far = false;
        list.missed = 0;
        list.newSeen = false;
        emoji.shown = false;
        Qt.callLater(list.look);
    }
    Connections {
        target: Hub
        function onCurrentChanged() { view.showNewest(); }
    }
    Component.onCompleted: Qt.callLater(view.showNewest)

    TheirClock { id: theirClock; zone: Hub.current.timeZone ?? "" }

    // With glass, one tint behind the whole pane (header, messages and composer are clear over it).
    Rectangle {
        anchors.fill: parent
        visible: Theme.glass
        color: Theme.bg
    }

    // ---- header ----
    Rectangle {
        id: bar
        width: parent.width
        height: 52
        color: Theme.glass ? "transparent" : Theme.bg
        z: 2
        DragHandler { target: null; onActiveChanged: if (active) view.window.startSystemMove() }
        TapHandler { onDoubleTapped: view.window.visibility === Window.Maximized ? view.window.showNormal() : view.window.showMaximized() }
        // The chat's picture and name open its details.
        Avatar {
            x: heading.x - width - 10
            anchors.verticalCenter: parent.verticalCenter
            size: 30
            visible: view.open
            name: Hub.current.title ?? ""
            photo: Hub.current.avatar ? "image://att/avatar/" + Hub.currentTid + "?v=" + Hub.current.avatar : ""
            TapHandler { onTapped: view.toggleDetails() }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
        }
        Column {
            id: heading
            TapHandler { onTapped: view.toggleDetails() }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            // In the middle, or as far left of it as the buttons on the right ask for.
            readonly property real reserve: view.captionSpace + 72
            readonly property real maxW: Math.max(60, bar.width - reserve - 64)
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: 20 - Math.max(0, width / 2 + 20 + reserve + 6 - bar.width / 2)
            visible: view.open
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, heading.maxW)
                elide: Text.ElideRight
                text: Hub.current.title ?? ""
                color: Theme.text
                font.family: Theme.boldFont
                font.weight: Font.DemiBold
                font.pixelSize: 13
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: {
                    const names = { imessage: "iMessage", sms: "Text Message", rcs: "RCS", whatsapp: "WhatsApp" };
                    const seen = [];
                    for (const c of view.conversations) {
                        const n = names[c.lastService] ?? c.lastService;
                        if (seen.indexOf(n) < 0) seen.push(n);
                    }
                    if (theirClock.known) seen.push(theirClock.now.time + " there" + theirClock.dayNote);
                    if (Hub.scheduled.count > 0) seen.push(Hub.scheduled.count + " scheduled");
                    return seen.join(" · ");
                }
                visible: text.length > 0
                width: Math.min(implicitWidth, heading.maxW)
                elide: Text.ElideRight
                color: Theme.text2
                font.pixelSize: 11
            }
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: view.captionSpace
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            visible: view.open
            Repeater {
                model: [{ icon: "search", name: "Search in this conversation" }, { icon: "info", name: "Details" }]
                delegate: IconButton {
                    required property var modelData
                    icon: modelData.icon
                    label: modelData.name
                    tipRight: true
                    onClicked: icon === "info" ? view.toggleDetails() : view.searchRequested()
                }
            }
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.sep }
    }

    Column {
        anchors.centerIn: parent
        visible: !view.open && Hub.threads.count > 0
        spacing: 6
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Select a conversation"; color: Theme.text2; font.pixelSize: 15 }
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Ctrl+K to search, Ctrl+N for a new message, Ctrl+/ for all shortcuts"; color: Theme.text3; font.pixelSize: 12 }
    }

    // ---- messages (newest at the bottom; the list runs bottom-to-top so new rows never shift the view) ----
    ListView {
        id: list
        objectName: "messageList"
        visible: view.open
        anchors.top: bar.bottom
        anchors.bottom: composer.top
        width: parent.width
        clip: true
        model: Hub.messages
        verticalLayoutDirection: ListView.BottomToTop
        reuseItems: true
        cacheBuffer: 800
        boundsBehavior: Flickable.StopAtBounds
        // The bottom of the list (the header of a bottom-to-top list): messages waiting to be sent, then a little space.
        header: Column {
            width: list.width
            // Scheduled messages appearing or going away at the bottom must not leave the view scrolled up.
            onHeightChanged: if (list.follow) Qt.callLater(list.positionViewAtBeginning)
            Repeater {
                model: Hub.scheduled
                delegate: ScheduledRow {
                    width: list.width
                    onEditRequested: item => {
                        picker.editId = item.id;
                        picker.title = "Edit Scheduled Message";
                        picker.okLabel = "Save";
                        picker.open(item.text, item.sendMs, true);
                    }
                    onMenuRequested: (item, x, y, entries) => {
                        const p = item.mapToItem(view.menu, x, y);
                        view.menu.open(p.x, p.y, entries);
                    }
                }
            }
            // Someone is typing (or recording a voice message): three dots in a bubble, newest of all.
            Item {
                width: list.width
                height: Hub.typingLabel.length ? typingCol.height + 6 : 0
                visible: height > 0
                Column {
                    id: typingCol
                    x: 14
                    y: 6
                    spacing: 2
                    Text {
                        visible: !!Hub.current.isGroup || Hub.typingAudio
                        x: 12
                        text: Hub.typingLabel
                        color: Theme.text2
                        font.pixelSize: 11
                    }
                    Rectangle {
                        width: 58
                        height: 34
                        radius: 17
                        color: Theme.bubbleIn
                        Row {
                            anchors.centerIn: parent
                            spacing: 5
                            Repeater {
                                model: 3
                                delegate: Rectangle {
                                    id: dot
                                    required property int index
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: Theme.text2
                                    SequentialAnimation on opacity {
                                        running: Hub.typingLabel.length > 0
                                        loops: Animation.Infinite
                                        PauseAnimation { duration: dot.index * 160 }
                                        NumberAnimation { from: 0.35; to: 1; duration: 320 }
                                        NumberAnimation { from: 1; to: 0.35; duration: 320 }
                                        PauseAnimation { duration: (2 - dot.index) * 160 + 200 }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Item { width: 1; height: 10 }
        }
        footer: Item {
            width: list.width
            height: 36
            Text {
                anchors.centerIn: parent
                text: Hub.loadingOlder ? "Loading…" : ""
                color: Theme.text3
                font.pixelSize: 11
            }
        }
        // Load older messages when the top of the view gets within a dozen rows of the oldest one loaded
        // (row indexes, not contentY: a bottom-to-top list only estimates the height of rows it hasn't built).
        function maybeLoadOlder() {
            if (!Hub.hasOlder || Hub.loadingOlder || count === 0) return;
            const top = indexAt(width / 2, contentY + 2);
            if (top >= count - 12) Hub.loadOlder();
        }
        // The same towards the newest messages, when the view opened at an old one.
        function maybeLoadNewer() {
            if (!Hub.detached || count === 0) return;
            const bottom = indexAt(width / 2, contentY + height - 2);
            if (bottom < 12) Hub.loadNewer();
        }
        // True while the view is at the newest messages (updated when the user stops scrolling).
        property bool follow: true
        onMovementEnded: follow = atYBeginning && !Hub.detached
        onContentYChanged: { maybeLoadOlder(); maybeLoadNewer(); look(); }
        onMovementStarted: landed.stop()
        onCountChanged: { Qt.callLater(maybeLoadOlder); Qt.callLater(look); }
        // The message box growing or shrinking must not hide the newest message.
        onHeightChanged: { if (follow) Qt.callLater(positionViewAtBeginning); Qt.callLater(look); }

        // What the floating buttons say: whether the view is away from the newest messages, how many have come in
        // since, and whether the first unread message has been on screen.
        property bool far: false
        property int missed: 0
        property real seenId: 0
        property bool newSeen: false
        property int topRow: 0
        function look() {
            if (!count) { far = false; missed = 0; seenId = 0; return; }
            const bottom = indexAt(width / 2, contentY + height - 40);
            const top = indexAt(width / 2, contentY + 2);
            topRow = top < 0 ? count - 1 : top;
            far = Hub.detached || (!atYBeginning && bottom > 2);
            if (Hub.detached) { missed = 0; return; }
            let n = 0;
            for (let i = 0; i < count; ++i) {
                const m = Hub.messages.get(i);
                const id = Number(m.id) || 0;
                if (!far) { if (id) { seenId = id; break; } continue; }
                // Opened further up (a search result): nothing has come in since yet.
                if (id && !seenId) { seenId = id; break; }
                if (id && id <= seenId) break;
                if (id && !m.fromMe && m.kind !== "system") ++n;
            }
            missed = n;
            if (Hub.newRow >= 0 && topRow >= Hub.newRow) newSeen = true;
        }
        Connections {
            target: Hub
            function onNewChanged() { if (Hub.newRow < 0) list.newSeen = false; Qt.callLater(list.look); }
        }

        delegate: MessageRow {
            width: list.width
            group: view.group
            flashId: view.flashId
            onImageRequested: id => view.imageRequested(id)
            onEmojiRequested: id => emoji.openFor(e => Hub.react(id, e))
            onReplyRequested: (id, name, body) => { view.replyTo = { id: id, name: name, body: body }; composer.focusInput(); }
            onMenuRequested: (item, x, y, entries, reactions) => {
                const p = item.mapToItem(view.menu, x, y);
                const box = item.menuBox ? item.menuBox() : null;
                if (box) { const top = item.mapToItem(view.menu, 0, box.y).y; view.menu.open(p.x, p.y, entries, reactions, { top: top, bottom: top + box.height }); }
                else view.menu.open(p.x, p.y, entries, reactions);
            }
        }
    }

    ScrollThumb { view: list }
    JumpPill {
        anchors.horizontalCenter: list.horizontalCenter
        y: list.y + 10
        icon: "up"
        strong: true
        shown: view.open && !stepper.visible && !Hub.detached && Hub.newCount > 0 && !list.newSeen && (Hub.newRow >= 0 ? list.topRow < Hub.newRow : Hub.hasOlder && Hub.newCount >= 55)
        label: Hub.newCount + " unread"
        onClicked: { list.newSeen = true; Hub.jumpToNew(); }
    }
    JumpPill {
        anchors.horizontalCenter: list.horizontalCenter
        y: list.y + list.height - height - 10
        shown: view.open && list.far
        strong: list.missed > 0
        label: list.missed === 1 ? "1 new message" : list.missed > 1 ? list.missed + " new messages" : "Jump to latest"
        onClicked: view.toNewest()
    }
    // Which search result this is, with the way to the next ones.
    Rectangle {
        id: stepper
        visible: view.open && view.resultIndex >= 0
        anchors.horizontalCenter: list.horizontalCenter
        y: list.y + 10
        z: 3
        width: stepRow.width + 12
        height: 36
        radius: 18
        color: Theme.card
        border.width: 1
        border.color: Theme.border
        MouseArea { anchors.fill: parent }
        Row {
            id: stepRow
            x: 6
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            component Step: IconButton { width: 28; height: 28; radius: 14; iconSize: 14; stroke: 1.8 }
            Step { icon: "back"; label: "Newer result (Shift+F3)"; enabled: view.resultIndex > 0; onClicked: view.resultStep(-1) }
            Text {
                height: 28
                leftPadding: 4
                rightPadding: 4
                verticalAlignment: Text.AlignVCenter
                text: "Result " + (view.resultIndex + 1) + " of " + view.resultCount + (Hub.moreResults ? "+" : "")
                color: Theme.text
                font.pixelSize: 12
                font.family: Theme.boldFont
                font.weight: Font.DemiBold
            }
            Step { icon: "back"; rotated: true; label: "Older result (F3)"; enabled: view.resultIndex < view.resultCount - 1 || Hub.moreResults; onClicked: view.resultStep(1) }
            Step { icon: "x"; label: "End search"; iconSize: 12; onClicked: view.resultsDone() }
        }
    }

    DropArea {
        anchors.fill: list
        enabled: view.open
        onDropped: drop => {
            if (drop.hasUrls) composer.stage(drop.urls);  // shown in the message box, sent with Send
            drop.accept();
        }
        Rectangle {
            anchors.fill: parent
            anchors.margins: 10
            radius: 12
            visible: parent.containsDrag
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
            border.width: 2
            border.color: Theme.accent
            Text { anchors.centerIn: parent; text: "Drop to add"; color: Theme.accent; font.pixelSize: 15; font.family: Theme.boldFont; font.weight: Font.DemiBold }
        }
    }

    Composer {
        id: composer
        visible: view.open
        anchors.bottom: parent.bottom
        width: parent.width
        conversations: view.conversations
        replyTo: view.replyTo
        onCancelReply: view.replyTo = null
        onSent: { view.replyTo = null; view.toNewest(); }
        onEmojiRequested: emoji.open()
        onScheduleRequested: (text, convId, replyId) => {
            picker.editId = 0;
            picker.convId = convId;
            picker.replyId = replyId;
            picker.title = "Schedule Message";
            picker.okLabel = "Schedule";
            picker.open(text, 0, false);
        }
    }

    EmojiPicker {
        id: emoji
        z: 50
        gap: composer.height + 4
        onPicked: e => composer.insertText(e)
        onClosed: composer.focusInput()
    }
    DetailsPanel {
        id: details
        objectName: "details"
        z: 60
        anchors.right: parent.right
        width: Math.min(320, parent.width)
        height: parent.height
        menu: view.menu
        onClosed: view.focusComposer()
        onPhotosRequested: (items, id) => view.photosRequested(items, id)
        onMessageRequested: id => Hub.revealMessage(id)
    }
    Shortcut { sequence: "Escape"; enabled: details.shown && !details.pickingZone && view.visible && !view.covered; onActivated: details.close() }
    property bool covered: false  // something in the window is over this view, and Esc belongs to it

    SchedulePicker {
        id: picker
        property real editId: 0
        property int convId: 0
        property int replyId: 0
        onAccepted: (text, ms) => {
            if (editId) Hub.editScheduled(editId, text, ms);
            else Hub.schedule(text, convId, replyId, ms);
        }
        // A new message was scheduled: the composer's box clears and a reply ends. (Edits leave the box alone.)
        onSaved: if (!editId) composer.scheduled()
        onVisibleChanged: if (!visible) view.focusComposer()
    }
}
