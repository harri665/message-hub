import QtQuick
import MessageHub

// What time it is in a zone, kept right by the minute. Does nothing without a zone.
QtObject {
    id: c
    property string zone
    property var now: ({})  // see Hub.theirTime()
    readonly property bool known: !!now.time
    readonly property string dayNote: now.day ? " (" + now.day + ")" : ""
    function tick() {
        now = Hub.theirTime(zone);
        if (zone) timer.interval = 60020 - Date.now() % 60000;
        timer.running = zone.length > 0;
    }
    onZoneChanged: tick()
    Component.onCompleted: tick()
    property Timer timer: Timer { onTriggered: c.tick() }
    // After the computer slept, the timer is late: catch up when the window is used again.
    property Connections back: Connections { target: Hub; function onWindowActiveChanged() { c.tick(); } }
    property Connections look: Connections { target: Theme; function onChanged() { c.tick(); } }  // the 24-hour clock setting
}
