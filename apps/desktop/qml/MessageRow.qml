pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

Item {
    id: row
    required property int index
    required property string key
    required property var id
    required property bool fromMe
    required property string kind
    required property string html
    required property string body
    required property bool jumbo
    required property string time
    required property string service
    required property string senderName
    required property bool showName
    required property string separator
    required property bool tail
    required property string statusText
    required property bool failed
    required property bool pending
    required property var attachments
    required property var reactions
    required property string replyName
    required property string replyBody
    required property var replyId
    required property string newLabel  // "3 new messages" above the first one that was unread
    required property bool unsent
    required property bool edited
    required property string network
    property real flashId: 0
    readonly property bool flash: flashId !== 0 && Number(id) === flashId
    signal imageRequested(var id)  // a photo was clicked: the window shows it in the image viewer
    property bool group: false

    signal replyRequested(var id, string name, string body)
    // entries: the menu's rows; reactions: { choices, mine, pick } for the row of reactions on top, or null.
    signal menuRequested(Item item, real x, real y, var entries, var reactions)

    readonly property real side: 14
    readonly property real indent: group && !fromMe ? 36 : 0
    readonly property real maxBubble: Math.min(width * 0.66, 520)
    readonly property color svcColor: service === "whatsapp" ? Theme.whatsapp : (service === "imessage" ? Theme.accent : Theme.sms)
    readonly property bool hasReactions: reactions && reactions.length > 0

    height: col.height + (tail ? 8 : 2)

    readonly property bool canAct: !pending && kind !== "system"
    // The reactions this message's service can send, with mine marked; null when it can't take one.
    function reactionSet() {
        if (!row.canAct || row.unsent) return null;
        const choices = Hub.reactionChoices(row.network);
        if (!choices.length) return null;
        let mine = "";
        for (const r of row.reactions) if (r.fromMe) mine = r.emoji;
        return { choices: choices, mine: mine, pick: emoji => Hub.react(row.id, emoji) };
    }
    function reply() { row.replyRequested(row.id, row.fromMe ? "You" : row.senderName, row.body); }
    // Right-click: the reactions on top, then Reply, Copy and the attachments.
    function openMenu(item, x, y) {
        const entries = [];
        if (row.canAct) entries.push({ label: "Reply", action: () => row.reply() });
        if (row.body && !row.unsent) entries.push({ label: "Copy", action: () => Hub.copyWithNotice(row.body, "Copied") });
        const link = row.unsent ? null : (row.body || "").match(/(https?:\/\/|www\.)[^\s<>"]+[^\s<>".,;:!?)\]']/i);
        if (link) entries.push({ label: "Copy Link", action: () => Hub.copyWithNotice(/^http/i.test(link[0]) ? link[0] : "https://" + link[0], "Link copied") });
        for (const a of row.attachments) {
            const name = a.filename || "Attachment";
            const shown = name.length > 32 ? name.slice(0, 18) + "…" + name.slice(-12) : name;
            entries.push({ label: "Open " + shown, action: () => Hub.openAttachment(a.id, a.filename || "") });
            entries.push({ label: "Save " + shown + " As…", action: () => Hub.saveAttachment(a.id, a.filename || "", a.mime || "") });
        }
        const reacts = row.reactionSet();
        if (entries.length || reacts) row.menuRequested(item, x, y, entries, reacts);
    }

    Column {
        id: col
        width: parent.width

        Item {
            width: parent.width
            height: visible ? 34 : 0
            visible: row.newLabel.length > 0
            Rectangle { x: row.side; y: 20; width: parent.width - row.side * 2; height: 1; color: Theme.accent; opacity: 0.5 }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 10
                width: newText.implicitWidth + 20
                height: 20
                radius: 10
                color: Theme.accent
                Text { id: newText; anchors.centerIn: parent; text: row.newLabel; color: "white"; font.family: Theme.boldFont; font.weight: Font.DemiBold; font.pixelSize: 11 }
            }
        }

        Text {
            width: parent.width
            visible: row.separator.length > 0
            horizontalAlignment: Text.AlignHCenter
            topPadding: 14
            bottomPadding: 8
            text: row.separator
            color: Theme.text2
            font.family: Theme.boldFont
            font.weight: Font.DemiBold
            font.pixelSize: 11
        }

        // System notices ("Name named the conversation ...")
        Text {
            width: parent.width
            visible: row.kind === "system"
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            leftPadding: 40
            rightPadding: 40
            topPadding: 4
            bottomPadding: 4
            text: row.body
            color: Theme.text2
            font.pixelSize: 11
        }

        Text {
            x: row.side + row.indent + 12
            visible: row.showName && row.kind !== "system"
            text: row.senderName
            color: Theme.text2
            font.pixelSize: 11
            topPadding: 2
            bottomPadding: 2
        }

        Item {
            id: line
            visible: row.kind !== "system"
            width: parent.width
            height: stack.height + (row.hasReactions ? 12 : 0)

            Avatar {
                x: row.side
                anchors.bottom: parent.bottom
                size: 28
                visible: row.group && !row.fromMe && row.tail
                initials: {
                    const p = row.senderName.replace(/[^\p{L}\p{N}\s]/gu, "").trim().split(/\s+/);
                    return p[0] ? String(p[0][0] + (p.length > 1 ? p[p.length - 1][0] : "")).toUpperCase() : "#";
                }
            }

            Column {
                id: stack
                y: row.hasReactions ? 12 : 0
                x: row.fromMe ? parent.width - row.side - width : row.side + row.indent
                width: Math.max(bubble.visible ? bubble.width : 0, atts.width, unsentText.visible ? unsentText.width : 0, linkCard.width)
                spacing: 3

                Column {
                    id: atts
                    spacing: 3
                    width: childrenRect.width
                    Repeater {
                        model: row.attachments
                        delegate: Item {
                            id: att
                            required property var modelData
                            readonly property bool isImage: (modelData.mime || "").startsWith("image/")
                            width: loader.width
                            height: loader.height
                            x: row.fromMe ? atts.width - width : 0
                            Loader { id: loader; sourceComponent: att.isImage ? imageAtt : fileAtt }

                    Component {
                        id: imageAtt
                        Item {
                            id: imgItem
                            readonly property var a: att.modelData
                            readonly property real dpr: Screen.devicePixelRatio
                            // The picture's size in pixels, best source first: what was decoded (always upright, so it
                            // also fixes photos the hub reported sideways), what an earlier look at it found (so a row
                            // keeps its height when it scrolls back), the size the hub reported. Unknown: 4:3.
                            readonly property size known: Hub.knownImageSize(a.id)
                            readonly property size px: photo.natural.width > 0 ? photo.natural
                                : known.width > 0 ? known
                                : a.width > 0 && a.height > 0 ? Qt.size(a.width, a.height) : Qt.size(0, 0)
                            readonly property bool sized: px.width > 0
                            // Small WebP pictures are stickers: shown small, with no frame.
                            readonly property bool sticker: a.mime === "image/webp" && sized && Math.max(px.width, px.height) <= 512
                            readonly property real maxW: sticker ? 170 : Math.min(280, row.maxBubble)
                            readonly property real maxH: sticker ? 170 : 360
                            // Real size on screen (never enlarged), then shrunk to fit the box, keeping the aspect.
                            readonly property real lw: sized ? px.width / dpr : maxW
                            readonly property real lh: sized ? px.height / dpr : maxW * 0.75
                            readonly property real k: Math.min(1, maxW / lw, maxH / lh)
                            width: Math.max(40, Math.round(lw * k))
                            height: Math.max(40, Math.round(lh * k))
                            property int attempt: 0
                            Accessible.role: Accessible.Graphic
                            Accessible.name: a.description || a.filename || "Photo"
                            Connections {
                                target: photo
                                function onStatusChanged() { if (photo.status === Image.Ready) Hub.noteImageSize(imgItem.a.id, photo.natural.width, photo.natural.height); }
                            }
                            Rectangle {
                                anchors.fill: parent
                                radius: 16
                                color: Theme.ctrl
                                visible: photo.status !== Image.Ready && !imgItem.sticker
                                Column {
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Glyph { anchors.horizontalCenter: parent.horizontalCenter; name: "photo"; color: Theme.text3; width: 22; height: 22 }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: photo.status === Image.Error ? "Photo unavailable · Retry" : ""
                                        color: Theme.text2
                                        font.pixelSize: 11
                                    }
                                }
                            }
                            RoundedImage {
                                id: photo
                                anchors.fill: parent
                                radius: imgItem.sticker ? 0 : 16
                                // Decoded for the biggest box the photo can have (sharp at any device pixel ratio),
                                // not for its own size, which depends on the photo.
                                decodeSize: Qt.size(Math.ceil(imgItem.maxW * imgItem.dpr), Math.ceil(imgItem.maxH * imgItem.dpr))
                                source: "image://att/" + imgItem.a.id + (imgItem.attempt ? "?retry=" + imgItem.attempt : "")
                            }
                            Rectangle {
                                visible: imgItem.a.mime === "image/gif" && photo.status === Image.Ready
                                x: 8
                                y: parent.height - height - 8
                                width: gifLabel.implicitWidth + 12
                                height: 18
                                radius: 9
                                color: Qt.rgba(0, 0, 0, 0.55)
                                Text { id: gifLabel; anchors.centerIn: parent; text: "GIF"; color: "white"; font.pixelSize: 10; font.family: Theme.boldFont; font.weight: Font.DemiBold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton) row.openMenu(imgItem, mouse.x, mouse.y);
                                    else if (photo.status === Image.Error) imgItem.attempt++;
                                    else row.imageRequested(imgItem.a.id);
                                }
                            }
                        }
                    }

                    Component {
                        id: fileAtt
                        Rectangle {
                            id: chip
                            readonly property var a: att.modelData
                            width: Math.min(row.maxBubble, Math.max(180, label.implicitWidth + 60))
                            height: 46
                            radius: 14
                            color: row.fromMe ? row.svcColor : Theme.bubbleIn
                            Glyph { x: 12; anchors.verticalCenter: parent.verticalCenter; name: "file"; width: 20; height: 20; color: row.fromMe ? "white" : Theme.text2 }
                            Column {
                                x: 42
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 54
                                Text { id: label; width: parent.width; elide: Text.ElideMiddle; text: chip.a.filename || "Attachment"; color: row.fromMe ? "white" : Theme.text; font.pixelSize: 13 }
                                Text {
                                    text: {
                                        const n = chip.a.size || 0;
                                        const size = n < 1024 ? (n ? n + " B" : "") : n < 1048576 ? Math.round(n / 1024) + " KB" : (n / 1048576).toFixed(1) + " MB";
                                        const kind = (chip.a.mime || "").split("/")[0];
                                        return [kind === "video" ? "Video" : kind === "audio" ? "Audio" : "File", size].filter(s => s).join(" · ");
                                    }
                                    color: row.fromMe ? Qt.rgba(1, 1, 1, 0.75) : Theme.text2
                                    font.pixelSize: 11
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => mouse.button === Qt.RightButton ? row.openMenu(chip, mouse.x, mouse.y) : Hub.openAttachment(chip.a.id, chip.a.filename || "")
                            }
                        }
                    }
                        }
                    }
                }

                Rectangle {
                    id: bubble
                    // With a link card, the bubble keeps only the words around the link (and goes away if there are none).
                    visible: row.body.length > 0 && !row.unsent && !(linkCard.shown && linkCard.restHtml.length === 0)
                    x: row.fromMe ? stack.width - width : 0
                    readonly property real pad: 12
                    width: Math.min(row.maxBubble, Math.max(msg.implicitWidth + pad * 2, quote.visible ? quote.implicitWidth + pad * 2 : 0, 36))
                    height: inner.height
                    radius: 18
                    color: row.jumbo ? "transparent" : (row.fromMe ? row.svcColor : Theme.bubbleIn)
                    opacity: row.pending && !row.failed ? 0.7 : 1
                    border.width: row.flash ? 2 : 0
                    border.color: Theme.accent
                    Behavior on border.width { NumberAnimation { duration: 250 } }

                    Column {
                        id: inner
                        width: parent.width
                        topPadding: row.jumbo ? 0 : 7
                        bottomPadding: row.jumbo ? 0 : 7

                        Item {
                            id: quote
                            visible: row.replyBody.length > 0
                            width: parent.width
                            height: visible ? quoteCol.height + 6 : 0
                            implicitWidth: Math.min(row.maxBubble - 24, Math.max(quoteName.implicitWidth, quoteBody.implicitWidth) + 12)
                            // A click on the quote shows the message it answers.
                            TapHandler { enabled: Number(row.replyId) > 0; onTapped: Hub.revealMessage(row.replyId) }
                            HoverHandler { cursorShape: Number(row.replyId) > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor }
                            Rectangle { x: bubble.pad; width: 2; height: quoteCol.height; radius: 1; color: row.fromMe ? Qt.rgba(1, 1, 1, 0.6) : Theme.text3 }
                            Column {
                                id: quoteCol
                                x: bubble.pad + 8
                                width: parent.width - bubble.pad * 2 - 8
                                Text { id: quoteName; text: row.replyName; color: row.fromMe ? Qt.rgba(1, 1, 1, 0.85) : Theme.text2; font.pixelSize: 11; font.family: Theme.boldFont; font.weight: Font.DemiBold; elide: Text.ElideRight; width: parent.width }
                                Text { id: quoteBody; text: row.replyBody; color: row.fromMe ? Qt.rgba(1, 1, 1, 0.75) : Theme.text2; font.pixelSize: 12; elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.Wrap; width: parent.width }
                            }
                        }

                        Text {
                            id: msg
                            x: row.jumbo ? 0 : bubble.pad
                            width: bubble.width - (row.jumbo ? 0 : bubble.pad * 2)
                            text: linkCard.shown ? linkCard.restHtml : row.html
                            textFormat: Text.StyledText
                            wrapMode: Text.Wrap
                            color: row.fromMe ? "white" : Theme.text
                            linkColor: row.fromMe ? "white" : Theme.accent
                            font.pixelSize: Math.round((row.jumbo ? 40 : 14) * Theme.textScale)
                            lineHeight: 1.05
                            onLinkActivated: link => Hub.openLink(link)
                            HoverHandler { cursorShape: msg.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        }
                        Text {
                            visible: row.edited
                            x: bubble.pad
                            text: "Edited"
                            color: row.fromMe ? Qt.rgba(1, 1, 1, 0.7) : Theme.text2
                            font.pixelSize: 10
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton
                        onClicked: mouse => row.openMenu(bubble, mouse.x, mouse.y)
                    }
                }

                LinkCard {
                    id: linkCard
                    x: row.fromMe ? stack.width - width : 0
                    messageId: row.id
                    wanted: row.kind === "text" && !row.unsent && /(https?:\/\/|www\.)\S/i.test(row.body)
                    whatsapp: row.network === "whatsapp"
                    fromMe: row.fromMe
                    tint: row.fromMe ? row.svcColor : Theme.bubbleIn
                    maxWidth: row.maxBubble
                    dimmed: row.pending && !row.failed
                    onMenuRequested: (x, y) => row.openMenu(linkCard, x, y)
                }

                Text {
                    id: unsentText
                    visible: row.unsent
                    x: row.fromMe ? stack.width - width : 0
                    text: (row.fromMe ? "You" : (row.senderName || "They")) + " unsent a message"
                    color: Theme.text3
                    font.italic: true
                    font.pixelSize: 12
                    topPadding: 4
                    bottomPadding: 4
                }
            }

            // React and Reply beside the message while the pointer is over it (the same as its right-click menu).
            HoverHandler { id: hover }
            Row {
                id: actions
                visible: hover.hovered && !row.pending
                layoutDirection: row.fromMe ? Qt.RightToLeft : Qt.LeftToRight
                spacing: 4
                x: row.fromMe ? stack.x - width - 8 : stack.x + stack.width + 8
                y: stack.y + stack.height - height - 2
                Repeater {
                    model: [{ label: "React", react: true }, { label: "Reply", react: false }]
                    delegate: Rectangle {
                        id: pill
                        required property var modelData
                        visible: row.canAct && !modelData.react || (row.canAct && modelData.react && !row.unsent && Hub.reactionChoices(row.network).length > 0)
                        width: pillText.implicitWidth + 16
                        height: 22
                        radius: 11
                        color: pillMa.containsMouse ? Theme.ctrlSel : Theme.ctrl
                        Text { id: pillText; anchors.centerIn: parent; text: pill.modelData.label; color: Theme.text2; font.pixelSize: 11 }
                        MouseArea {
                            id: pillMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (pill.modelData.react) row.menuRequested(pill, 0, pill.height + 4, [], row.reactionSet());
                                else row.reply();
                            }
                        }
                    }
                }
                // When it was sent.
                Text { height: 22; verticalAlignment: Text.AlignVCenter; text: row.time; color: Theme.text2; font.pixelSize: 11 }
            }

            // Tapbacks / reactions, pinned to the bubble's top corner.
            Row {
                visible: row.hasReactions
                spacing: -4
                x: row.fromMe ? stack.x - width + 14 : stack.x + stack.width - 14
                y: 0
                Repeater {
                    model: row.reactions
                    delegate: Rectangle {
                        required property var modelData
                        width: 24
                        height: 24
                        radius: 12
                        color: modelData.fromMe ? Theme.accent : (Theme.dark ? "#48484A" : "#DCDCE0")
                        border.width: 2
                        border.color: Theme.base
                        Text { anchors.centerIn: parent; text: parent.modelData.emoji; font.pixelSize: 12 }
                    }
                }
            }
        }

        Text {
            visible: row.statusText.length > 0
            width: parent.width - row.side - 4
            horizontalAlignment: Text.AlignRight
            text: row.failed ? row.statusText + " · Click to Try Again" : row.statusText
            color: row.failed ? Theme.danger : Theme.text2
            font.pixelSize: 11
            font.family: row.failed ? Theme.boldFont : Theme.font
            font.weight: row.failed ? Font.DemiBold : Font.Normal
            topPadding: 3
            MouseArea { anchors.fill: parent; enabled: row.failed; cursorShape: Qt.PointingHandCursor; onClicked: Hub.retry(row.key) }
        }
    }
}
