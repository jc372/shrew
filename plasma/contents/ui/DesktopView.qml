pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

// Shrew on the desktop: the readings this copy of the widget shows, each a figure and five minutes of history, with the
// mascot on top. No Plasma imports, so tests can render it on their own: main.qml passes in the theme and the data.
Item {
    id: view

    // Filled by main.qml: the latest panel reading, the history per reading key, and the rates it worked out.
    property var reading: ({})
    property var history: ({})
    property var rates: ({})
    property var shown: ["cpu", "memory", "gpu", "temperature", "network", "disk", "battery"]
    property bool mascot: true
    property color ink: "#f6efff"
    property color muted: Qt.rgba(ink.r, ink.g, ink.b, 0.65)
    property color line: Qt.rgba(ink.r, ink.g, ink.b, 0.14)
    // The app's display font, for the figures: Shrew installs it beside its Plasma widget (share/shrew/fonts).
    property url fontSource: Qt.resolvedUrl("../../../../../shrew/fonts/Audiowide.ttf")
    readonly property string figureFont: display.status === FontLoader.Ready ? display.font.family : Qt.application.font.family
    signal open(string page)

    // Steady colours that read on light and dark wallpapers alike.
    readonly property var colors: ({cpu: "#ff6fb0", memory: "#3f9bff", gpu: "#b57bff", temperature: "#f08a3c",
        network: "#2fbfa5", disk: "#5b8cff", battery: "#e0a526"})

    function percent(value) { return value == null ? "—" : value.toFixed(value < 10 ? 1 : 0) + "%" }
    function temperature(value) { return value == null ? "—" : value.toFixed(0) + " °C" }
    function rate(value) {
        if (value == null)
            return "—"
        const units = ["B/s", "KiB/s", "MiB/s", "GiB/s"]
        let unit = 0
        while (value >= 1024 && unit < units.length - 1) {
            value /= 1024
            ++unit
        }
        return value.toFixed(unit > 0 && value < 100 ? 1 : 0) + " " + units[unit]
    }
    function elapsed(seconds) {
        const minutes = Math.floor(seconds / 60)
        return Math.floor(minutes / 60) + "h " + minutes % 60 + "m"
    }

    readonly property var gpu: (reading.gpus || []).find(item => item.busy !== null) || (reading.gpus || [])[0] || null
    readonly property var hottest: (reading.alerts || [])[0] || (reading.temperatures || [])[0] || null
    readonly property var cpuSensor: (reading.temperatures || []).find(sensor => sensor.name === "CPU") || null
    readonly property var battery: reading.battery || null

    // One entry per reading this computer has: what the tile shows, and the Shrew page it opens.
    readonly property var tiles: {
        const all = {
            cpu: {label: qsTr("CPU"), value: percent(reading.cpu), note: cpuSensor ? temperature(cpuSensor.value) : "",
                page: "cpu", ceiling: 100},
            memory: {label: qsTr("Memory"), value: percent(reading.memory), note: qsTr("in use"), page: "cpu", ceiling: 100},
            gpu: gpu ? {label: qsTr("GPU"),
                value: gpu.busy !== null ? percent(gpu.busy) : gpu.clock !== null ? gpu.clock.toFixed(0) + " MHz" : "—",
                note: [gpu.busy !== null && gpu.clock !== null ? gpu.clock.toFixed(0) + " MHz" : "",
                    gpu.temp !== null ? temperature(gpu.temp) : ""].filter(Boolean).join(" · "),
                page: "gpu", ceiling: 100} : null,
            temperature: hottest ? {label: qsTr("Hottest"), value: temperature(hottest.value), note: hottest.name,
                page: "sensors", ceiling: Math.max(100, ...(history.temperature || []))} : null,
            network: {label: qsTr("Network"), value: rate(rates.down), note: qsTr("↑ %1").arg(rate(rates.up)), page: "network",
                ceiling: Math.max(1024, ...(history.down || []), ...(history.up || [])), second: "up", first: "down"},
            disk: {label: qsTr("Disk"), value: rate(rates.read), note: qsTr("write %1").arg(rate(rates.written)), page: "storage",
                ceiling: Math.max(1024, ...(history.read || []), ...(history.written || [])), second: "written", first: "read"},
            battery: battery ? {label: qsTr("Battery"), value: percent(battery.percentage), page: "power", ceiling: 100,
                note: [battery.state === "Discharging" ? qsTr("on battery") : String(battery.state || "").toLowerCase(),
                    battery.watts ? battery.watts.toFixed(1) + " W" : "",
                    battery.seconds > 0 ? (battery.state === "Discharging" ? qsTr("%1 left") : qsTr("%1 to full")).arg(elapsed(battery.seconds)) : ""]
                    .filter(Boolean).join(" · ")} : null,
        }
        return shown.filter(key => all[key]).map(key => Object.assign({key: key, color: colors[key]}, all[key]))
    }

    readonly property bool napping: reading.cpu != null && reading.cpu < 2
    readonly property bool hot: (reading.alerts || []).length > 0
    // Columns follow the widget's width; each tile wants about 150 px.
    readonly property int columns: Math.max(1, Math.min(tiles.length, Math.floor(width / 150)))

    FontLoader { id: display; source: view.fontSource }

    implicitWidth: 340
    implicitHeight: content.implicitHeight

    ColumnLayout {
        id: content
        anchors.fill: parent
        spacing: 8

        // The mascot asleep, strolling or running with the CPU. It poses per reading and never animates: a moving
        // picture would keep the GPU and display awake all day.
        Item {
            visible: view.mascot
            Layout.fillWidth: true
            Layout.preferredHeight: 56
            RunningShrew {
                id: runner
                width: 80
                height: 56
                anchors.horizontalCenter: parent.horizontalCenter
                asleep: view.napping
                hot: view.hot
                effort: view.napping ? 0 : Math.min(1, 0.3 + (view.reading.cpu || 0) / 100)
                stride: 0.9
                fur: "#8f7ad6"
                belly: "#e2c9ff"
            }
            Text {
                anchors.left: runner.right
                anchors.leftMargin: -6
                anchors.top: parent.top
                text: view.hot ? qsTr("Phew!") : view.napping ? qsTr("zzz") : ""
                color: view.muted
                font.family: view.figureFont
                font.pixelSize: 13
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: view.columns
            columnSpacing: 8
            rowSpacing: 8

            Repeater {
                model: view.tiles
                Rectangle {
                    id: tile
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 92
                    radius: 8
                    color: hover.hovered ? Qt.rgba(view.ink.r, view.ink.g, view.ink.b, 0.08) : "transparent"
                    border.color: view.line
                    border.width: 1
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.label + " " + modelData.value

                    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: view.open(tile.modelData.page) }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 1
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Rectangle { width: 8; height: 8; radius: 4; color: tile.modelData.color }
                            Text {
                                Layout.fillWidth: true
                                text: tile.modelData.label
                                color: view.muted
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: tile.modelData.value
                            color: view.ink
                            font.family: view.figureFont
                            font.pixelSize: 22
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 14
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: text.length > 0
                            text: tile.modelData.note
                            color: view.muted
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                        Spark {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 22
                            samples: view.history[tile.modelData.first || tile.modelData.key] || []
                            secondary: tile.modelData.second ? view.history[tile.modelData.second] || [] : []
                            ink: tile.modelData.color
                            secondaryInk: view.muted
                            ceiling: tile.modelData.ceiling
                        }
                    }
                }
            }
        }
    }
}
