pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import MessageHub

// The in-app photo viewer: the photo large over a dimmed window. Esc or a click on the dim area closes it, the arrow
// keys (or the arrows on screen) step through the other photos of the chat, scrolling or pinching zooms, dragging pans a
// zoomed photo, a double click toggles between fit and 100%.
FocusScope {
    id: v
    objectName: "imageViewer"
    anchors.fill: parent
    visible: opacity > 0
    opacity: shown ? 1 : 0
    z: 90  // under the window buttons (z 101) and the context menu (z 1000)
    Behavior on opacity { NumberAnimation { duration: 140 } }

    property bool shown: false
    property var items: []   // [{ id, filename, mime, width, height }], oldest first
    property int index: -1
    readonly property var item: index >= 0 && index < items.length ? items[index] : null
    signal closed()
    signal messageRequested(var id)  // show the message this photo came with

    readonly property real dpr: Screen.devicePixelRatio
    readonly property bool isGif: item && item.mime === "image/gif"

    // ---- what is shown ----
    // The picture's size in pixels: the full-size copy once loaded, else the small one that is already on screen in the
    // chat, else what the hub reported. Zoom 1 is 100% (one picture pixel per screen pixel).
    readonly property size natPx: full.status === Image.Ready ? Qt.size(full.implicitWidth, full.implicitHeight)
        : anim.status === Image.Ready ? Qt.size(anim.implicitWidth, anim.implicitHeight)
        : thumb.status === Image.Ready ? Qt.size(thumb.implicitWidth, thumb.implicitHeight)
        : item && item.width > 0 && item.height > 0 ? Qt.size(item.width, item.height) : Qt.size(0, 0)
    // Reference size (the thumbnail and the full copy differ in pixels but not in shape): the full copy's real pixels.
    property real fullW: 0
    property real fullH: 0
    readonly property real aspect: natPx.height > 0 ? natPx.width / natPx.height : 1
    readonly property real areaW: Math.max(50, width - 140)
    readonly property real areaH: Math.max(50, stage.height - 16)
    // Zoom (1 = 100%). Until the user zooms, the photo fits the window.
    readonly property real logicalW: (fullW > 0 ? fullW : Math.max(natPx.width, 1)) / dpr
    readonly property real logicalH: logicalW / aspect
    readonly property real fitZoom: Math.min(areaW / logicalW, areaH / logicalH, 3)
    property real userZoom: 0
    readonly property real zoom: userZoom > 0 ? userZoom : fitZoom
    readonly property real maxZoom: Math.max(8, fitZoom * 2)
    property real panX: 0
    property real panY: 0
    readonly property real drawW: logicalW * zoom
    readonly property real drawH: logicalH * zoom

    function open(id) {
        const list = [];
        const m = Hub.messages;
        for (let i = m.count - 1; i >= 0; --i) {  // the model runs newest first
            for (const a of (m.get(i).attachments || []))
                if ((a.mime || "").startsWith("image/")) list.push({ id: a.id, messageId: m.get(i).id, who: m.get(i).fromMe ? "You" : (m.get(i).senderName || Hub.current.title || ""), when: m.get(i).stamp, filename: a.filename || "", mime: a.mime || "", description: a.description || "", width: a.width || 0, height: a.height || 0 });
        }
        openItems(list, id);
    }
    // Photos from elsewhere (the details panel), oldest first.
    function openItems(list, id) {
        const at = list.findIndex(a => Number(a.id) === Number(id));
        if (at < 0) return;
        items = list;
        show(at);
        shown = true;
        v.forceActiveFocus();
    }
    function show(i) {
        if (i < 0 || i >= items.length) return;
        index = i;
        resetView();
        swap.restart();
        fullW = 0;
        fullH = 0;
        if (isGif) Hub.fetchOriginal(item.id);
        else animSource = "";
    }
    readonly property string fileName: item ? (item.filename || item.name || "") : ""
    function copy() { if (item) { Hub.copyImage(item.id); copied.restart(); } }
    function save() { if (item) Hub.saveAttachment(item.id, fileName, item.mime || ""); }
    Timer { id: copied; interval: 1600 }
    function resetView() { userZoom = 0; panX = 0; panY = 0; }
    function step(d) { show(index + d); }
    function close() {
        if (!shown) return;
        shown = false;
        closed();
    }
    function clampPan() {
        const mx = Math.max(0, (drawW - stage.width) / 2), my = Math.max(0, (drawH - stage.height) / 2);
        panX = Math.max(-mx, Math.min(mx, panX));
        panY = Math.max(-my, Math.min(my, panY));
    }
    // Zoom so that the picture point under (px, py) (in the stage) stays there.
    function zoomAt(z, px, py) {
        const nz = Math.max(Math.min(fitZoom, 1), Math.min(maxZoom, z));
        const f = nz / zoom;
        const rx = px - stage.width / 2 - panX, ry = py - stage.height / 2 - panY;
        userZoom = nz;
        panX = px - stage.width / 2 - rx * f;
        panY = py - stage.height / 2 - ry * f;
        clampPan();
    }
    function toggleZoom(px, py) {
        const atFit = userZoom <= 0 || Math.abs(zoom - fitZoom) < 0.01;
        if (atFit) zoomAt(fitZoom < 0.98 ? 1 : fitZoom * 2, px, py);
        else resetView();
    }
    onDrawWChanged: clampPan()
    onDrawHChanged: clampPan()

    property string animSource: ""
    Connections {
        target: Hub
        function onOriginalReady(id, url) { if (v.item && Number(id) === Number(v.item.id)) v.animSource = url; }
    }

    Keys.onPressed: event => {
        event.accepted = true;
        if (event.key === Qt.Key_Escape) v.close();
        else if (event.key === Qt.Key_Left) v.step(-1);
        else if (event.key === Qt.Key_Right) v.step(1);
        else if (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal) v.zoomAt(v.zoom * 1.25, stage.width / 2, stage.height / 2);
        else if (event.key === Qt.Key_Minus) v.zoomAt(v.zoom / 1.25, stage.width / 2, stage.height / 2);
        else if (event.key === Qt.Key_0) v.resetView();
        else if (event.key === Qt.Key_Home) v.show(0);
        else if (event.key === Qt.Key_End) v.show(v.items.length - 1);
        else if (event.key === Qt.Key_C && event.modifiers & Qt.ControlModifier) v.copy();
        else if (event.key === Qt.Key_S && event.modifiers & Qt.ControlModifier) v.save();
        else event.accepted = false;
    }

    // Dimmed window. A click anywhere outside the photo closes the viewer.
    Rectangle { anchors.fill: parent; color: Qt.rgba(0.04, 0.04, 0.05, 0.96); radius: Platform.windowRadius }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            const px = mouse.x - stage.x, py = mouse.y - stage.y;
            const cx = stage.width / 2 + v.panX, cy = stage.height / 2 + v.panY;
            const inside = Math.abs(px - cx) <= v.drawW / 2 && Math.abs(py - cy) <= v.drawH / 2;
            if (!inside) v.close();
        }
    }

    // The photo.
    Item {
        id: stage
        y: 56
        width: v.width
        height: Math.max(80, v.height - y - foot.height)
        clip: true

        Item {
            id: pic
            width: v.drawW
            height: v.drawH
            x: (stage.width - width) / 2 + v.panX
            y: (stage.height - height) / 2 + v.panY
            NumberAnimation on opacity { id: swap; from: 0.25; to: 1; duration: 160; running: false }

            // The small copy the chat already has, until the full-size one is there.
            Image {
                id: thumb
                anchors.fill: parent
                visible: full.status !== Image.Ready && anim.status !== Image.Ready
                asynchronous: true
                fillMode: Image.Stretch
                smooth: true
                source: v.item ? "image://att/" + v.item.id : ""
                sourceSize: Qt.size(Math.ceil(280 * v.dpr), Math.ceil(360 * v.dpr))
            }
            // The full-size file. Not kept in the image cache (it is big). If it can't be read (HEIC), the hub's large
            // converted copy shows instead.
            Image {
                id: full
                anchors.fill: parent
                visible: !v.isGif || anim.status !== Image.Ready
                asynchronous: true
                cache: false
                smooth: true
                mipmap: true
                fillMode: Image.Stretch
                source: v.item ? "image://att/" + v.item.id + "?full=" + (v.fallback ? "0" : "1") : ""
                sourceSize: v.fallback ? Qt.size(2560, 2560) : Qt.size(0, 0)
                onStatusChanged: {
                    if (status === Image.Ready) { v.fullW = implicitWidth; v.fullH = implicitHeight; }
                    else if (status === Image.Error && !v.fallback) v.fallback = true;
                }
            }
            // Animated GIFs play from the original file.
            AnimatedImage {
                id: anim
                anchors.fill: parent
                visible: status === Image.Ready
                asynchronous: true
                cache: false
                smooth: true
                playing: visible
                fillMode: Image.Stretch
                source: v.animSource
                onStatusChanged: if (status === Image.Ready) { v.fullW = implicitWidth; v.fullH = implicitHeight; }
            }
        }
        Text {
            anchors.centerIn: parent
            visible: full.status === Image.Error && thumb.status !== Image.Ready
            text: "Photo unavailable"
            color: "white"
            font.pixelSize: 14
        }

        // Zoom with the wheel or a touchpad's two-finger scroll and pinch.
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const dy = event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y * 2;
                v.zoomAt(v.zoom * Math.pow(1.0016, dy), point.position.x, point.position.y);
            }
        }
        PinchHandler {
            id: pinch
            target: null
            property real startZoom: 1
            onActiveChanged: if (active) startZoom = v.zoom
            onActiveScaleChanged: if (active) v.zoomAt(startZoom * activeScale, centroid.position.x, centroid.position.y)
        }
        DragHandler {
            id: drag
            target: null
            enabled: v.drawW > stage.width + 1 || v.drawH > stage.height + 1
            cursorShape: active ? Qt.ClosedHandCursor : Qt.ArrowCursor
            property real startX: 0
            property real startY: 0
            onActiveChanged: if (active) { startX = v.panX; startY = v.panY; }
            onTranslationChanged: if (active) { v.panX = startX + translation.x; v.panY = startY + translation.y; v.clampPan(); }
        }
        TapHandler {
            acceptedButtons: Qt.LeftButton
            onDoubleTapped: (point, button) => v.toggleZoom(point.position.x, point.position.y)
        }
    }

    property bool fallback: false
    onIndexChanged: fallback = false

    // ---- controls ----
    // Top: who sent it and when on the left, what can be done with it on the right.
    Item {
        width: parent.width
        height: 56
        DragHandler { target: null; onActiveChanged: if (active) v.Window.window.startSystemMove() }
        Column {
            x: 20
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, tools.x - x - 12)
            spacing: 1
            Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: v.item ? (v.item.who || v.fileName) : ""
                color: "white"
                font.pixelSize: 13
                font.family: Theme.boldFont
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: [v.item ? v.item.when : "", v.items.length > 1 ? (v.index + 1) + " of " + v.items.length : ""].filter(s => s).join("  ·  ")
                color: Qt.rgba(1, 1, 1, 0.65)
                font.pixelSize: 11
            }
        }
        Row {
            id: tools
            x: parent.width - width - (Platform.windowControls === "windows" ? 146 : 12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            component Tool: IconButton { width: 34; height: 34; light: true; iconSize: 17; tipRight: true }
            Tool { icon: "minus"; label: "Zoom out (-)"; onClicked: v.zoomAt(v.zoom / 1.25, stage.width / 2, stage.height / 2) }
            Text {
                width: 44
                height: 34
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: v.userZoom > 0 ? Math.round(v.zoom * 100) + "%" : "Fit"
                color: "white"
                font.pixelSize: 12
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: v.toggleZoom(stage.width / 2, stage.height / 2) }
            }
            Tool { icon: "plus"; label: "Zoom in (+)"; onClicked: v.zoomAt(v.zoom * 1.25, stage.width / 2, stage.height / 2) }
            Item { width: 8; height: 1 }
            Tool { icon: "chat"; label: "Show in chat"; visible: !!v.item && !!v.item.messageId; onClicked: { const id = v.item.messageId; v.close(); v.messageRequested(id); } }
            Tool { icon: copied.running ? "check" : "copy"; label: copied.running ? "Copied" : "Copy (Ctrl+C)"; onClicked: v.copy() }
            Tool { icon: "save"; label: "Save As… (Ctrl+S)"; onClicked: v.save() }
            Tool { icon: "open"; label: "Open in default app"; onClicked: if (v.item) Hub.openAttachment(v.item.id, v.fileName) }
            Tool { icon: "x"; label: "Close (Esc)"; onClicked: v.close() }
        }
    }

    // Bottom: what the hub's AI saw in the photo, and the chat's other photos.
    Column {
        id: foot
        anchors.bottom: parent.bottom
        width: parent.width
        topPadding: 8
        bottomPadding: 12
        spacing: 8
        Text {
            visible: text.length > 0
            x: 40
            width: parent.width - 80
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: v.item && v.item.description ? v.item.description : ""
            color: Qt.rgba(1, 1, 1, 0.75)
            font.pixelSize: 12
        }
        ListView {
            id: film
            visible: v.items.length > 1
            width: Math.min(contentWidth, parent.width - 40)
            anchors.horizontalCenter: parent.horizontalCenter
            height: 52
            orientation: ListView.Horizontal
            spacing: 6
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: v.items
            currentIndex: v.index
            onCurrentIndexChanged: Qt.callLater(() => film.positionViewAtIndex(film.currentIndex, ListView.Center))
            // The wheel goes along the strip.
            WheelHandler { onWheel: event => film.contentX = Math.max(0, Math.min(film.contentWidth - film.width, film.contentX - (event.angleDelta.y || event.angleDelta.x))) }
            delegate: Item {
                id: frame
                required property var modelData
                required property int index
                readonly property bool on: v.index === index
                width: 52
                height: 52
                opacity: on || frameMa.containsMouse ? 1 : 0.5
                Behavior on opacity { NumberAnimation { duration: 120 } }
                Rectangle { anchors.fill: parent; radius: 9; color: "transparent"; border.width: 2; border.color: frame.on ? "white" : "transparent" }
                Rectangle { anchors.fill: parent; anchors.margins: 4; radius: 6; color: Qt.rgba(1, 1, 1, 0.1) }
                RoundedImage { anchors.fill: parent; anchors.margins: 4; radius: 6; source: v.shown ? "image://att/" + frame.modelData.id : ""; decodeSize: Qt.size(320, 320) }
                MouseArea { id: frameMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: v.show(frame.index) }
            }
        }
    }

    // Side arrows.
    component Arrow: Rectangle {
        id: arrow
        property int dir: 1
        signal clicked()
        width: 44
        height: 44
        radius: 22
        color: area.containsMouse ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(1, 1, 1, 0.16)
        Glyph {
            anchors.centerIn: parent
            name: "back"
            width: 20
            height: 20
            color: "white"
            stroke: 2
            rotation: arrow.dir > 0 ? 180 : 0
        }
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: arrow.clicked() }
    }
    Arrow {
        x: 18
        y: stage.y + (stage.height - height) / 2
        visible: v.index > 0
        dir: -1
        onClicked: v.step(-1)
    }
    Arrow {
        x: parent.width - width - 18
        y: stage.y + (stage.height - height) / 2
        visible: v.index >= 0 && v.index < v.items.length - 1
        dir: 1
        onClicked: v.step(1)
    }
}
