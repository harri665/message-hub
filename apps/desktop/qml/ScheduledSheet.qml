pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// Every message waiting to be sent, in all chats.
Sheet {
    id: p
    title: "Scheduled Messages"
    signal openRequested(string tid)
    onShownChanged: if (shown) Hub.refreshAllScheduled()

    Text {
        visible: Hub.allScheduled.length === 0
        width: parent.width
        wrapMode: Text.Wrap
        text: "Nothing is scheduled. Write a message and choose the clock to send it later."
        color: Theme.text2
        font.pixelSize: 13
        bottomPadding: 8
    }
    Repeater {
        model: Hub.allScheduled
        delegate: Rectangle {
            id: item
            required property var modelData
            readonly property bool failed: modelData.status === "failed"
            readonly property bool sending: modelData.status === "sending"
            width: parent.width
            height: body.height + 24
            radius: 10
            color: Theme.ctrl
            Column {
                id: body
                x: 12
                y: 12
                width: parent.width - 24
                spacing: 6
                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: "To " + item.modelData.title
                    color: Theme.text
                    font.family: Theme.boldFont
                    font.weight: Font.DemiBold
                    font.pixelSize: 13
                }
                Text { width: parent.width; wrapMode: Text.Wrap; textFormat: Text.PlainText; maximumLineCount: 6; elide: Text.ElideRight; text: item.modelData.text; color: Theme.text; font.pixelSize: 13 }
                Text {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: item.failed ? (item.modelData.error || "Not sent") : item.sending ? "Sending…" : "Sends " + Hub.sendsLabel(item.modelData.sendMs)
                    color: item.failed ? Theme.danger : Theme.text2
                    font.pixelSize: 11
                }
                Row {
                    width: parent.width
                    layoutDirection: Qt.RightToLeft
                    spacing: 8
                    PillButton { label: "Open Chat"; onClicked: { p.shown = false; p.openRequested(item.modelData.tid); } }
                    PillButton { label: item.failed ? "Try Again" : "Send Now"; busy: item.sending; onClicked: Hub.sendScheduledNow(item.modelData.id) }
                    PillButton { label: item.failed ? "Discard" : "Cancel Message"; danger: true; busy: item.sending; onClicked: Hub.cancelScheduled(item.modelData.id) }
                }
            }
        }
    }
}
