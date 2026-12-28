pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

Window {
    id: win
    width: 1000
    height: 700
    minimumWidth: 660
    minimumHeight: 440
    visible: true
    title: Hub.unreadTotal > 0 ? "Messages (" + Hub.unreadTotal + ")" : "Messages"
    color: "transparent"
    flags: Qt.Window | Qt.FramelessWindowHint

    property bool composing: false  // the New Message view replaces the open conversation
    onActiveChanged: Hub.windowActive = active
    Component.onCompleted: Hub.windowActive = active
    // Closing frees the window and everything in it; the app keeps running small for notifications.
    onClosing: close => { close.accepted = false; App.closeWindow(); }

    Shortcut { sequence: "Ctrl+F"; onActivated: sidebar.focusSearch() }
    Shortcut { sequence: "Ctrl+K"; onActivated: sidebar.focusSearch() }
    Shortcut { sequence: "Ctrl+N"; onActivated: { win.composing = true; newMessage.focusTo(); } }
    Shortcut { sequence: "Ctrl+Shift+F"; enabled: win.chatOpen; onActivated: sidebar.searchIn(Hub.current.title ?? "") }
    Shortcut { sequence: "Ctrl+I"; enabled: win.chatOpen; onActivated: view.toggleDetails() }
    Shortcut { sequence: "Ctrl+E"; enabled: win.chatOpen; onActivated: view.openEmoji() }
    Shortcut { sequence: "Ctrl+,"; enabled: Hub.signedIn; onActivated: preferences.open() }
    Shortcut { sequence: "Ctrl+/"; onActivated: shortcuts.open() }
    readonly property bool chatOpen: Hub.signedIn && !composing && Hub.currentTid.length > 0
    function devOpen(what) {  // for `--dev ui`
        if (what === "preferences") preferences.open();
        else if (what === "shortcuts") shortcuts.open();
        else if (what === "scheduled") scheduledSheet.open();
        else if (what === "details") view.toggleDetails();
        else if (what === "emoji") view.openEmoji();
        else if (what === "newest") view.toNewest();
        else for (const s of [preferences, shortcuts, scheduledSheet]) s.close();
    }
    Shortcut { sequence: "Ctrl+W"; onActivated: win.close() }
    Shortcut { sequence: "Ctrl+Q"; onActivated: App.quit() }
    Shortcut { sequence: "Ctrl+R"; onActivated: Hub.refresh() }
    Shortcut { sequence: "Alt+Down"; onActivated: sidebar.step(1) }
    Shortcut { sequence: "Alt+Up"; onActivated: sidebar.step(-1) }
    Shortcut { sequence: "Ctrl+Tab"; onActivated: sidebar.step(1) }
    Shortcut { sequence: "Ctrl+Shift+Tab"; onActivated: sidebar.step(-1) }

    Rectangle {
        id: frame
        anchors.fill: parent
        radius: win.visibility === Window.Maximized ? 0 : Platform.windowRadius
        // With glass the sidebar and the conversation pane tint the compositor's glass each in their own strength.
        color: Theme.glass ? "transparent" : Theme.bg
        border.width: 1
        border.color: Theme.rim
        clip: true

        Sidebar {
            id: sidebar
            objectName: "sidebar"
            window: win
            menu: popup
            width: Math.round(Math.min(340, Math.max(260, win.width * 0.3)))
            height: parent.height
            visible: Hub.signedIn
            onOpened: { win.composing = false; view.focusComposer(); }
            onPreferencesRequested: preferences.open()
            onShortcutsRequested: shortcuts.open()
            onScheduledRequested: scheduledSheet.open()
            onComposeRequested: { win.composing = true; newMessage.focusTo(); }
        }
        Rectangle {
            x: sidebar.width
            width: 1
            height: parent.height
            color: Theme.sep
            visible: Hub.signedIn
        }
        ThreadView {
            id: view
            x: sidebar.width + 1
            width: parent.width - x - 1
            height: parent.height - 1
            window: win
            menu: popup
            visible: Hub.signedIn && !win.composing
            onImageRequested: id => viewer.open(id)
            onPhotosRequested: (items, id) => viewer.openItems(items, id)
            onSearchRequested: sidebar.searchIn(Hub.current.title ?? "")
            covered: viewer.shown || preferences.shown || shortcuts.shown || scheduledSheet.shown || Hub.approvalsOpen
        }
        NewMessage {
            id: newMessage
            x: view.x
            width: view.width
            height: view.height
            window: win
            visible: Hub.signedIn && win.composing
            onClosed: { win.composing = false; view.focusComposer(); }
        }
        Login {
            anchors.fill: parent
            window: win
            visible: !Hub.signedIn
        }

        Rectangle {
            id: toast
            anchors.horizontalCenter: view.horizontalCenter
            y: 62
            width: Math.min(toastText.implicitWidth + 28, 420)
            height: toastText.height + 14
            radius: height / 2
            color: Theme.danger
            opacity: Hub.error && Hub.signedIn ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 160 } }
            Text {
                id: toastText
                anchors.centerIn: parent
                width: Math.min(implicitWidth, 392)
                text: Hub.error
                color: "white"
                font.pixelSize: 12
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
            }
            Timer {
                running: toast.visible
                interval: 4500
                onTriggered: Hub.clearError()
            }
            MouseArea { anchors.fill: parent; onClicked: Hub.clearError() }
        }

        // A short confirmation ("Archived", with Undo), under the errors in importance: at the bottom, out of the way.
        Rectangle {
            id: note
            property bool canUndo: false
            property bool on: false
            anchors.horizontalCenter: view.horizontalCenter
            y: parent.height - height - 118
            z: 95
            width: noteRow.width + 32
            height: 34
            radius: 17
            color: Theme.dark ? "#48484A" : "#3A3A3C"
            opacity: on ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 160 } }
            Connections {
                target: Hub
                function onNotice(text, canUndo) { noteText.text = text; note.canUndo = canUndo; note.on = true; noteTimer.interval = canUndo ? 6000 : 2000; noteTimer.restart(); }
            }
            Timer { id: noteTimer; onTriggered: note.on = false }
            Row {
                id: noteRow
                anchors.centerIn: parent
                spacing: 14
                Text { id: noteText; color: "white"; font.pixelSize: 13 }
                Text {
                    visible: note.canUndo
                    text: "Undo"
                    color: "#64B5FF"
                    font.pixelSize: 13
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    MouseArea { anchors.fill: parent; anchors.margins: -8; cursorShape: Qt.PointingHandCursor; onClicked: { note.on = false; Hub.undoArchive(); } }
                }
            }
        }

        // With glass the window's edge catches the light, over the rim.
        GlassEdge {
            anchors.fill: parent
            visible: Theme.glass
            radius: frame.radius
            rim: Theme.edgeLight
            sheen: Theme.edgeSheen
        }

        ImageViewer {
            id: viewer
            onClosed: view.focusComposer()
        }

        Menu { id: popup }

        PreferencesSheet { id: preferences; onClosed: view.focusComposer(); onShortcutsRequested: shortcuts.open() }
        ShortcutsSheet { id: shortcuts; onClosed: view.focusComposer() }
        ScheduledSheet { id: scheduledSheet; onClosed: view.focusComposer(); onOpenRequested: tid => sidebar.open(tid) }
        ApprovalsPanel { visible: Hub.approvalsOpen && Hub.signedIn }

        // Windows: the caption buttons, flush in the top-right corner, over everything.
        CaptionButtons {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 1
            anchors.rightMargin: 1
            z: 101
            corner: frame.radius
            window: win
            visible: Platform.windowControls === "windows"
        }

        // Resize edges (the window has no frame of its own).
        MouseArea { x: parent.width - 10; y: parent.height - 10; width: 10; height: 10; z: 100; cursorShape: Qt.SizeFDiagCursor; onPressed: win.startSystemResize(Qt.BottomEdge | Qt.RightEdge) }
        MouseArea { x: parent.width - 5; y: 12; width: 5; height: parent.height - 24; z: 100; cursorShape: Qt.SizeHorCursor; onPressed: win.startSystemResize(Qt.RightEdge) }
        MouseArea { x: 0; y: 12; width: 5; height: parent.height - 24; z: 100; cursorShape: Qt.SizeHorCursor; onPressed: win.startSystemResize(Qt.LeftEdge) }
        MouseArea { x: 12; y: parent.height - 5; width: parent.width - 24; height: 5; z: 100; cursorShape: Qt.SizeVerCursor; onPressed: win.startSystemResize(Qt.BottomEdge) }
    }
}
