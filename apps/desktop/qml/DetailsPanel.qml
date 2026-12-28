pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// Who is in the open conversation, its settings, and the photos, videos, links and files shared in it.
Item {
    id: p
    required property Menu menu
    property bool shown: false
    signal closed()
    signal photosRequested(var items, var id)
    signal messageRequested(var id)
    readonly property var t: Hub.current
    readonly property string tid: Hub.currentTid

    property string kind: "image"
    property var items: []
    property bool more: false
    property bool loading: false
    property string error: ""
    property int offset: 0

    function open() { shown = true; load(true); }
    function close() { if (!shown) return; shown = false; closed(); }
    function load(fresh) {
        if (!tid) return;
        if (fresh) { items = []; offset = 0; more = false; }
        else offset += 40;
        error = "";
        loading = true;
        Hub.loadShared(tid, kind, offset);
    }
    onTidChanged: if (shown) { if (tid) load(true); else shown = false; }
    Connections {
        target: Hub
        enabled: p.shown
        function onSharedReady(tid, kind, offset, items, more, error) {
            if (tid !== p.tid || kind !== p.kind || offset !== p.offset) return;
            p.loading = false;
            p.error = error;
            p.items = offset ? p.items.concat(items) : items;
            p.more = more;
        }
    }

    clip: true
    visible: card.x < width
    Rectangle {
        id: card
        width: parent.width
        height: parent.height
        x: p.shown ? 0 : width
        Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        color: Theme.base
        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = true }
        Rectangle { width: 1; height: parent.height; color: Theme.sep }

        Text { x: 16; y: 18; text: "Details"; color: Theme.text; font.family: Theme.boldFont; font.weight: Font.DemiBold; font.pixelSize: 14 }
        PillButton {
            anchors.right: parent.right
            // Clear of the caption buttons, which sit over this corner on Windows.
            anchors.rightMargin: Platform.windowControls === "windows" ? 146 : 12
            y: 12
            label: "Done"
            onClicked: p.close()
        }

        Flickable {
            id: flick
            x: 16
            y: 52
            width: parent.width - 32
            height: parent.height - y
            contentHeight: col.height + 20
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: col
                width: flick.width
                spacing: 10
                Avatar {
                    anchors.horizontalCenter: parent.horizontalCenter
                    size: 72
                    photo: p.t.avatar ? "image://att/avatar/" + p.tid + "?v=" + p.t.avatar : ""
                    initials: {
                        const w = String(p.t.title ?? "").replace(/[^\p{L}\p{N}\s]/gu, "").trim().split(/\s+/);
                        return w[0] && w[0][0].toUpperCase() !== w[0][0].toLowerCase() ? String(w[0][0] + (w.length > 1 ? w[w.length - 1][0] : "")).toUpperCase() : "#";
                    }
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: p.t.title ?? ""
                    color: Theme.text
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    font.pixelSize: 16
                }
                Flow {
                    width: parent.width
                    spacing: 6
                    PillButton {
                        id: muteBtn
                        label: p.t.muted ? "Unmute" : "Mute"
                        onClicked: {
                            const tid = p.tid;
                            if (p.t.muted) { Hub.muteThread(tid, false, 0); return; }
                            const at = muteBtn.mapToItem(p.menu, 0, muteBtn.height + 4);
                            p.menu.open(at.x, at.y, [
                                { label: "For 8 Hours", action: () => Hub.muteThread(tid, true, 8) },
                                { label: "For 1 Week", action: () => Hub.muteThread(tid, true, 24 * 7) },
                                { label: "Always", action: () => Hub.muteThread(tid, true, 0) }]);
                        }
                    }
                    PillButton { visible: !p.t.archived; label: p.t.pinned ? "Unpin" : "Pin"; onClicked: Hub.pinThread(p.tid, !p.t.pinned) }
                    PillButton { label: p.t.archived ? "Unarchive" : "Archive"; onClicked: Hub.archiveThread(p.tid, !p.t.archived) }
                    PillButton { label: "Mark Unread"; onClicked: Hub.markUnread(p.tid) }
                }
                Text {
                    text: p.t.isGroup ? (p.t.members ?? []).length + " people" : "Contact"
                    color: Theme.text2
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    font.pixelSize: 11
                    topPadding: 6
                }
                Column {
                    width: parent.width
                    Repeater {
                        model: p.t.members ?? []
                        delegate: Rectangle {
                            id: member
                            required property var modelData
                            width: parent.width
                            height: 40
                            radius: 8
                            color: memberMa.containsMouse ? Theme.ctrl : "transparent"
                            Column {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 16
                                Text { width: parent.width; elide: Text.ElideRight; text: member.modelData.name || member.modelData.address; color: Theme.text; font.pixelSize: 13 }
                                Text { width: parent.width; elide: Text.ElideRight; visible: !!member.modelData.name; text: member.modelData.address; color: Theme.text2; font.pixelSize: 11 }
                            }
                            MouseArea { id: memberMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Hub.copyWithNotice(member.modelData.address, "Address copied") }
                        }
                    }
                }
                Segmented {
                    width: parent.width
                    options: [{ key: "image", label: "Photos" }, { key: "video", label: "Videos" }, { key: "link", label: "Links" }, { key: "file", label: "Files" }]
                    value: p.kind
                    onPicked: key => { p.kind = key; p.load(true); }
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    visible: text.length > 0
                    text: p.error ? "Could not load these. " + p.error : p.items.length ? "" : p.loading ? "Loading…"
                        : ({ image: "No photos yet.", video: "No videos yet.", link: "No links yet.", file: "No files yet." })[p.kind]
                    color: Theme.text2
                    font.pixelSize: 12
                }
                Grid {
                    visible: p.kind === "image"
                    columns: 3
                    spacing: 4
                    Repeater {
                        model: p.kind === "image" ? p.items : []
                        delegate: Rectangle {
                            id: tile
                            required property var modelData
                            width: Math.floor((flick.width - 8) / 3)
                            height: width
                            radius: 6
                            color: Theme.ctrl
                            clip: true
                            Image {
                                anchors.fill: parent
                                source: "image://att/" + tile.modelData.id
                                sourceSize: Qt.size(320, 320)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: p.photosRequested(p.items.slice().reverse(), tile.modelData.id) }
                        }
                    }
                }
                Column {
                    visible: p.kind !== "image"
                    width: parent.width
                    Repeater {
                        model: p.kind === "image" ? [] : p.items
                        delegate: Rectangle {
                            id: shared
                            required property var modelData
                            width: parent.width
                            height: 34
                            radius: 8
                            color: sharedMa.containsMouse ? Theme.ctrl : "transparent"
                            Text {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - when.width - 24
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: shared.modelData.name
                                color: p.kind === "link" ? Theme.accent : Theme.text
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: sharedMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: p.kind === "link" ? Hub.openLink(shared.modelData.url) : Hub.openAttachment(shared.modelData.id, shared.modelData.name)
                            }
                            // The date shows the message in the chat.
                            Text {
                                id: when
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: shared.modelData.when
                                color: whenMa.containsMouse ? Theme.accent : Theme.text2
                                font.pixelSize: 11
                                font.underline: whenMa.containsMouse
                                MouseArea { id: whenMa; anchors.fill: parent; anchors.margins: -6; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: p.messageRequested(shared.modelData.messageId) }
                            }
                        }
                    }
                }
                PillButton { visible: p.more; busy: p.loading; anchors.horizontalCenter: parent.horizontalCenter; label: p.loading ? "Loading…" : "Show More"; onClicked: p.load(false) }
            }
        }
        ScrollThumb { view: flick; x: parent.width - width }
    }
}
