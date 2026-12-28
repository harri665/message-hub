pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// Under the word search when the hub's AI features are on: messages that match by meaning, and an answer on request.
Column {
    id: ai
    signal opened(string tid, var messageId)
    readonly property var answer: Hub.aiAnswer
    readonly property var sources: answer.sources ?? []
    property bool showSources: false
    onAnswerChanged: showSources = false
    bottomPadding: 14

    component Note: Text {
        x: 18
        width: ai.width - 36
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        color: Theme.text2
        font.pixelSize: 12
        bottomPadding: 6
    }
    component Hit: Item {
        id: hit
        required property var modelData
        property bool numbered: false
        width: ai.width
        height: body.y + body.height + 9
        Rectangle { anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; radius: 10; color: hitMa.containsMouse ? Theme.ctrl : "transparent" }
        Text {
            x: 18
            y: 8
            width: hitTime.x - x - 6
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: (hit.numbered ? "[" + hit.modelData.n + "] " : "") + hit.modelData.title
            color: Theme.text
            font.family: Theme.boldFont
            font.weight: Font.DemiBold
            font.pixelSize: 13
        }
        Text { id: hitTime; x: parent.width - width - 20; y: 9; text: hit.modelData.time; color: Theme.text2; font.pixelSize: 12 }
        Text {
            id: body
            x: 18
            y: 27
            width: parent.width - 38
            text: hit.modelData.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: Theme.text2
            font.pixelSize: 12
        }
        Accessible.role: Accessible.Button
        Accessible.name: modelData.title + ": " + modelData.text
        MouseArea { id: hitMa; anchors.fill: parent; hoverEnabled: true; onClicked: ai.opened(hit.modelData.tid, hit.modelData.messageId) }
    }

    Item {
        width: parent.width
        height: 44
        Text { x: 18; anchors.verticalCenter: parent.verticalCenter; text: "By meaning"; color: Theme.text2; font.family: Theme.boldFont; font.weight: Font.DemiBold; font.pixelSize: 11 }
        PillButton {
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            label: Hub.aiAsking ? "Asking\u2026" : "Ask AI"
            busy: Hub.aiAsking
            onClicked: Hub.askAi()
        }
    }

    // The answer, with its [1] [2] citations as links to the messages they came from.
    Rectangle {
        visible: !!ai.answer.text
        x: 12
        width: ai.width - 24
        height: answerCol.height + 20
        radius: 10
        color: Theme.ctrl
        Column {
            id: answerCol
            x: 10
            y: 10
            width: parent.width - 20
            spacing: 8
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                textFormat: Text.StyledText
                color: Theme.text
                linkColor: Theme.accent
                font.pixelSize: 13
                text: String(ai.answer.text ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/\n/g, "<br>")
                    .replace(/\[(\d+)\]/g, (all, n) => ai.sources.some(s => s.n === Number(n)) ? "<a href=\"" + n + "\">[" + n + "]</a>" : all)
                onLinkActivated: link => {
                    const s = ai.sources.find(x => x.n === Number(link));
                    if (s) ai.opened(s.tid, s.messageId);
                }
                HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
            }
            Text {
                visible: ai.sources.length > 0
                text: (ai.showSources ? "Hide " : "Show ") + (ai.sources.length === 1 ? "the conversation" : "the " + ai.sources.length + " conversations") + " it used"
                color: Theme.accent
                font.pixelSize: 12
                MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: ai.showSources = !ai.showSources }
            }
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: "AI answer" + (ai.answer.model ? " (" + ai.answer.model + ")" : "") + ". Check the messages before relying on it."
                color: Theme.text3
                font.pixelSize: 11
            }
        }
    }
    Note { visible: !!ai.answer.error; text: ai.answer.error ?? "" }
    Repeater { model: ai.showSources ? ai.sources : []; delegate: Hit { numbered: true } }
    Item { width: 1; height: 8; visible: !!ai.answer.text }

    Note {
        visible: text.length > 0
        text: Hub.aiSearching ? "Searching by meaning\u2026" : Hub.aiSearchError.length ? Hub.aiSearchError
            : !Hub.aiHits.length ? "Nothing close in meaning yet. Messages are indexed in the background." : ""
    }
    Repeater { model: Hub.aiHits; delegate: Hit {} }
}
