pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

Rectangle {
    id: side
    required property Window window
    required property Menu menu
    signal opened()
    signal composeRequested()
    signal preferencesRequested()
    signal shortcutsRequested()
    signal scheduledRequested()
    function searchIn(title) { search.text = "in: \"" + title.replace(/"/g, "") + "\" "; search.focusEnd(); }
    function compose() { side.composeRequested(); }
    color: Theme.bar

    readonly property bool searching: Hub.filter.trim().length > 0
    // The search result that is open in the chat (-1 for none), and going to another one.
    property int resultAt: -1
    property bool wantNext: false
    property bool wasSearching: false
    property int placeRow: 0      // the first chat in view when the search began
    property string placeTid
    function backToPlace() {
        list.positionViewAtBeginning();
        if (Hub.currentTid === placeTid) { if (placeRow > 0) list.positionViewAtIndex(placeRow, ListView.Beginning); return; }
        for (let k = 0; k < list.count; ++k) if (Hub.threads.get(k).tid === Hub.currentTid) { list.positionViewAtIndex(k, ListView.Contain); break; }
    }
    function openResult(i, keepFocus) {
        const n = Hub.results.count;
        if (i < 0) return;
        if (i >= n) { if (Hub.moreResults) { wantNext = true; Hub.loadMoreResults(); } return; }
        const r = Hub.results.get(i);
        resultAt = i;
        if (keepFocus) Hub.openThread(r.tid); else side.open(r.tid);
        Hub.revealMessage(Number(r.messageId));
        Qt.callLater(side.showResult);
    }
    function showResult() {
        const it = list.footerItem && list.footerItem.resultItem ? list.footerItem.resultItem(resultAt) : null;
        if (!it) return;
        const y = it.mapToItem(list, 0, 0).y;
        if (y < 0) list.contentY += y - 8;
        else if (y + it.height > list.height) list.contentY += y + it.height - list.height + 8;
    }
    function stepResult(d, keepFocus) { if (searching) openResult(resultAt < 0 ? 0 : resultAt + d, keepFocus); }
    function endSearch() { search.text = ""; }
    Connections {
        target: Hub
        function onFilterChanged() {
            side.resultAt = -1;
            side.wantNext = false;
            // A search starts at its top; closing it goes back to where the list was, or to the chat it opened.
            const on = Hub.filter.trim().length > 0;
            if (on && !side.wasSearching) { side.placeRow = Math.max(0, list.indexAt(list.width / 2, list.contentY + 4)); side.placeTid = Hub.currentTid; }
            side.wasSearching = on;
            Qt.callLater(on ? list.positionViewAtBeginning : side.backToPlace);
        }
        function onSearchChanged() { if (side.wantNext && !Hub.searchBusy) { side.wantNext = false; if (side.resultAt + 1 < Hub.results.count) side.openResult(side.resultAt + 1, false); } }
    }
    function focusSearch() { search.focusField(); }
    function open(tid) { Hub.openThread(tid); side.opened(); }
    // Alt+Up / Alt+Down: next or previous conversation.
    function step(d) {
        const n = Hub.threads.count;
        if (!n) return;
        let i = -1;
        for (let k = 0; k < n; ++k) if (Hub.threads.get(k).tid === Hub.currentTid) { i = k; break; }
        i = Math.max(0, Math.min(n - 1, i + d));
        open(Hub.threads.get(i).tid);
        list.positionViewAtIndex(i, ListView.Contain);
    }

    DragHandler { target: null; onActiveChanged: if (active) side.window.startSystemMove() }

    TrafficLights { x: 18; y: 19; window: side.window; visible: Platform.windowControls === "mac" }

    // Settings: the window glass option (saved in the app's config), the version and updates.
    Item {
        id: gear
        z: 20
        // Without traffic lights the top-left is free: the gear takes it, clear of the window buttons on the right.
        x: Platform.windowControls === "mac" ? side.width - width - 8 : 12
        y: 12
        width: 26
        height: 26
        Rectangle {
            anchors.fill: parent
            radius: 6
            color: gearMa.containsMouse ? Theme.ctrl : "transparent"
        }
        Glyph {
            anchors.centerIn: parent
            name: "gear"
            width: 15
            height: 15
            stroke: 1.4
            color: gearMa.containsMouse ? Theme.text : Theme.text2
        }
        // An update is downloaded and waiting: a dot on the gear, as on MacShell's settings.
        Rectangle {
            x: parent.width - 8
            y: 2
            width: 7
            height: 7
            radius: 3.5
            color: Theme.accent
            visible: Updater.state === "ready"
        }
        MouseArea {
            id: gearMa
            anchors.fill: parent
            hoverEnabled: true
            onClicked: side.openSettings()
        }
        Tip { text: "Settings"; on: gearMa.containsMouse; alignRight: Platform.windowControls === "mac" }
    }
    // New message: beside the gear (towards the middle of the header).
    Item {
        id: newBtn
        z: 20
        x: Platform.windowControls === "mac" ? gear.x - width - 4 : gear.x + gear.width + 4
        y: 12
        width: 26
        height: 26
        Rectangle { anchors.fill: parent; radius: 6; color: newMa.containsMouse ? Theme.ctrl : "transparent" }
        Glyph { anchors.centerIn: parent; name: "plus"; width: 15; height: 15; stroke: 1.6; color: newMa.containsMouse ? Theme.text : Theme.text2 }
        MouseArea { id: newMa; anchors.fill: parent; hoverEnabled: true; onClicked: side.compose() }
        Tip { text: "New message (Ctrl+N)"; on: newMa.containsMouse; alignRight: Platform.windowControls === "mac" }
    }
    function openSettings() {
        const p = gear.mapToItem(side.menu, 0, gear.height + 4);
        const items = [
            { label: "Preferences…", icon: "gear", detail: "Ctrl+,", action: () => side.preferencesRequested() },
            { label: "Scheduled Messages…", icon: "clock", detail: Hub.allScheduled.length ? String(Hub.allScheduled.length) : "", action: () => side.scheduledRequested() },
            { label: "Keyboard Shortcuts…", icon: "info", detail: "Ctrl+/", action: () => side.shortcutsRequested() },
            { label: "Hub", header: true },
            { label: "Hub Settings…", icon: "open", detail: "Opens in the browser", action: () => Hub.openHubSettings() },
        ];
        // Today's Cloudflare AI use: this hub's (whose it is) and what's left of the account's shared daily allowance.
        // Both open the hub's Settings, which has the details. Refreshed on every open, so the next open is current.
        const ai = Hub.aiUsage;
        Hub.refreshAiUsage();
        if (ai && ai.limit) {
            const n = v => Number(v).toLocaleString(Qt.locale(), "f", 0);
            items.push({ label: "AI today", header: true });
            items.push({ label: ai.owner ? "Used by " + ai.owner : "Used by this hub", detail: n(ai.hubUsed) + " Neurons", action: () => Hub.openHubSettings() });
            items.push({ label: ai.accountKnown ? "Left on account" : "Left (this hub only)", detail: n(ai.remaining) + " of " + n(ai.limit), action: () => Hub.openHubSettings() });
        }
        items.push({ label: "Messages " + Updater.version, header: true });
        if (Updater.enabled) items.push(side.updateItem());
        // Closing the window keeps the app running for notifications; this ends it for real (Ctrl+Q does the same).
        items.push({ label: "Quit", icon: "x", detail: "Ctrl+Q", action: () => App.quit() });
        side.menu.open(p.x, p.y, items);
    }
    function updateItem() {
        switch (Updater.state) {
        case "ready": return { label: "Restart to Update", detail: Updater.available, action: () => Updater.restartNow() };
        case "downloading": return { label: "Downloading Update…", detail: Updater.progress + "%", action: () => {} };
        case "checking": return { label: "Checking for Updates…", action: () => {} };
        default: return { label: "Check for Updates", detail: Updater.state === "current" ? "Up to date" : Updater.state === "error" ? "Couldn't check" : "", action: () => Updater.check() };
        }
    }

    // Connection state: a quiet dot, as in MacShell's menus.
    Row {
        x: Platform.windowControls === "mac" ? newBtn.x - 6 - width : newBtn.x + newBtn.width + 8
        y: 18
        spacing: 6
        visible: !Hub.online
        Rectangle { width: 7; height: 7; radius: 3.5; color: "#FF9F0A"; anchors.verticalCenter: parent.verticalCenter }
        Text { text: "Connecting…"; color: Theme.text2; font.pixelSize: 11 }
    }

    SearchField {
        id: search
        z: 10  // its suggestions float over the list
        x: 12
        y: 48
        width: parent.width - 24
        text: Hub.filter
        onTextChanged: Hub.filter = text
        onEscaped: side.forceActiveFocus()
        onStepped: d => side.stepResult(d, true)
        onAccepted: {
            if (side.resultAt >= 0) side.openResult(side.resultAt, false);
            else if (list.count > 0 && side.searching) side.open(Hub.threads.get(0).tid);
            else side.openResult(0, false);
        }
    }

    SidebarExtras {
        id: extras
        y: search.y + search.height + 8
        width: parent.width
    }

    ListView {
        id: list
        x: 0
        y: extras.y + extras.height + 10
        width: parent.width
        height: parent.height - y
        clip: true
        model: Hub.threads
        reuseItems: true
        cacheBuffer: 400
        boundsBehavior: Flickable.StopAtBounds
        footer: side.searching ? resultsFooter : null
        // The Archived row (inbox) or the way back (archived list); hidden while searching.
        header: Column {
          width: list.width
          // Rows that appear here after the list has loaded must not end up hidden above it.
          onHeightChanged: if (list.contentY < 8 && !list.moving) Qt.callLater(list.positionViewAtBeginning)
          Item {
            width: list.width
            height: !side.searching && (Hub.showArchived || Hub.archivedCount > 0) ? 44 : 0
            visible: height > 0
            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                radius: 10
                color: archMa.containsMouse ? Theme.ctrl : "transparent"
            }
            Glyph {
                x: 22
                anchors.verticalCenter: parent.verticalCenter
                name: Hub.showArchived ? "back" : "archive"
                width: 16
                height: 16
                stroke: 1.5
                color: Theme.text2
            }
            Text {
                x: 50
                anchors.verticalCenter: parent.verticalCenter
                text: "Archived"
                color: Theme.text
                font.family: Theme.boldFont
                font.weight: Font.DemiBold
                font.pixelSize: 13
            }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 22
                anchors.verticalCenter: parent.verticalCenter
                visible: !Hub.showArchived
                text: (Hub.archivedUnread > 0 ? Hub.archivedUnread + " unread  " : "") + Hub.archivedCount
                color: Theme.text2
                font.pixelSize: 12
            }
            MouseArea {
                id: archMa
                anchors.fill: parent
                hoverEnabled: true
                onClicked: Hub.setShowArchived(!Hub.showArchived)
            }
          }
          Text {
            visible: side.searching && list.count > 0
            height: visible ? 28 : 0
            x: 18
            topPadding: 8
            text: "Conversations"
            color: Theme.text2
            font.family: Theme.boldFont
            font.weight: Font.DemiBold
            font.pixelSize: 11
          }
          // Messages waiting to be sent, in any chat.
          Item {
            width: list.width
            height: !side.searching && !Hub.showArchived && Hub.allScheduled.length > 0 ? 40 : 0
            visible: height > 0
            readonly property bool failed: Hub.allScheduled.some(s => s.status === "failed")
            id: schedRow
            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                radius: 10
                color: schedMa.containsMouse ? Theme.ctrl : "transparent"
            }
            Glyph { x: 22; anchors.verticalCenter: parent.verticalCenter; name: "clock"; width: 16; height: 16; stroke: 1.5; color: Theme.text2 }
            Text { x: 50; anchors.verticalCenter: parent.verticalCenter; text: "Scheduled"; color: Theme.text; font.family: Theme.boldFont; font.weight: Font.DemiBold; font.pixelSize: 13 }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 22
                anchors.verticalCenter: parent.verticalCenter
                text: schedRow.failed ? "Not sent" : Hub.allScheduled.length
                color: schedRow.failed ? Theme.danger : Theme.text2
                font.pixelSize: 12
            }
            MouseArea { id: schedMa; anchors.fill: parent; hoverEnabled: true; onClicked: side.scheduledRequested() }
          }
        }
        delegate: ThreadRow {
            id: threadRow
            width: list.width
            onClicked: { side.resultAt = -1; side.open(tid); }
            onContextRequested: (x, y) => {
                const p = threadRow.mapToItem(side.menu, x, y);
                const archived = Hub.showArchived;
                const tid = threadRow.tid;
                const items = [];
                if (threadRow.unread > 0) items.push({ label: "Mark as Read", icon: "check", action: () => Hub.markThreadRead(tid) });
                else items.push({ label: "Mark as Unread", icon: "unread", action: () => Hub.markUnread(tid) });
                if (!archived) items.push({ label: threadRow.pinned ? "Unpin" : "Pin", icon: "pin", action: () => Hub.pinThread(tid, !threadRow.pinned) });
                if (threadRow.muted) items.push({ label: "Unmute", icon: "bell", action: () => Hub.muteThread(tid, false, 0) });
                else items.push({ label: "Mute", header: true },
                                { label: "For 8 Hours", icon: "clock", action: () => Hub.muteThread(tid, true, 8) },
                                { label: "For 1 Week", icon: "clock", action: () => Hub.muteThread(tid, true, 24 * 7) },
                                { label: "Always", icon: "muted", action: () => Hub.muteThread(tid, true, 0) });
                items.push({ line: true }, { label: archived ? "Unarchive" : "Archive", icon: "archive", action: () => Hub.archiveThread(tid, !archived) });
                side.menu.open(p.x, p.y, items);
            }
        }
        // Thread rows animate into their new place when a message moves a chat to the top.
        move: Transition { enabled: !side.searching; NumberAnimation { properties: "y"; duration: 180; easing.type: Easing.OutCubic } }
        displaced: Transition { enabled: !side.searching; NumberAnimation { properties: "y"; duration: 180; easing.type: Easing.OutCubic } }

        Text {
            anchors.centerIn: parent
            visible: list.count === 0 && !side.searching
            text: Hub.showArchived ? "No archived conversations" : Hub.inboxFilter === "unread" ? "You're all caught up."
                : Hub.inboxFilter !== "all" ? "No conversations here." : "No conversations yet"
            color: Theme.text3
            font.pixelSize: 13
        }
    }

    ScrollThumb { view: list }

    Component {
        id: resultsFooter
        Column {
            width: list.width
            function resultItem(i) { return found.itemAt(i); }
            Item {
                width: parent.width
                height: 34
                Text {
                    x: 18
                    y: 13
                    text: Hub.results.count ? "Messages" : Hub.searchBusy ? "Searching messages…" : "No messages found"
                    color: Theme.text2
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    font.pixelSize: 11
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 20
                    y: 13
                    visible: Hub.results.count > 0
                    text: Hub.results.count + (Hub.moreResults ? "+" : "")
                    color: Theme.text3
                    font.pixelSize: 11
                }
            }
            Repeater {
                id: found
                model: Hub.results
                delegate: SearchResult {
                    width: list.width
                    selected: side.resultAt === index
                    opacity: Hub.searchBusy && !Hub.moreResults ? 0.55 : 1
                    onClicked: side.openResult(index, false)
                }
            }
            Item {
                width: parent.width
                height: visible ? 40 : 0
                visible: Hub.moreResults && Hub.results.count > 0
                PillButton { anchors.centerIn: parent; label: "Show More"; busy: Hub.searchBusy; onClicked: Hub.loadMoreResults() }
            }
            AiResults {
                width: list.width
                visible: Hub.aiOn && Hub.filter.trim().length >= 3
                onOpened: (tid, messageId) => { side.resultAt = -1; side.open(tid); Hub.revealMessage(messageId); }
            }
        }
    }
}
