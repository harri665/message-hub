pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// How the app looks and types on this computer. The hub's own settings are on its web page.
Sheet {
    id: p
    title: "Preferences"
    signal shortcutsRequested()

    component Choice: Column {
        id: c
        property string label
        property string note
        property alias options: seg.options
        property alias value: seg.value
        signal picked(var key)
        width: parent ? parent.width : 0
        spacing: 5
        Text { text: c.label; color: Theme.text; font.pixelSize: 13; font.family: Theme.boldFont; font.weight: Font.DemiBold }
        Segmented { id: seg; width: parent.width; onPicked: key => c.picked(key) }
        Text { visible: text.length > 0; width: parent.width; wrapMode: Text.Wrap; text: c.note; color: Theme.text2; font.pixelSize: 11; bottomPadding: 6 }
    }

    Choice {
        label: "Appearance"
        note: Theme.schemeMode === "auto" ? (Theme.hasShell ? "Follows MacShell." : "Follows the system.") : ""
        options: [{ key: "auto", label: "Automatic" }, { key: "light", label: "Light" }, { key: "dark", label: "Dark" }]
        value: Theme.schemeMode
        onPicked: key => Theme.schemeMode = key
    }
    Choice {
        label: "Message text"
        options: [{ key: 0.9, label: "Small" }, { key: 1, label: "Default" }, { key: 1.15, label: "Large" }, { key: 1.3, label: "Larger" }]
        value: Theme.textScale
        onPicked: key => Theme.textScale = key
    }
    Choice {
        label: "Window glass"
        note: Theme.glassMode !== "auto" ? "" : "Automatic follows " + (Theme.hasShell ? "MacShell" : "the system") + " (now " + (Theme.autoGlass ? "on" : "off") + ")."
        options: [{ key: "auto", label: "Automatic" }, { key: "on", label: "On" }, { key: "off", label: "Off" }]
        value: Theme.glassMode
        onPicked: key => Theme.glassMode = key
    }
    Choice {
        label: "Enter key"
        note: Hub.enterSends ? "Shift+Enter starts a new line." : "Ctrl+Enter sends the message."
        options: [{ key: true, label: "Sends the message" }, { key: false, label: "Starts a new line" }]
        value: Hub.enterSends
        onPicked: key => Hub.enterSends = key
    }
    Row {
        spacing: 8
        PillButton { label: "Keyboard Shortcuts"; onClicked: { p.shown = false; p.shortcutsRequested(); } }
        PillButton { label: "Hub Settings (in the browser)"; onClicked: Hub.openHubSettings() }
    }
}
