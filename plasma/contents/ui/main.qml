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
    // A red alert in the kernel log (a flood, a failed suspend, a crash before this boot): Shrew's Kernel page has it.
    readonly property bool kernelBad: (reading.kernel || {}).level === "bad"
    // On the desktop (not in a panel or the tray) the widget shows readings itself.
    readonly property bool onDesktop: Plasmoid.formFactor === PlasmaCore.Types.Planar
    // The desktop widget's last 60 readings per key, and the rates from the last two readings' counters.
    property var history: ({})
    property var rates: ({})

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
    // In the tray, Configure is the app's; on the desktop, Plasma's dialog picks this copy's readings.
    Component.onCompleted: if (!onDesktop) Plasmoid.removeInternalAction("configure")
    preferredRepresentation: onDesktop ? fullRepresentation : compactRepresentation
    Plasmoid.status: exited && !onDesktop ? PlasmaCore.Types.HiddenStatus
        : hot || kernelBad ? PlasmaCore.Types.NeedsAttentionStatus : PlasmaCore.Types.ActiveStatus
    toolTipMainText: kernelBad ? qsTr("Shrew · Kernel trouble") : hot ? qsTr("Shrew · High temperature") : qsTr("Shrew")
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
        if (kernelBad)
            lines.unshift((reading.kernel.text || "") + "\n")
        if (reading.stale)
            lines.push(qsTr("Readings may be stale"))
        return lines.join("\n")
    }

    function percent(value) { return value == null ? "—" : value.toFixed(1) + "%" }
    function gibibytes(value) { return (value / 1073741824).toFixed(1) + " GiB" }
    function temperature(value) { return value.toFixed(1) + " °C" }

    // A new reading: rates from the counters since the last one, and each value onto its history.
    function note(next, last) {
        const seconds = next.time != null && last.time != null ? next.time - last.time : 0
        const rate = key => seconds > 0 && next[key] != null && last[key] != null && next[key] >= last[key]
            ? (next[key] - last[key]) / seconds : null
        const moved = {down: rate("received"), up: rate("sent"), read: rate("read"), written: rate("written")}
        const gpu = (next.gpus || []).find(item => item.busy !== null) || (next.gpus || [])[0]
        const sensor = (next.alerts || [])[0] || (next.temperatures || [])[0]
        const values = {cpu: next.cpu, memory: next.memory,
            gpu: !gpu ? null : gpu.busy !== null ? gpu.busy : gpu.clock !== null && gpu.maxClock > 0 ? 100 * gpu.clock / gpu.maxClock : null,
            temperature: sensor ? sensor.value : null, battery: next.battery ? next.battery.percentage : null,
            down: moved.down, up: moved.up, read: moved.read, written: moved.written}
        const kept = {}
        for (const key in values) {
            const series = (history[key] || []).slice(-59)
            if (values[key] != null)
                series.push(values[key])
            kept[key] = series
        }
        history = kept
        rates = moved
    }

    function refresh() {
        if (exited && !onDesktop) {  // only watch for Shrew coming back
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
        if (expanded && !onDesktop)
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
                const next = JSON.parse(data.stdout)
                if (root.onDesktop)
                    root.note(next, root.reading)
                root.reading = next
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

    fullRepresentation: root.onDesktop ? desktopView : openButton

    Component {
        id: openButton
        Button {
            text: qsTr("Open Shrew")
            onClicked: root.openDashboard()
        }
    }

    Component {
        id: desktopView
        DesktopView {
            Layout.minimumWidth: Kirigami.Units.gridUnit * 9
            Layout.minimumHeight: Kirigami.Units.gridUnit * 7
            Layout.preferredWidth: Kirigami.Units.gridUnit * 22
            Layout.preferredHeight: implicitHeight
            reading: root.reading
            history: root.history
            rates: root.rates
            shown: Plasmoid.configuration.shown
            mascot: Plasmoid.configuration.mascot
            ink: Kirigami.Theme.textColor
            muted: Kirigami.Theme.disabledTextColor
            line: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.14)
            onOpen: page => root.openDashboard(page)
        }
    }

    compactRepresentation: MouseArea {
        Layout.minimumWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.minimumHeight: Kirigami.Units.iconSizes.smallMedium
        Accessible.name: root.kernelBad ? qsTr("Open Shrew's Kernel page: kernel trouble") : qsTr("Open Shrew")
        onClicked: root.openDashboard(root.kernelBad ? "kernel" : "")

        ShrewIcon {
            id: trayIcon
            anchors.fill: parent
            cpu: root.reading.cpu == null ? -1 : root.reading.cpu / 100
            memory: root.reading.memory == null ? -1 : root.reading.memory / 100
            hot: root.hot || root.kernelBad
            // Kernel trouble blinks the icon, as the Kernel entry in the window does.
            SequentialAnimation on opacity {
                running: root.kernelBad
                loops: Animation.Infinite
                onStopped: trayIcon.opacity = 1
                NumberAnimation { to: 0.25; duration: 600 }
                NumberAnimation { to: 1; duration: 600 }
            }
            ink: Kirigami.Theme.textColor
            alert: Kirigami.Theme.negativeTextColor
        }
    }
}
