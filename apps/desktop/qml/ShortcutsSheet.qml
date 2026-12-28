pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

Sheet {
    id: p
    title: "Keyboard Shortcuts"
    Repeater {
        model: [
            { head: "Getting around" },
            { keys: "Ctrl+K", what: "Search people and messages" },
            { keys: "Ctrl+Shift+F", what: "Search in the open conversation" },
            { keys: "Up / Down", what: "Go through the results from the search box" },
            { keys: "F3 / Shift+F3", what: "Next or previous result" },
            { keys: "Alt+Up / Alt+Down", what: "Previous or next conversation" },
            { keys: "Ctrl+N", what: "New message" },
            { keys: "Ctrl+I", what: "Conversation details" },
            { keys: "Ctrl+,", what: "Preferences" },
            { keys: "Ctrl+/", what: "This list" },
            { head: "Writing" },
            { keys: Hub.enterSends ? "Enter" : "Ctrl+Enter", what: "Send" },
            { keys: Hub.enterSends ? "Shift+Enter" : "Enter", what: "New line" },
            { keys: ":name", what: "Insert an emoji by name" },
            { keys: "Ctrl+E", what: "Emoji picker" },
            { keys: "Ctrl+V", what: "Add a copied picture or file" },
            { keys: "Esc", what: "Cancel a reply or a recording" },
            { head: "Photos" },
            { keys: "Left / Right", what: "Previous or next photo" },
            { keys: "+ / - / 0", what: "Zoom in, zoom out, fit" },
            { keys: "Ctrl+C / Ctrl+S", what: "Copy or save the photo" },
            { head: "Window" },
            { keys: "Ctrl+W", what: "Close (keeps running for notifications)" },
            { keys: "Ctrl+Q", what: "Quit" },
        ]
        delegate: Item {
            id: r
            required property var modelData
            width: parent.width
            height: modelData.head ? 20 : 22
            Text {
                visible: !!r.modelData.head
                anchors.bottom: parent.bottom
                text: r.modelData.head ?? ""
                color: Theme.text2
                font.family: Theme.boldFont
                font.weight: Font.DemiBold
                font.pixelSize: 11
            }
            Text { anchors.verticalCenter: parent.verticalCenter; text: r.modelData.what ?? ""; color: Theme.text; font.pixelSize: 13 }
            Rectangle {
                visible: !!r.modelData.keys
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: keyText.implicitWidth + 14
                height: 20
                radius: 5
                color: Theme.ctrl
                border.width: 1
                border.color: Theme.border
                Text { id: keyText; anchors.centerIn: parent; text: r.modelData.keys ?? ""; color: Theme.text; font.pixelSize: 11 }
            }
        }
    }
}
