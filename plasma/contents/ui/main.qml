pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as P5Support

PlasmoidItem {
    id: root

    property var reading: ({})
    property string pending: ""
    // After Exit the icon leaves the tray until the Shrew window runs again (opened from the app menu, or at the next
    // login, since this isn't saved).
    property bool exited: false
    readonly property string runningCheck: "shrew --running && echo running"
    readonly property bool hot: (reading.alerts || []).length > 0

    Plasmoid.icon: "io.github.jc372.shrew"
    // Shrew's settings live in the app, so Configure opens its Customize page. Plasma's own Configure dialog would
    // only offer a keyboard shortcut and an About page, and it would sit below Exit.
    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: qsTr("Configure Shrew…")
            icon.name: "configure"
            onTriggered: root.openDashboard("customize")
        },
        PlasmaCore.Action {
            text: qsTr("About Shrew")
            icon.name: "help-about"
            onTriggered: root.openDashboard("about")
        },
        PlasmaCore.Action {
            isSeparator: true
        },
        PlasmaCore.Action {
            text: qsTr("Exit Shrew")
            icon.name: "application-exit"
            onTriggered: {
                root.exited = true
                root.expanded = false
                executable.connectSource("shrew --quit >/dev/null 2>&1")
            }
        }
    ]
    Component.onCompleted: Plasmoid.removeInternalAction("configure")
    Plasmoid.status: exited ? PlasmaCore.Types.HiddenStatus
        : hot ? PlasmaCore.Types.NeedsAttentionStatus : PlasmaCore.Types.ActiveStatus
    toolTipMainText: hot ? qsTr("Shrew · High temperature") : qsTr("Shrew")
    toolTipSubText: {
        if (reading.memory === undefined)
            return qsTr("Waiting for system readings")
        const lines = [qsTr("CPU %1  ·  RAM %2").arg(percent(reading.cpu)).arg(percent(reading.memory))]
        const gpu = (reading.gpus || []).find(item => item.busy !== null) || (reading.gpus || [])[0]
        if (gpu) {
            const metrics = [gpu.busy === null ? "" : percent(gpu.busy),
                gpu.clock === null ? "" : gpu.clock.toFixed(0) + " MHz",
                gpu.temp === null ? "" : temperature(gpu.temp),
                gpu.memory == null || !(gpu.total > 0) ? "" : qsTr("VRAM %1 of %2").arg(gibibytes(gpu.memory)).arg(gibibytes(gpu.total))].filter(Boolean)
            lines.push(qsTr("GPU %1").arg(metrics.join("  ·  ") || qsTr("telemetry unavailable")))
        }
        const sensor = (reading.alerts || [])[0] || (reading.temperatures || [])[0]
        if (sensor && (hot || !gpu || sensor.name !== "GPU" || sensor.value !== gpu.temp))
            lines.push(qsTr("%1 · %2").arg(temperature(sensor.value)).arg(sensor.name))
        if (reading.stale)
            lines.push(qsTr("Readings may be stale"))
        return lines.join("\n")
    }

    function percent(value) { return value == null ? "—" : value.toFixed(1) + "%" }
    function gibibytes(value) { return (value / 1073741824).toFixed(1) + " GiB" }
    function temperature(value) { return value.toFixed(1) + " °C" }

    function refresh() {
        if (exited) {  // only watch for Shrew coming back
            executable.connectSource(runningCheck)
            return
        }
        if (pending)
            return
        pending = "shrew --panel"
        executable.connectSource(pending)
    }

    // `page` is a page key, or "about". A running Shrew comes forward on that page.
    function openDashboard(page) {
        expanded = false
        // kstart puts Shrew in its own scope, so it outlives a Plasma restart.
        const command = page ? "shrew --page " + page : "shrew"
        executable.connectSource(page ? "kstart -- " + command + " >/dev/null 2>&1 || setsid -f " + command + " >/dev/null 2>&1"
                                      : "kstart --application io.github.jc372.shrew >/dev/null 2>&1 || setsid -f shrew >/dev/null 2>&1")
    }

    onExpandedChanged: {
        if (expanded)
            Qt.callLater(root.openDashboard, "")
    }

    P5Support.DataSource {
        id: executable
        engine: "executable"
        onNewData: (source, data) => {
            executable.disconnectSource(source)
            if (source === root.runningCheck) {
                if (data.stdout.trim() === "running")
                    root.exited = false
                return
            }
            if (source !== root.pending)
                return
            root.pending = ""
            try {
                root.reading = JSON.parse(data.stdout)
            } catch (error) {
                root.reading = Object.assign({}, root.reading, {stale: true})
            }
        }
    }

    Timer {
        // Each reading is a short process, so take them less often on battery.
        interval: root.reading.onBattery ? 10000 : 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    fullRepresentation: Button {
        text: qsTr("Open Shrew")
        onClicked: root.openDashboard()
    }

    compactRepresentation: MouseArea {
        Layout.minimumWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.minimumHeight: Kirigami.Units.iconSizes.smallMedium
        Accessible.name: qsTr("Open Shrew")
        onClicked: root.openDashboard()

        ShrewIcon {
            anchors.fill: parent
            cpu: root.reading.cpu == null ? -1 : root.reading.cpu / 100
            memory: root.reading.memory == null ? -1 : root.reading.memory / 100
            hot: root.hot
            ink: Kirigami.Theme.textColor
            alert: Kirigami.Theme.negativeTextColor
        }
    }
}
