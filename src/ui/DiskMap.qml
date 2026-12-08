pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Treemap.js" as Treemap

Item {
    id: diskMap

    required property color ink
    required property color muted
    required property color surface
    required property color borderColor
    required property color warningColor
    required property color hoverSurface
    required property var tileColors
    required property var formatSize

    property bool busy: false
    property var result: ({})
    // Folder results from the last 30 s, by path: opening a folder (or going back up) reuses them
    // instead of reading the disk again. The Scan button always reads it again.
    readonly property int reuseMs: 30000
    property var recent: ({})
    property real resultTime: 0
    property bool fromRecent: false
    property real now: Date.now()
    Timer { interval: 1000; repeat: true; running: diskMap.fromRecent && diskMap.visible; onTriggered: diskMap.now = Date.now() }
    function key(path) { return String(path || "").replace(/\/+$/, "") || "/" }
    signal scanRequested(string path)

    readonly property var rows: result.rows || []
    readonly property var tiles: {
        const shown = rows.filter(row => row.bytes > 0).slice(0, 23)
        const other = (result.total || 0) - shown.reduce((sum, row) => sum + row.bytes, 0)
        if (other > 0)
            shown.push({name: qsTr("Other entries"), bytes: other, directory: false})
        return Treemap.layout(shown, map.width, map.height, row => row.bytes)
    }

    function showResult(next) {
        result = next
        busy = false
        fromRecent = false
        resultTime = Date.now()
        if (next.path && !next.error && !next.partial) {
            const kept = {}
            for (const path of Object.keys(recent))
                if (resultTime - recent[path].time < reuseMs)
                    kept[path] = recent[path]
            kept[key(next.path)] = {result: next, time: resultTime}
            recent = kept
        }
        if (next.path)
            folder.text = next.path
    }

    // Opening a folder: reuse a result from the last 30 s, else scan. `rescan` always scans.
    function request(path, rescan) {
        if (busy)
            return
        const cached = path ? recent[key(path)] : null
        if (!rescan && cached && Date.now() - cached.time < reuseMs) {
            result = cached.result
            resultTime = cached.time
            fromRecent = true
            now = Date.now()
            folder.text = cached.result.path
            return
        }
        busy = true
        scanRequested(path)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 9

        RowLayout {
            Layout.fillWidth: true
            ActionButton {
                text: qsTr("Up")
                enabled: !diskMap.busy && Boolean(diskMap.result.parent)
                onClicked: diskMap.request(diskMap.result.parent)
            }
            TextField {
                id: folder
                Layout.fillWidth: true
                placeholderText: qsTr("Home folder")
                Accessible.name: qsTr("Folder to scan")
                selectByMouse: true
                onAccepted: diskMap.request(text)
            }
            ActionButton {
                text: diskMap.busy ? qsTr("Scanning…") : diskMap.result.path ? qsTr("Rescan") : qsTr("Scan")
                enabled: !diskMap.busy
                onClicked: diskMap.request(folder.text, true)
            }
        }

        Label {
            Layout.fillWidth: true
            color: diskMap.result.partial || diskMap.result.skipped || diskMap.result.error ? diskMap.warningColor : diskMap.muted
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: diskMap.result.error || (diskMap.result.path
                ? qsTr("%1 allocated across %2 entries%3%4")
                    .arg(diskMap.formatSize(diskMap.result.total)).arg(diskMap.result.count)
                    .arg(diskMap.result.partial ? qsTr(" · partial scan, open a smaller folder for a complete result") : "")
                    .arg(diskMap.result.skipped ? qsTr(" · %1 unreadable").arg(diskMap.result.skipped) : "")
                    + (diskMap.fromRecent ? qsTr(" · scanned %1 s ago").arg(Math.max(0, Math.round((diskMap.now - diskMap.resultTime) / 1000))) : "")
                : qsTr("Scan a folder to see what takes up space. Open a directory tile to drill down."))
        }

        Rectangle {
            id: map
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 140
            color: diskMap.surface
            border.color: diskMap.borderColor
            radius: 9
            clip: true

            Repeater {
                model: diskMap.tiles
                AbstractButton {
                    id: tile
                    required property var modelData
                    required property int index
                    readonly property var entry: modelData.row
                    x: modelData.x + 1
                    y: modelData.y + 1
                    width: Math.max(0, modelData.w - 2)
                    height: Math.max(0, modelData.h - 2)
                    hoverEnabled: true
                    padding: 6
                    Accessible.name: entry.name + ", " + diskMap.formatSize(entry.bytes)
                    activeFocusOnTab: entry.directory && !diskMap.busy
                    onClicked: {
                        if (entry.directory)
                            diskMap.request(entry.path)
                    }
                    ToolTip.visible: hovered
                    ToolTip.text: Accessible.name
                    background: Rectangle {
                        color: tile.hovered || tile.visualFocus ? diskMap.hoverSurface
                            : diskMap.tileColors[tile.index % diskMap.tileColors.length]
                        border.color: tile.visualFocus ? diskMap.ink : diskMap.borderColor
                        radius: 4
                    }
                    contentItem: Column {
                        visible: tile.width >= 58 && tile.height >= 30
                        spacing: 3
                        Label {
                            width: parent.width
                            text: tile.entry.name
                            textFormat: Text.PlainText
                            color: diskMap.ink
                            elide: Text.ElideRight
                            font.weight: Font.DemiBold
                        }
                        Label {
                            visible: tile.height >= 54
                            text: diskMap.formatSize(tile.entry.bytes)
                            color: diskMap.ink
                            opacity: 0.82
                            font.pixelSize: 11
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: !diskMap.tiles.length
                color: diskMap.muted
                text: diskMap.busy ? qsTr("Measuring allocated space…") : diskMap.result.path
                    ? qsTr("No allocated space found") : qsTr("Folder size map")
            }
        }

        ListView {
            id: entries
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(175, count * 34)
            visible: count > 0
            clip: true
            model: diskMap.rows
            reuseItems: true
            ScrollBar.vertical: ScrollBar {}

            delegate: ItemDelegate {
                id: line
                required property var modelData
                width: entries.width
                height: 34
                leftPadding: 10
                rightPadding: 10
                background: Rectangle {
                    color: line.hovered || line.visualFocus ? diskMap.hoverSurface : diskMap.surface
                    radius: 4
                }
                onClicked: {
                    if (modelData.directory)
                        diskMap.request(modelData.path)
                }
                contentItem: RowLayout {
                    Label {
                        Layout.fillWidth: true
                        color: line.modelData.directory ? diskMap.ink : diskMap.muted
                        text: line.modelData.name + (line.modelData.directory ? "/" : "")
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                    }
                    Label {
                        color: diskMap.muted
                        text: diskMap.formatSize(line.modelData.bytes)
                    }
                }
            }
        }
    }
}
