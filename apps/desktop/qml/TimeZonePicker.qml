pragma ComponentBehavior: Bound
import QtQuick
import MessageHub

// A search box over the list of time zones. Arrow keys and Enter, or a click, pick one.
Column {
    id: p
    property string current
    property bool busy: false
    property var zones: []
    property string error: ""
    property bool loading: true
    signal picked(string id)
    spacing: 6

    function label(id) { return id.replace(/_/g, " "); }
    // The same rules as the web app's findZones(): whole words of a place or country first, then the starts of words.
    readonly property var found: {
        const words = field.text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().split(/[\s_\/,]+/).filter(w => w);
        if (!words.length) return zones;
        const tiers = [[], [], []];
        for (const z of zones) {
            const places = z.search.split(" ");
            const all = (z.search + " " + z.name + " " + z.offset).toLowerCase();
            if (words.every(w => places.indexOf(w) >= 0)) tiers[0].push(z);
            else if (words.every(w => places.some(x => x.startsWith(w)))) tiers[1].push(z);
            else if (words.every(w => all.indexOf(w) >= 0)) tiers[2].push(z);
        }
        return tiers[0].concat(tiers[1], tiers[2]);
    }
    // Opens at the zone that is set; typing goes back to the best match.
    // Later, because the list goes back to its first row when it gets the new zones.
    onFoundChanged: Qt.callLater(show)
    function show() {
        list.currentIndex = field.text ? 0 : Math.max(0, found.findIndex(z => z.id === current));
        list.positionViewAtIndex(list.currentIndex, field.text ? ListView.Beginning : ListView.Center);
    }
    function pick(i) { if (!busy && found[i]) picked(found[i].id); }

    Component.onCompleted: { field.editor.forceActiveFocus(); Hub.loadTimeZones(); }
    Connections {
        target: Hub
        function onTimeZonesReady(zones, error) { p.loading = false; p.error = error; p.zones = zones; }
    }

    Field {
        id: field
        width: parent.width
        placeholder: "Search for a city or country"
        onAccepted: p.pick(list.currentIndex)
        editor.Keys.onUpPressed: list.decrementCurrentIndex()
        editor.Keys.onDownPressed: list.incrementCurrentIndex()
        editor.Accessible.name: "Search time zones"
    }
    Text {
        width: parent.width
        wrapMode: Text.Wrap
        visible: text.length > 0
        text: p.error ? "Could not load the time zones. " + p.error : p.loading ? "Loading…"
            : p.found.length ? "" : "No time zone matches. Try the nearest big city or the country."
        color: Theme.text2
        font.pixelSize: 12
    }
    Item {
        width: parent.width
        height: 240
        visible: p.found.length > 0
        ListView {
            id: list
            anchors.fill: parent
            clip: true
            model: p.found
            boundsBehavior: Flickable.StopAtBounds
            highlightMoveDuration: 0
            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                width: list.width
                height: 40
                radius: 8
                color: ListView.isCurrentItem ? Theme.ctrlSel : rowMa.containsMouse ? Theme.ctrl : "transparent"
                Accessible.role: Accessible.ListItem
                Accessible.name: p.label(modelData.id) + ", " + modelData.name
                Column {
                    x: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - offset.width - 24
                    Text { width: parent.width; elide: Text.ElideRight; text: p.label(row.modelData.id); color: Theme.text; font.pixelSize: 13 }
                    Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name; color: Theme.text2; font.pixelSize: 11 }
                }
                Text {
                    id: offset
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.offset
                    color: Theme.text2
                    font.pixelSize: 11
                }
                MouseArea { id: rowMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: p.pick(row.index) }
            }
        }
        ScrollThumb { view: list; x: parent.width - width }
    }
}
