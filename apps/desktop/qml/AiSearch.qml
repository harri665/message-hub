pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// Under the word search, when the hub has AI features: messages that match the search text by meaning, and an answer
// from the messages on request (Ask AI), with its [1] [2] citations as links to the messages they came from.
Column {
    id: ai
    // Opens a chat at a message (the sidebar does it, so the window shows the chat).
    signal openRequested(string tid, real messageId)
    property bool sourcesOpen: false  // "From N conversations" expanded (kept by the sidebar, the list rebuilds this)
    signal sourcesToggled()
    readonly property var answer: Hub.aiAnswer

    // A matching message: the chat's name, when, and the text around it.
    component HitRow: Item {
        id: hit
        required property var modelData
        width: ai.width
        height: snippet.y + snippet.height + 10
        Rectangle {
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            radius: 10
            color: hitMa.containsMouse ? Theme.ctrl : "transparent"
        }
        Text {
            id: hitTitle
            x: 28
            y: 10
            width: parent.width - x - hitTime.implicitWidth - 26
            text: hit.modelData.title
            color: Theme.text
            elide: Text.ElideRight
            font.family: Theme.boldFont
            font.weight: Font.DemiBold
            font.pixelSize: 13
        }
        Text {
            id: hitTime
            anchors.right: parent.right
            anchors.rightMargin: 20
            anchors.baseline: hitTitle.baseline
            text: hit.modelData.time
            color: Theme.text2
            font.pixelSize: 12
        }
        Text {
            id: snippet
            x: 28
            anchors.top: hitTitle.bottom
            anchors.topMargin: 2
            width: parent.width - x - 20
            text: hit.modelData.snippet
            color: Theme.text2
            font.pixelSize: 12
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            lineHeight: 1.05
        }
        Rectangle {
            anchors.bottom: parent.bottom
            x: 28
            width: parent.width - x - 8
            height: 1
            color: Theme.sep
        }
        MouseArea {
            id: hitMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: ai.openRequested(hit.modelData.tid, hit.modelData.messageId)
        }
    }

    // A quiet line: status, an error, nothing found.
    component Note: Text {
        x: 18
        width: ai.width - 36
        topPadding: 2
        bottomPadding: 6
        color: Theme.text3
        font.pixelSize: 12
        wrapMode: Text.Wrap
    }

    // "By meaning", with Ask AI on the right.
    Item {
        width: ai.width
        height: 38
        Text {
            x: 18
            anchors.verticalCenter: askBtn.verticalCenter
            text: "By meaning"
            color: Theme.text2
            font.family: Theme.boldFont
            font.weight: Font.DemiBold
            font.pixelSize: 11
        }
        Rectangle {
            id: askBtn
            anchors.right: parent.right
            anchors.rightMargin: 14
            y: 12
            width: askRow.implicitWidth + 20
            height: 22
            radius: 11
            color: askMa.containsMouse && !Hub.aiAsking ? Theme.ctrlSel : Theme.ctrl
            Accessible.role: Accessible.Button
            Accessible.name: "Ask AI: an answer from your messages, with the messages it used"
            Row {
                id: askRow
                anchors.centerIn: parent
                spacing: 5
                Glyph { name: "sparkles"; width: 11; height: 11; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                Text {
                    text: Hub.aiAsking ? "Asking…" : "Ask AI"
                    color: Hub.aiAsking ? Theme.text2 : Theme.text
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    font.pixelSize: 11
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            MouseArea {
                id: askMa
                anchors.fill: parent
                hoverEnabled: true
                enabled: !Hub.aiAsking
                cursorShape: Qt.PointingHandCursor
                onClicked: Hub.askAi()
            }
        }
    }

    Note { visible: !!Hub.aiAnswerError; text: Hub.aiAnswerError; color: Theme.danger }

    // The answer.
    Rectangle {
        id: card
        visible: !!ai.answer.html
        x: 12
        width: ai.width - 24
        height: visible ? cardCol.height + 20 : 0
        radius: 10
        color: Theme.ctrl
        Column {
            id: cardCol
            x: 12
            y: 10
            width: parent.width - 24
            spacing: 8
            Text {
                id: answerText
                width: parent.width
                text: ai.answer.html ?? ""
                textFormat: Text.StyledText
                color: Theme.text
                linkColor: Theme.accent
                font.pixelSize: 13
                wrapMode: Text.Wrap
                lineHeight: 1.1
                onLinkActivated: link => {
                    const p = link.split(":");  // cite:<tid>:<messageId>
                    if (p[0] === "cite") ai.openRequested(p[1], Number(p[2]));
                }
                HoverHandler { cursorShape: answerText.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
            }
            // "From N conversations": the messages the answer used.
            Item {
                visible: !!ai.answer.sourcesLabel
                width: parent.width
                height: 18
                Glyph {
                    id: chevron
                    anchors.verticalCenter: parent.verticalCenter
                    name: "back"
                    width: 10
                    height: 10
                    stroke: 1.6
                    color: Theme.text2
                    rotation: ai.sourcesOpen ? 270 : 180
                }
                Text {
                    anchors.left: chevron.right
                    anchors.leftMargin: 5
                    anchors.verticalCenter: parent.verticalCenter
                    text: ai.answer.sourcesLabel ?? ""
                    color: Theme.text2
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    font.pixelSize: 12
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ai.sourcesToggled() }
            }
            Column {
                visible: ai.sourcesOpen
                x: -12
                width: parent.width + 24
                Repeater {
                    model: ai.sourcesOpen ? ai.answer.sources : []
                    delegate: HitRow { width: card.width }
                }
            }
            Text {
                width: parent.width
                text: ai.answer.note ?? ""
                color: Theme.text3
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }
        }
    }
    Item { width: 1; height: card.visible ? 8 : 0 }

    // The matches.
    Note {
        visible: Hub.meaningState !== "done" || Hub.meaningHits.length === 0
        text: Hub.meaningState === "error" ? Hub.meaningError
            : Hub.meaningState === "done" ? "Nothing close in meaning yet. Messages are indexed in the background."
            : "Searching by meaning…"
    }
    Repeater {
        model: Hub.meaningState === "done" ? Hub.meaningHits : []
        delegate: HitRow {}
    }
}
