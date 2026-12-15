pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Themes.js" as Themes
import "Treemap.js" as Treemap

ApplicationWindow {
    id: monitor

    width: 1240
    height: 840
    minimumWidth: 680
    minimumHeight: 500
    title: qsTr("Shrew")
    color: look.system ? systemColors.window : look.window
    Material.theme: darkTheme ? Material.Dark : Material.Light
    Material.accent: accent
    Material.background: monitor.color
    Material.foreground: ink

    SystemPalette { id: systemColors; colorGroup: SystemPalette.Active }
    TextEdit { id: clipboardHelper; visible: false }
    // Tooltips show file and process names: never read those as HTML, which can load web images.
    Item { Component.onCompleted: ToolTip.toolTip.contentItem.textFormat = Text.PlainText }

    // Appearance, chosen on the Customize page. "theme" means: use the theme's own.
    property string theme: "burrow"
    // What the user chose for each theme: {theme key: {outfit, wallpaper, wallpaperPicture}}, saved as one option, so
    // switching themes brings back how each one was dressed. "theme" (or nothing saved) means the theme's own.
    property var themeLooks: ({})
    readonly property var themeLookOptions: ["outfit", "wallpaper", "wallpaperPicture"]
    function customLook(key) { return themeLooks[key] || {} }
    readonly property string wallpaper: customLook(theme).wallpaper || "theme"     // theme, plain, picture, or a scene
    readonly property string wallpaperPicture: customLook(theme).wallpaperPicture || ""
    readonly property string outfit: customLook(theme).outfit || "theme"
    // A theme's outfit and scene as the user dressed it, for its card in Customize.
    function outfitFor(item) {
        const chosen = customLook(item.key).outfit
        return chosen && chosen !== "theme" ? chosen : item.outfit || "none"
    }
    property string motion: "battery"      // "battery" holds the scene still on battery; "off" stops every animation
    readonly property var look: Themes.find(theme)
    readonly property string shownOutfit: outfit === "theme" ? look.outfit : outfit
    readonly property bool showsPicture: wallpaper === "picture" && picture.status === Image.Ready
    readonly property string scene: wallpaper === "theme" || wallpaper === "picture" ? look.scene : wallpaper
    function cycleTheme() {
        const index = Themes.themes.findIndex(item => item.key === look.key)
        setOption("theme", Themes.themes[(index + 1) % Themes.themes.length].key)
    }

    // One clock moves the scene and the shrew, faster with CPU load. The refresh setting doesn't
    // affect it: dashboard.cpp sets `cpuNow` and `sustainedCpu` once a second. It stops when nobody can see
    // it (15 fps), ticks slowly on battery, and backs off (`strain`, set by dashboard.cpp) if Shrew gets expensive.
    property bool resting: false
    property int strain: 0
    // A scene that moves at all keeps the display and GPU from resting: on battery that costs more than Shrew itself.
    readonly property bool moving: motion !== "off" && !(motion === "battery" && batteryPowered)
                                   && visible && !resting && !paused && strain < 4
    readonly property int frameMs: Math.round((batteryLive.onBattery ? 125 : 66) * [1, 4 / 3, 2, 3][Math.min(strain, 3)])   // 15, 11, 7.5, 5 fps
    property real cpuNow: -1               // the last 3 seconds, or -1 before the first reading
    property real sustainedCpu: 0          // the last 6 seconds
    property real energy: 0
    property real sceneClock: 20
    property real stride: 0.7
    property real groundShift: 0
    Timer {
        property real last: 0
        interval: monitor.frameMs
        repeat: true
        running: monitor.moving
        onRunningChanged: last = 0
        onTriggered: {
            const now = Date.now(), seconds = last ? Math.min(0.5, (now - last) / 1000) : 0
            last = now
            const goal = monitor.napping ? 0 : 0.25 + 0.75 * Math.sqrt(Math.max(0, monitor.cpuNow) / 100)
            monitor.energy += (goal - monitor.energy) * Math.min(1, seconds * 2)
            monitor.sceneClock += seconds * (0.35 + 2.4 * monitor.energy * monitor.energy)
            monitor.stride += seconds * 22 * monitor.energy
            monitor.groundShift += seconds * 330 * monitor.energy
        }
    }
    // A CPU that stays busy, not a one-second spike, makes the shrew rage until it calms down again.
    property bool raging: false
    onSustainedCpuChanged: raging = sustainedCpu >= (raging ? 65 : 80)
    property real rage: raging ? 1 : 0
    Behavior on rage { enabled: monitor.moving; NumberAnimation { duration: 900 } }
    readonly property color rageColor: darkTheme ? "#d0101c" : "#ff4a3a"
    // A slow swell, never a flash.
    readonly property real rageGlow: rage * (0.62 + 0.12 * Math.sin(sceneClock * 0.9))
    component RageWash: Rectangle {
        visible: monitor.rage > 0 && !monitor.resting
        color: monitor.rageColor
        opacity: monitor.rageGlow
    }
    readonly property bool napping: cpuNow >= 0 && cpuNow < 2
    readonly property string mood: cpuNow < 0 ? qsTr("Waking up…") : hotSensors.length ? qsTr("Too hot!")
        : napping ? qsTr("Napping") : cpuNow < 15 ? qsTr("Strolling") : cpuNow < 45 ? qsTr("Trotting")
        : raging ? qsTr("RAGING!") : cpuNow < 75 ? qsTr("Running") : qsTr("Flat out!")

    readonly property bool darkTheme: luminance(color) < luminance(ink)
    readonly property color ink: look.system ? systemColors.windowText : look.ink
    readonly property color muted: blend(ink, color, 0.28)
    readonly property color surface: look.system ? blend(color, ink, darkTheme ? 0.065 : 0.025) : look.surface
    readonly property color systemSurface: blend(systemColors.window, systemColors.windowText, 0.05)
    readonly property color alternateSurface: blend(surface, ink, darkTheme ? 0.07 : 0.045)
    readonly property color borderColor: blend(surface, ink, darkTheme ? 0.17 : 0.20)
    // Panel outlines: themes with thick lines draw them in ink (light) or a strong tint (dark).
    readonly property color panelLine: look.line < 2 ? borderColor : darkTheme ? blend(surface, ink, 0.35) : ink
    readonly property color accent: look.system ? readableAccent(systemColors.highlight) : look.accent
    readonly property color mint: look.mint || (darkTheme ? "#73d9ac" : "#17664b")
    readonly property color blue: look.blue || (darkTheme ? "#94c5ff" : "#235da5")
    readonly property color amber: look.amber || (darkTheme ? "#f6ca79" : "#805500")
    readonly property color violet: look.violet || (darkTheme ? "#c7b0ff" : "#6643a1")
    // Status colours mean the same thing in every theme.
    readonly property color heatGreen: darkTheme ? "#71da88" : "#276837"
    readonly property color heatYellow: darkTheme ? "#f4d35e" : "#795600"
    readonly property color heatRed: darkTheme ? "#ff8087" : "#a62331"

    function luminance(color) {
        const linear = value => value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    function blend(first, second, weight) {
        return Qt.rgba(first.r + (second.r - first.r) * weight,
            first.g + (second.g - first.g) * weight, first.b + (second.b - first.b) * weight, 1)
    }

    function readableAccent(highlight) {
        const back = luminance(surface)
        let accentColor = highlight
        for (let step = 0; step < 10; ++step) {
            const front = luminance(accentColor)
            if ((Math.max(front, back) + 0.05) / (Math.min(front, back) + 0.05) >= 4.5)
                return accentColor
            accentColor = blend(accentColor, ink, 0.18)
        }
        return ink
    }

    // Pages, in tab order. The keys are what the "Open on" option stores.
    readonly property var pageKeys: ["overview", "processes", "cpu", "gpu", "power", "storage", "diskmap", "network", "sensors", "system", "kernel", "aio", "customize"]
    readonly property var pageTitles: [qsTr("Overview"), qsTr("Processes"), qsTr("CPU & Memory"), npus.length ? qsTr("GPU & NPU") : qsTr("GPU"), qsTr("Power"),
        qsTr("Storage"), qsTr("Disk Map"), qsTr("Network"), qsTr("Sensors"), qsTr("System"), qsTr("Kernel"), qsTr("AIO"), qsTr("Customize")]
    readonly property int overviewPage: 0
    readonly property int processesPage: 1
    readonly property int cpuPage: 2
    readonly property int gpuPage: 3
    readonly property int powerPage: 4
    readonly property int storagePage: 5
    readonly property int diskMapPage: 6
    readonly property int networkPage: 7
    readonly property int sensorsPage: 8
    readonly property int systemPage: 9
    readonly property int kernelPage: 10
    readonly property int aioPage: 11
    readonly property int customizePage: 12
    // Pages whose sample needs --details (mounts, disk models, interface state).
    readonly property bool needsDetails: page === storagePage || page === networkPage
    readonly property var tabs: pageKeys.map((key, index) => ({key: key, title: pageTitles[index], page: index}))
        .filter(tab => (tab.page !== powerPage || hasBattery) && (tab.page !== aioPage || aioEnabled))
    function pageIndex(key) { return Math.max(0, pageKeys.indexOf(key)) }
    // Opened from the tray's Configure and About, or `shrew --page`: a page key, or "about" for the end of Customize.
    property bool aboutRequested: false
    function showPage(key) {
        const index = key === "about" ? customizePage : pageKeys.indexOf(key)
        if (!tabs.some(tab => tab.page === index))
            return
        page = index
        aboutRequested = key === "about"
    }
    readonly property string sourceUrl: "https://github.com/thinhammer/shrew"
    property string availableRelease
    property bool releaseChecked: false
    property url noticesUrl    // THIRD-PARTY-NOTICES.md, set by dashboard.cpp

    // View options, saved by dashboard.cpp.
    property string startPage: "overview"    // a page key, or "last"
    property string lastPage: "overview"
    property string processView: "list"
    property string coreView: "bars"
    property string sensorView: "list"
    property bool aioEnabled: false
    property string pumpSensorId: ""
    // Temperature sensors the user hid, by display name (a header with nothing connected can read 127 °C).
    property var hiddenSensors: []
    // Graphics: the user's choice (saved; used from the next start), what this run started with, and what it draws with.
    property string drawWith: "auto"
    property string graphicsStarted: "auto"
    property string graphicsReason: ""       // "", noVulkan, failed or environment: see graphics.h
    property string graphicsInUse: ""
    property bool vulkanAvailable: false
    property bool restarting: false
    property string graphicsNote: ""          // a refusal to switch, e.g. no Vulkan driver
    signal checkVulkanRequested()             // the C++ side updates vulkanAvailable before this returns
    signal restartRequested()
    function pickGraphics(key) {
        graphicsNote = ""
        if (key === "vulkan") {
            checkVulkanRequested()
            if (!vulkanAvailable) {
                graphicsNote = qsTr("No working Vulkan driver was found, so Shrew stays on %1.")
                    .arg(drawWith === "opengl" ? "OpenGL" : qsTr("Automatic"))
                return
            }
        }
        setOption("drawWith", key)
    }
    function restartShrew() {
        restarting = true
        restartRequested()
    }
    signal optionChanged(string name, var value)
    function setOption(name, value) {
        if (themeLookOptions.includes(name)) {
            const looks = Object.assign({}, themeLooks)
            looks[theme] = Object.assign({}, looks[theme] || {}, {[name]: value})
            name = "themeLooks"
            value = looks
        }
        monitor[name] = value
        optionChanged(name, value)
    }
    onVisibleChanged: {
        if (visible) {
            const start = pageIndex(startPage === "last" ? lastPage : startPage)
            page = tabs.some(tab => tab.page === start) ? start : overviewPage
            processHeatmap = processView === "heatmap"
        }
    }

    // Mostly static facts from `sample --system`, read when the dashboard opens.
    property var system: ({})
    readonly property var sysCpu: system.cpu || {}
    readonly property var sysOs: system.os || {}
    readonly property var sysMachine: system.machine || {}
    readonly property var sysFirmware: system.firmware || {}
    readonly property var sysMemory: system.memory || {}
    function gigahertz(mhz) { return mhz > 0 ? (mhz / 1000).toFixed(2) + " GHz" : "" }
    // Core kinds on CPUs with two (Intel P/E cores, ARM big.LITTLE): {cpu0: "efficiency", ...}.
    readonly property var coreTypes: sysCpu.coreTypes || {}
    readonly property bool hybridCpu: Object.keys(coreTypes).length > 0
    function coreType(name) { return coreTypes[name] || "" }
    function coreColor(kind) { return kind === "efficiency" ? mint : violet }
    function coreTopClock(names) {
        return Math.max(0, ...(sysCpu.clusters || []).filter(cluster => names.some(name =>
            Number(name.slice(3)) >= cluster.first && Number(name.slice(3)) < cluster.first + cluster.cpus)).map(cluster => cluster.maxMHz || 0))
    }
    // Performance cores first. One unnamed group when every core is the same kind.
    readonly property var coreGroups: {
        if (!hybridCpu)
            return [{title: "", short: "", names: coreNames, color: accent, maxMHz: sysCpu.maxMHz || 0}]
        return [["performance", qsTr("Performance cores"), "P"], ["efficiency", qsTr("Efficiency cores"), "E"]].map(([kind, title, letter]) => {
            const names = coreNames.filter(name => coreType(name) === kind)
            return {title: title, short: letter, names: names, color: coreColor(kind), maxMHz: coreTopClock(names)}
        }).filter(group => group.names.length)
    }
    readonly property string cpuSummary: [sysCpu.cores ? (sysCpu.cores === sysCpu.threads ? qsTr("%1 cores").arg(sysCpu.cores)
            : qsTr("%1 cores, %2 threads").arg(sysCpu.cores).arg(sysCpu.threads)) : "",
        hybridCpu ? qsTr("%1 performance + %2 efficiency").arg(Object.values(coreTypes).filter(kind => kind === "performance").length)
            .arg(Object.values(coreTypes).filter(kind => kind === "efficiency").length) : "",
        sysCpu.maxMHz ? qsTr("up to %1").arg(gigahertz(sysCpu.maxMHz)) : ""].filter(Boolean).join(" · ")
    // Clusters with the same top clock are grouped: "6 × 3.61 GHz, 12 × 4.45 GHz".
    readonly property string clusterSummary: {
        const groups = {}
        for (const cluster of sysCpu.clusters || [])
            groups[cluster.maxMHz] = (groups[cluster.maxMHz] || 0) + cluster.cpus
        return Object.keys(groups).map(Number).sort((a, b) => a - b)
            .map(mhz => groups[mhz] + " × " + gigahertz(mhz)).join(", ")
    }
    readonly property string osSummary: [sysOs.name, sysOs.version && sysOs.version !== sysOs.name ? sysOs.version : ""]
        .filter(Boolean).join(" ")
    readonly property string diskSummary: (system.disks || []).map(disk => [disk.model || disk.name, amount(disk.size)]
        .filter(Boolean).join(" ")).join(", ")
    readonly property var overviewFacts: [
        {label: qsTr("Computer"), value: [sysMachine.vendor, sysMachine.model].filter(Boolean).join(" ")},
        {label: qsTr("CPU"), value: [sysCpu.name, cpuSummary].filter(Boolean).join(" · ")},
        {label: qsTr("Memory"), value: sysMemory.total ? qsTr("%1 RAM").arg(amount(sysMemory.total))
            + (sysMemory.swap ? qsTr(" · %1 swap").arg(amount(sysMemory.swap)) : "") : ""},
        {label: graphics.length > 1 ? qsTr("GPUs") : qsTr("GPU"), value: graphics.map(gpu => gpu.name).join(", ")},
        {label: qsTr("Storage"), value: diskSummary},
        {label: qsTr("System"), value: [osSummary, system.kernel ? "Linux " + system.kernel : "",
            [system.desktop, system.session ? "(" + system.session + ")" : ""].filter(Boolean).join(" ")].filter(Boolean).join(" · ")}
    ].filter(row => row.value)
    function when(seconds) {
        return seconds > 0 ? new Date(seconds * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat) : ""
    }
    readonly property var systemSections: [
        {title: qsTr("Operating system"), rows: [
            {label: qsTr("Name"), value: sysOs.name || ""},
            {label: qsTr("Version"), value: sysOs.version || ""},
            {label: qsTr("Omarchy"), value: sysOs.id === "omarchy" ? "" : sysOs.omarchy || ""},
            {label: qsTr("Based on"), value: sysOs.like || ""},
            {label: qsTr("Kernel"), value: system.kernel ? "Linux " + system.kernel : ""},
            {label: qsTr("Architecture"), value: system.arch || ""},
            {label: qsTr("Desktop"), value: system.desktop || ""},
            {label: qsTr("Display server"), value: system.session ? system.session.charAt(0).toUpperCase() + system.session.slice(1) : ""},
            {label: qsTr("Qt"), value: system.qt || ""},
            {label: qsTr("Init"), value: system.init || ""},
            {label: qsTr("Shell"), value: system.shell || ""},
            {label: qsTr("Packages"), value: system.packages || ""},
            {label: qsTr("Last update"), value: system.lastUpdate ? new Date(system.lastUpdate.replace(/([+-]\d\d)(\d\d)$/, "$1:$2"))
                .toLocaleString(Qt.locale(), Locale.ShortFormat) : ""},
            {label: qsTr("Hostname"), value: system.hostname || ""},
            {label: qsTr("Locale"), value: system.locale || ""},
            {label: qsTr("Time zone"), value: system.timezone || ""},
            {label: qsTr("Booted"), value: when(system.bootTime)},
            {label: qsTr("Uptime"), value: snapshot.uptime ? elapsed(snapshot.uptime) : ""}
        ]},
        {title: qsTr("Hardware"), rows: [
            {label: qsTr("Computer"), value: [sysMachine.vendor, sysMachine.model].filter(Boolean).join(" ")},
            {label: qsTr("CPU"), value: sysCpu.name || ""},
            {label: qsTr("CPU vendor"), value: sysCpu.vendor || ""},
            {label: qsTr("Cores"), value: cpuSummary},
            {label: qsTr("Core clusters"), value: clusterSummary},
            {label: qsTr("Memory"), value: sysMemory.total ? amount(sysMemory.total) : ""},
            {label: qsTr("Swap"), value: sysMemory.swap ? amount(sysMemory.swap) + ((sysMemory.swapDevices || []).length
                ? " (" + sysMemory.swapDevices.join(", ") + ")" : "") : qsTr("None")},
            {label: graphics.length > 1 ? qsTr("GPUs") : qsTr("GPU"), value: graphics.map(gpu => gpu.name).join(", ")},
            {label: qsTr("Disks"), value: (system.disks || []).map(disk => [disk.model || disk.name, amount(disk.size), disk.kind]
                .filter(Boolean).join(" ")).join(", ")},
            {label: qsTr("Battery"), value: battery.full > 0 ? qsTr("%1 Wh, %2 of design").arg(battery.full.toFixed(1))
                .arg(battery.design > 0 ? percent(100 * battery.full / battery.design) : "—") : ""}
        ]},
        {title: qsTr("Firmware"), rows: [
            {label: qsTr("Vendor"), value: sysFirmware.vendor || ""},
            {label: qsTr("Version"), value: sysFirmware.version || ""},
            {label: qsTr("Date"), value: sysFirmware.date || ""},
            {label: qsTr("Boot mode"), value: sysFirmware.uefi === undefined ? "" : sysFirmware.uefi ? "UEFI" : qsTr("Legacy BIOS")},
            {label: qsTr("Secure Boot"), value: sysFirmware.secureBoot === null || sysFirmware.secureBoot === undefined ? ""
                : sysFirmware.secureBoot ? qsTr("On") : qsTr("Off")}
        ]}
    ].map(section => ({title: section.title, rows: section.rows.filter(row => row.value)}))
    readonly property string systemReport: systemSections.map(section => section.title + "\n"
        + section.rows.map(row => "  " + row.label + ": " + row.value).join("\n")).join("\n\n")
    function copyText(text) {
        clipboardHelper.text = text
        clipboardHelper.selectAll()
        clipboardHelper.copy()
        clipboardHelper.text = ""
    }

    // Drive health from `sample --smart` (UDisks).
    property var smart: ({})
    readonly property var smartDrives: smart.drives || []
    readonly property string driveHealth: !smartDrives.length ? ""
        : smartDrives.some(drive => drive.problems.length) ? qsTr("drive needs attention") : qsTr("drive health OK")
    function hours(value) {
        return value === null || value === undefined ? "" : value >= 48
            ? qsTr("%1 h (%2 days)").arg(value.toLocaleString(Qt.locale(), "f", 0)).arg(Math.round(value / 24)) : qsTr("%1 h").arg(value)
    }
    function minutes(value) {
        return value === null || value === undefined ? "" : value >= 120 ? qsTr("%1 h").arg(Math.round(value / 60)) : qsTr("%1 min").arg(value)
    }
    function count(value) { return value === null || value === undefined ? "" : Number(value).toLocaleString(Qt.locale(), "f", 0) }
    // Decimal units for drive totals, as drive makers count them.
    function decimalAmount(value) {
        if (value === null || value === undefined)
            return ""
        const units = ["B", "kB", "MB", "GB", "TB", "PB"]
        let unit = 0
        while (value >= 1000 && unit < units.length - 1) {
            value /= 1000
            ++unit
        }
        return value.toFixed(unit && value < 100 ? 1 : 0) + " " + units[unit]
    }

    property int batteryHours: 1
    property var batteryStats: ({})
    property var graphicsTrends: ({})
    readonly property var battery: batteryStats.battery || {}
    readonly property var batteryNow: snapshot.batteryNow || {}
    readonly property bool hasBattery: Boolean(snapshot.laptopBattery || battery.name)
    // The freshest battery reading: every sample's sysfs reading, or UPower's from the battery query.
    readonly property var batteryLive: batteryNow.percentage !== undefined && batteryNow.percentage !== null ? batteryNow : battery
    readonly property string batteryProblem: battery.problem === "timeout"
        ? qsTr("The battery driver is not responding, so battery readings are missing or stale.")
        : battery.problem === "implausible"
        ? qsTr("The battery reports %1 W while discharging. Its readings look frozen.").arg((battery.watts || 0).toFixed(2))
        : ""
    function batteryStateText(source) {
        return source.state === "Discharging" ? qsTr("discharging") : source.state === "Charging" ? qsTr("charging")
            : source.state ? String(source.state).toLowerCase() : ""
    }
    function batteryTimeText(source) {
        return source.seconds > 0 ? (source.onBattery ? qsTr("%1 left").arg(elapsed(source.seconds))
            : qsTr("%1 to full").arg(elapsed(source.seconds))) : ""
    }
    readonly property string batterySummary: [
        batteryLive.watts === undefined || batteryLive.watts === null ? "" : batteryLive.watts.toFixed(1) + " W",
        batteryTimeText(batteryLive), batteryStats.profile || ""
    ].filter(Boolean).join("  ·  ")
    readonly property var batteryDetails: [
        {label: qsTr("Charge"), value: battery.energy > 0 ? battery.energy.toFixed(1) + " Wh" : ""},
        {label: qsTr("Full capacity"), value: battery.full > 0 ? battery.full.toFixed(1) + " Wh" : "",
            note: battery.design > 0 ? qsTr("%1 Wh when new").arg(battery.design.toFixed(1)) : ""},
        {label: qsTr("Battery health"), value: battery.full > 0 && battery.design > 0
            ? percent(100 * battery.full / battery.design) : ""},
        {label: qsTr("Charge cycles"), value: battery.cycles >= 0 && battery.cycles !== null ? String(battery.cycles) : ""},
        {label: qsTr("Charge limits"), value: battery.end > 0
            ? (battery.start > 0 ? battery.start + "% – " : "") + battery.end + "%" : "",
            note: battery.end > 0 ? qsTr("Charging stops at the upper limit") : ""},
        {label: qsTr("Voltage"), value: battery.voltage > 0 ? battery.voltage.toFixed(2) + " V" : ""},
        {label: qsTr("Temperature"), value: battery.temperature !== undefined && battery.temperature !== null
            ? temperature(battery.temperature) : ""},
        {label: qsTr("Power profile"), value: batteryStats.profile || "",
            note: [batteryStats.savedBattery ? qsTr("battery: %1").arg(batteryStats.savedBattery) : "",
                batteryStats.savedAc ? qsTr("AC: %1").arg(batteryStats.savedAc) : ""].filter(Boolean).join(" · ")},
        // Firmware often reports a bare serial-like number as the model, so it's labelled here
        // rather than shown next to the readings.
        {label: qsTr("Battery model"), value: battery.name ? String(battery.name) : ""}
    ].filter(reading => reading.value !== "")
    // What keeps the hardware awake, from the power page's samples. No sensor here measures each part's watts:
    // the battery's total is the only one, so apps and parts are ranked by how busy they are, not by watts.
    property var powerApps: []
    readonly property int powerRows: 8   // fixed, so the two lists keep their height as readings come and go
    property var powerParts: []
    // [[seconds, Wh]] while discharging: the battery's stored energy, for an average that doesn't lag or jump.
    // Batteries count energy in steps (12 mWh on the A16) and can hold one for several seconds, so it needs a
    // minute or more; no drop at all means a stalled reading, not a laptop drawing nothing.
    property var energyLog: []
    readonly property var energyAverage: {
        const span = energyLog.length > 1 ? energyLog[energyLog.length - 1][0] - energyLog[0][0] : 0
        const used = span ? energyLog[0][1] - energyLog[energyLog.length - 1][1] : 0
        return span >= 60 && used > 0 ? {watts: used * 3600 / span, seconds: span} : null
    }
    function clockText(mhz) {
        return mhz === null || mhz === undefined ? "—" : mhz >= 1000 ? (mhz / 1000).toFixed(2) + " GHz" : mhz.toFixed(0) + " MHz"
    }
    // Average clock from the ms spent at each clock between two samples.
    function averageClock(recent) {
        const time = recent ? recent.reduce((sum, row) => sum + row[1], 0) : 0
        return time > 0 ? recent.reduce((sum, row) => sum + row[0] * row[1], 0) / time : null
    }
    function notePower(next, old, seconds) {
        const parts = next.powerParts
        if (!parts) {
            powerApps = []
            powerParts = []
            return
        }
        const apps = {}
        for (const row of processRows) {
            if (row.cpu === null && row.gpu === null)
                continue
            const app = apps[row.name] = apps[row.name] || {name: row.name, cpu: 0, gpu: 0, processes: 0}
            app.cpu += row.cpu || 0
            app.gpu += row.gpu || 0
            app.processes += 1
        }
        powerApps = Object.values(apps).filter(app => app.cpu + app.gpu >= 0.05)
            .sort((a, b) => b.cpu + b.gpu - a.cpu - a.gpu || a.name.localeCompare(b.name)).slice(0, powerRows)

        const before = old && old.powerParts
        const rows = []
        if (parts.backlight !== null && parts.backlight !== undefined) {
            const hertz = monitor.screen ? monitor.screen.refreshRate : 0
            rows.push({label: qsTr("Screen"), value: qsTr("%1%").arg(parts.backlight.toFixed(0)),
                note: hertz > 0 ? qsTr("%1 Hz").arg(Math.round(hertz)) : ""})
        }
        if (!before || seconds <= 0) {
            powerParts = rows
            return
        }
        const oldClusters = new Map((before.clusters || []).map(row => [row.name, row]))
        for (const cluster of parts.clusters || []) {
            const earlier = oldClusters.get(cluster.name)
            const recent = earlier ? residencyDelta(cluster.residency, earlier.residency) : null
            const clock = averageClock(recent)
            const asleep = earlier && cluster.cpus.length && cluster.idle > 0
                ? Math.min(100, Math.max(0, 100 * (cluster.idle - earlier.idle) / (seconds * 1e6 * cluster.cpus.length))) : null
            rows.push({label: cluster.cpus.length ? qsTr("CPUs %1–%2").arg(cluster.cpus[0]).arg(cluster.cpus[cluster.cpus.length - 1])
                    : qsTr("CPUs"),
                value: clockText(clock === null ? cluster.clock : clock),
                note: asleep === null ? "" : qsTr("%1% asleep").arg(asleep.toFixed(0))})
        }
        for (const gpu of graphics) {
            const active = ((graphicsTrends[gpu.id] || {}).active || []).slice(-1)[0]
            if (active !== undefined && active !== null)
                rows.push({label: qsTr("Graphics"), value: qsTr("%1 active").arg(active.toFixed(0) + "%"),
                    note: gpu.clock ? clockText(gpu.clock) : ""})
        }
        const oldBuses = new Map((before.buses || []).map(row => [row.name, row]))
        for (const bus of parts.buses || []) {
            const earlier = oldBuses.get(bus.name)
            const clock = averageClock(earlier ? residencyDelta(bus.residency, earlier.residency) : null)
            const top = bus.residency[bus.residency.length - 1][0]
            rows.push({label: bus.label, value: clockText(clock === null ? bus.clock : clock),
                note: qsTr("of %1").arg(clockText(top))})
        }
        const down = total(networkRows, "down"), up = total(networkRows, "up")
        if (down !== null || up !== null)
            rows.push({label: qsTr("Network"), value: rate((down || 0) + (up || 0)), note: qsTr("in and out")})
        powerParts = rows
    }
    property int page: overviewPage
    onPageChanged: setOption("lastPage", pageKeys[page])
    onSortKeyChanged: optionChanged("sortKey", sortKey)
    onDescendingChanged: optionChanged("descending", descending)
    onHeatmapMetricChanged: optionChanged("heatmapMetric", heatmapMetric)
    onBatteryHoursChanged: optionChanged("batteryHours", batteryHours)
    property bool processHeatmap: false
    property string heatmapMetric: "cpu"
    signal scanDirectory(string path)
    signal clearKernelAlerts()    // marks today's kernel alerts as seen (collectors/src/kernel.rs)
    function showDiskResult(result) { diskMap.showResult(result) }
    function openProcesses(key, heatmap) {
        processQuery = ""
        sortKey = key
        descending = true
        heatmapMetric = key
        processHeatmap = heatmap
        page = processesPage
    }
    property int refreshMs: 2000
    // On battery Shrew samples less often (each sample starts a collector), with its own saved choice.
    property int batteryRefreshMs: 10000
    // Not "onBattery": QML reads a property named on… as a signal handler, and it never updates.
    readonly property bool batteryPowered: batteryLive.onBattery === true
    readonly property int sampleMs: batteryPowered ? batteryRefreshMs : refreshMs
    property bool paused: false
    property bool sampleFailed: false
    property var snapshot: ({})
    property var previous: null
    // CPU counters taken when the window opened or unpaused, so the first reading can show CPU use without waiting
    // for a second one. Used once.
    property var cpuLoads: ({})
    property var processRows: []
    property var networkRows: []
    property var diskRows: []
    property var trends: ({})
    property var coreTrends: ({})
    property var netTrends: ({})
    property var diskTrends: ({})
    property string sensorQuery: ""
    property string processQuery: ""
    signal focusSearch()
    property string sortKey: "cpu"
    property bool descending: true

    readonly property var mem: snapshot.mem || ({})
    readonly property real memoryUsed: Math.max(0, (mem.MemTotal || 0) - (mem.MemAvailable || 0))
    readonly property real memoryCache: Math.max(0, (mem.Cached || 0) + (mem.Buffers || 0) + (mem.SReclaimable || 0) - (mem.Shmem || 0))
    readonly property real swapUsed: (mem.SwapTotal || 0) - (mem.SwapFree || 0)
    readonly property real memoryPercent: mem.MemTotal ? 100 * memoryUsed / mem.MemTotal : 0
    readonly property var physicalDisks: diskRows.filter(row => (snapshot.physicalDisks || []).includes(row.name))
    readonly property var otherDisks: diskRows.filter(row => !(snapshot.physicalDisks || []).includes(row.name))
    readonly property var coreNames: Object.keys(snapshot.cores || {})
    readonly property var busiestCore: {
        const values = Object.keys(cpuLoads).filter(name => name !== "cpu")
            .map(name => cpuLoads[name]).filter(value => value !== null)
        return values.length ? Math.max(...values) : null
    }
    readonly property var graphics: snapshot.gpus || []
    // Neural processors (collectors/src/npu.rs). No load is reported, so they show state and heat.
    readonly property var npus: snapshot.npus || []
    function npuStateText(state) {
        return state === "running" || state === "attached" ? qsTr("Running") : state === "offline" ? qsTr("Off")
            : state === "crashed" ? qsTr("Crashed") : state ? state.charAt(0).toUpperCase() + state.slice(1) : qsTr("Unknown")
    }
    function npuStateColor(state) {
        return state === "running" || state === "attached" ? heatGreen : state === "crashed" ? heatRed : muted
    }
    property var fans: []

    // Kernel trouble from `sample --kernel` (collectors/src/kernel.rs): read on the Kernel page, and every 30 s
    // elsewhere so the tab and Overview can say when something unusual happens.
    property var kernel: ({})
    readonly property var kernelAlerts: kernel.alerts || []
    // "info" alerts (a few correctable PCIe errors) are shown on the Kernel page, grey, but are not trouble.
    readonly property var kernelTroubleAlerts: kernelAlerts.filter(alert => alert.severity !== "info")
    readonly property string kernelTrouble: kernelAlerts.some(alert => alert.severity === "bad") ? "bad" : kernelTroubleAlerts.length ? "warn" : ""
    readonly property color kernelColor: kernelTrouble === "bad" ? heatRed : amber
    function severityColor(severity) { return severity === "bad" ? heatRed : severity === "warn" ? amber : muted }
    // Kernel messages by part of the computer: trouble first, then in a fixed order.
    readonly property var kernelAreaOrder: ["Kernel", "Storage", "PCIe", "USB", "Display & GPU", "Audio", "Wi-Fi & Bluetooth",
        "Camera & video", "Keyboard & input", "Power", "Heat", "Memory", "System & firmware", "Other"]
    readonly property var kernelAreas: {
        const rank = {bad: 0, warn: 1, info: 2, ok: 3}
        const areas = {}
        const area = name => {
            if (!areas[name])
                areas[name] = {name: name, groups: [], count: 0, last: 0, severity: "ok", pcie: []}
            return areas[name]
        }
        const worse = (entry, severity) => { if (rank[severity] < rank[entry.severity]) entry.severity = severity }
        for (const group of kernel.groups || []) {
            const entry = area(group.area || "Other")
            entry.groups.push(group)
            entry.count += group.count
            entry.last = Math.max(entry.last, group.clock || 0)
            if (group.severity !== "info")
                worse(entry, group.severity)
        }
        const links = kernel.pcie || []
        if (links.length) {
            const entry = area("PCIe")
            entry.pcie = links
            for (const device of links)
                worse(entry, device.fatal + device.nonfatal > 0 ? "bad" : device.correctable >= 100 ? "warn" : device.correctable > 0 ? "info" : "ok")
        }
        return Object.values(areas).map(entry => {
            const errors = entry.pcie.reduce((sum, device) => sum + device.correctable + device.nonfatal + device.fatal, 0)
            entry.summary = [entry.count === 1 ? qsTr("1 message") : entry.count ? qsTr("%1 messages").arg(entry.count) : "",
                entry.pcie.length ? qsTr("%1 links, %2 errors").arg(entry.pcie.length).arg(errors) : ""].filter(Boolean).join(" · ")
            return entry
        }).sort((a, b) => rank[a.severity] - rank[b.severity] || kernelAreaOrder.indexOf(a.name) - kernelAreaOrder.indexOf(b.name))
    }
    // The GPU page's "Time at each clock" section: closed until opened, remembered while Shrew runs.
    property bool clockTimesOpen: false
    property var kernelOpen: ({})
    function toggleKernelArea(name) {
        const open = Object.assign({}, kernelOpen)
        open[name] = !open[name]
        kernelOpen = open
    }
    function clockTime(seconds) {
        return seconds ? new Date(seconds * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat) : ""
    }
    readonly property var pumpSensor: fans.find(fan => fan.id === pumpSensorId) || null
    readonly property var pumpChoices: fans.map(fan => ({
        id: fan.id,
        name: (fan.name.endsWith(" · " + fan.channel) ? fan.name : fan.name + " (" + fan.channel + ")")
            + " · " + monitor.fanSpeed(fan)
    }))
    readonly property var readableFans: fans.filter(fan => fan.value !== null)
    readonly property var unavailableFans: fans.filter(fan => fan.value === null)
    function sensorHidden(name) { return Array.from(hiddenSensors || []).includes(name) }
    function shownSensors(sensors) { return (sensors || []).filter(sensor => !sensorHidden(sensor.name)) }
    function hideSensor(name) {
        if (!sensorHidden(name))
            setOption("hiddenSensors", Array.from(hiddenSensors || []).concat([name]))
    }
    function showSensor(name) { setOption("hiddenSensors", Array.from(hiddenSensors || []).filter(item => item !== name)) }
    readonly property var temperatures: shownSensors(snapshot.temperatures)
    readonly property var cpuTemperature: temperatures.find(sensor => sensor.name === "CPU") || null
    readonly property var memoryTemperatures: temperatures.filter(sensor => /^(spd5118|jc42) · |^Memory \(DDR\)$/.test(sensor.name))
    readonly property var networkTemperatures: temperatures.filter(sensor => /^(Wi-Fi$|mt79|iwlwifi|r8169|igc · )/i.test(sensor.name))
    readonly property var filteredTemperatures: {
        const query = sensorQuery.trim().toLowerCase()
        return temperatures.filter(sensor => sensor.name.toLowerCase().includes(query))
            .sort((first, second) => first.name.toLowerCase().localeCompare(second.name.toLowerCase()))
    }
    readonly property var hotSensors: shownSensors(snapshot.temperatureAlerts)
    // hwmon power channels. A battery's channel is signed (negative while discharging), so it's
    // shown as a draw with its direction rather than a negative number.
    readonly property var powerSensors: (snapshot.power || []).map(sensor => {
        const [chip, channel] = sensor.name.split(" · ")
        const isBattery = /bat/i.test(chip)
        return {label: isBattery ? qsTr("Battery") : chip, channel: channel || "",
            value: Math.abs(sensor.value).toFixed(2) + " W",
            note: isBattery ? (sensor.value < 0 ? qsTr("discharging") : sensor.value > 0 ? qsTr("charging") : qsTr("idle"))
                : chip + (channel ? " · " + channel : "")}
    })

    function amount(value) {
        if (value === null || value === undefined)
            return "—"
        const units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]
        let unit = 0
        while (value >= 1024 && unit < units.length - 1) {
            value /= 1024
            ++unit
        }
        return value.toFixed(unit && value < 100 ? 1 : 0) + " " + units[unit]
    }

    function rate(value) { return value === null || value === undefined ? "—" : amount(value) + "/s" }
    function percent(value) { return value === null || value === undefined ? "—" : value.toFixed(1) + "%" }
    // Process CPU is sampled per core; people compare it with the whole computer.
    function wholeCpu(value) { return value === null || value === undefined || !coreNames.length ? null : value / coreNames.length }
    function usageShare(value) { return value > 0 && value < 0.1 ? "<0.1%" : percent(value) }
    function temperature(value) { return value === null || value === undefined ? "—" : value.toFixed(1) + " °C" }
    function frequency(clock, limit) {
        return clock === null || clock === undefined ? "—"
            : clock.toFixed(0) + " MHz" + (limit > 0 ? " / " + limit.toFixed(0) + " MHz" : "")
    }

    function appendSample(history, reading) {
        return reading === null || reading === undefined ? history : history.concat(reading).slice(-60)
    }

    function fanLabel(fan) {
        const label = fan.name.split(" · ").pop()
        const number = /^fan(\d+)$/i.exec(label)
        return number ? qsTr("Fan %1").arg(number[1]) : label
    }

    function fanSpeed(fan) {
        return fan.value === null ? qsTr("Unavailable") : qsTr("%1 RPM").arg(fan.value.toFixed(0))
    }

    function temperatureColor(sensor) {
        if (!(sensor.limit > 0))
            return muted
        const margin = sensor.limit - sensor.value
        if (margin <= 0)
            return heatRed
        if (margin <= 10)
            return heatYellow
        return heatGreen
    }

    function loadColor(fraction) {
        return fraction >= 0.9 ? heatRed : fraction >= 0.6 ? heatYellow : heatGreen
    }

    function elapsed(seconds) {
        const minutes = Math.floor(seconds / 60)
        const days = Math.floor(minutes / 1440)
        return (days ? days + "d " : "") + Math.floor(minutes / 60) % 24 + "h " + minutes % 60 + "m"
    }

    function resetBaseline() { previous = null }

    function milliseconds(value) { return value === null || value === undefined ? "—" : value.toFixed(value < 10 ? 1 : 0) + " ms" }

    // Your apps with open connections, busiest first, from the core (core/src/readings.rs).
    property var networkApps: []
    // Ping, off until a target is picked. dashboard.cpp runs it and reports each packet; ms is null when it got lost.
    property string pingTarget: "off"    // off, router, cloudflare, google
    property int pingCount: 10
    readonly property var pingCounts: [10, 30, 60]
    property bool pingRunning: false
    property string pingProblem: ""      // missing, offline
    signal startPing()
    signal stopPing()
    property var pings: []
    readonly property var pingTimes: pings.filter(ping => ping.ms !== null).map(ping => ping.ms)
    readonly property var lastPing: pings.length ? pings[pings.length - 1] : null
    readonly property var pingJitter: pingTimes.length < 2 ? null
        : pingTimes.slice(1).reduce((sum, value, index) => sum + Math.abs(value - pingTimes[index]), 0) / (pingTimes.length - 1)
    function clearPings() { pings = []; pingProblem = "" }
    function acceptPing(key, ms) {
        const late = pings.findIndex(ping => ping.key === key)   // a reply after "no answer yet"
        pings = late < 0 ? pings.concat({key: key, ms: ms}).slice(-60) : pings.map((ping, index) => index === late ? {key: key, ms: ms} : ping)
    }
    function signalWord(dbm) { return dbm >= -60 ? qsTr("Strong") : dbm >= -70 ? qsTr("Good") : dbm >= -80 ? qsTr("Weak") : qsTr("Very weak") }
    // Strong and Good are green, Weak is yellow, Very weak is red.
    function signalColor(dbm) { return dbm >= -70 ? heatGreen : dbm >= -80 ? heatYellow : heatRed }
    // Only read while a page shows it.
    readonly property var wifiLinks: snapshot.wifi || []
    readonly property var wifi: wifiLinks[0] || null
    function linkSpeed(link) {
        return [link.receive ? qsTr("↓ %1").arg(link.receive.toFixed(0)) : "", link.send ? qsTr("↑ %1").arg(link.send.toFixed(0)) : ""]
            .filter(Boolean).join("  ")
    }
    function wifiChannel(link) {
        return [link.channel ? qsTr("channel %1").arg(link.channel) : "", link.width ? qsTr("%1 MHz wide").arg(link.width) : ""].filter(Boolean).join(" · ")
    }
    // Each adapter's addresses, routers and DNS, from collectors that report them (networkInfo with --details).
    readonly property var adapterDetails: {
        const info = snapshot.networkInfo || {}
        const list = value => (value || []).join("\n")
        const counts = value => value ? qsTr("%1 received, %2 sent").arg(Number(value[0]).toLocaleString(Qt.locale(), "f", 0))
            .arg(Number(value[1]).toLocaleString(Qt.locale(), "f", 0)) : ""
        return Object.keys(info).filter(name => "ipv4" in info[name])
            .sort((a, b) => (info[b].state === "up") - (info[a].state === "up") || a.localeCompare(b))
            .map(name => {
                const adapter = info[name]
                const link = wifiLinks.find(found => found.name === name)
                const speed = adapter.receiveSpeed && adapter.sendSpeed && adapter.receiveSpeed !== adapter.sendSpeed
                    ? qsTr("↓ %1  ↑ %2 Mbit/s").arg(adapter.receiveSpeed.toFixed(0)).arg(adapter.sendSpeed.toFixed(0))
                    : adapter.receiveSpeed > 0 ? qsTr("%1 Mbit/s").arg(adapter.receiveSpeed.toFixed(0))
                    : link && linkSpeed(link) ? qsTr("%1 Mbit/s").arg(linkSpeed(link)) : ""
                return {title: [name, adapter.kind || ""].filter(Boolean).join(" · "), rows: [
                    {label: qsTr("Adapter"), value: adapter.description || ""},
                    {label: qsTr("State"), value: adapter.state || ""},
                    {label: qsTr("Link speed"), value: speed},
                    {label: qsTr("IPv4"), value: list(adapter.ipv4)},
                    {label: qsTr("IPv6"), value: list(adapter.ipv6)},
                    {label: (adapter.routers || []).length > 1 ? qsTr("Routers") : qsTr("Router"), value: list(adapter.routers)},
                    {label: qsTr("DNS servers"), value: list(adapter.dns)},
                    {label: qsTr("DNS suffix"), value: adapter.dnsSuffix || ""},
                    {label: qsTr("MAC address"), value: adapter.mac || ""},
                    {label: qsTr("MTU"), value: adapter.mtu ? String(adapter.mtu) : ""},
                    {label: qsTr("Errors"), value: counts(adapter.errors)},
                    {label: qsTr("Dropped"), value: counts(adapter.dropped)},
                ].filter(row => row.value !== "")}
            })
    }

    // Parts being slowed down by heat, held for ten seconds so a brief dip is readable (core/src/readings.rs).
    property var slowed: []

    // Records and drive stalls, kept by the collectors' history.rs across launches.
    property var history: ({})
    property var driveLog: ({})
    property string celebration: ""
    Timer { id: party; interval: 9000; onTriggered: monitor.celebration = "" }
    function celebrate(text) {
        celebration = text
        party.restart()
    }
    readonly property var records: [
        {key: "cpu", label: qsTr("Busiest CPU"), show: percent},
        {key: "temperature", label: qsTr("Hottest"), show: temperature},
        {key: "download", label: qsTr("Fastest download"), show: rate},
        {key: "upload", label: qsTr("Fastest upload"), show: rate}
    ].map(record => {
        const today = (history.today || {})[record.key], best = (history.best || {})[record.key]
        return {label: record.label, value: today ? record.show(today.value) : "—",
            note: [today && today.note ? today.note : "", best ? qsTr("record %1").arg(record.show(best.value)) : ""].filter(Boolean).join(" · ")}
    })
    function eventTime(seconds) { return new Date(seconds * 1000).toLocaleString(Qt.locale(), "ddd d MMM, HH:mm") }
    // Stalls Shrew measured, kernel errors and abrupt endings in one list. Repeated errors in the same minute fold together.
    readonly property var driveEvents: {
        const rows = (history.events || []).map(event => ({time: event.start, bad: event.wait >= 5, count: 1,
            title: qsTr("%1 stopped responding").arg(event.disk), text: qsTr("Waited about %1").arg(waitText(event.wait * 1000))}))
        for (const event of driveLog.events || []) {
            const title = event.kind === "crash" ? qsTr("Computer stopped without shutting down") : qsTr("Drive error")
            const twin = rows.find(row => row.title === title && event.kind === "error" && Math.abs(row.time - event.time) < 60)
            if (twin)
                ++twin.count
            else
                rows.push({time: event.time, bad: true, count: 1, title: title,
                    text: event.kind === "crash" ? qsTr("A freeze, power loss or forced power-off") : event.text})
        }
        return rows.sort((a, b) => b.time - a.time).slice(0, 20)
    }

    function waitText(value) { return value === null || value === undefined ? "—" : value === 0 ? qsTr("idle")
        : value < 10 ? value.toFixed(1) + " ms" : value < 1000 ? value.toFixed(0) + " ms" : (value / 1000).toFixed(1) + " s" }

    function total(rows, key) {
        return rows.some(row => row[key] !== null)
            ? rows.reduce((sum, row) => sum + (row[key] || 0), 0) : null
    }

    // GPU clock residency between two samples: ms spent at each clock since the last sample.
    function residencyDelta(now, old) {
        if (!now || !old || now.length !== old.length)
            return null
        const delta = now.map((row, index) => [row[0], Math.max(0, row[1] - old[index][1])])
        return delta.reduce((sum, row) => sum + row[1], 0) > 0 ? delta : null
    }

    // A sample, with everything worked out from it by the core (Tracker::accept in core/src/readings.rs). What is left
    // here depends on the window: hidden sensors, translated labels and the screen.
    function acceptSample(result) {
        const next = result.snapshot
        const old = previous
        const seconds = old ? next.time - old.time : 0
        processRows = next.processes || []
        slowed = result.slowed
        networkApps = result.networkApps
        networkRows = result.networkRows
        diskRows = result.diskRows
        cpuLoads = result.cpuLoads
        snapshot = next
        coreTrends = result.coreTrends
        netTrends = result.netTrends
        diskTrends = result.diskTrends
        graphicsTrends = result.graphicsTrends
        energyLog = result.energyLog
        notePower(next, old, seconds)

        const live = next.batteryNow || {}
        const values = {cpu: cpuLoads.cpu, memory: next.mem.MemTotal ? memoryPercent : null,
            receive: total(networkRows, "down"), send: total(networkRows, "up"),
            diskRead: total(physicalDisks, "down"), diskWrite: total(physicalDisks, "up"),
            temperature: temperatures.length ? Math.max(0, temperatures[0].value) : null,
            wifi: wifi ? wifi.signal + 100 : null,
            batteryWatts: live.watts === undefined ? null : live.watts,
            batteryPercent: live.percentage === undefined ? null : live.percentage}
        const points = {}
        for (const key of Object.keys(values)) {
            points[key] = appendSample(trends[key] || [], values[key])
        }
        trends = points
        previous = next
        sampleFailed = false
        if (next.history) {
            history = next.history
            const fresh = (next.history.fresh || [])[0]
            if (fresh)
                celebrate(fresh === "download" ? qsTr("Fastest download ever!") : qsTr("Fastest upload ever!"))
        }
    }

    readonly property bool processGpu: processRows.some(row => row.gpuTime !== null && row.gpuTime !== undefined)
    readonly property bool processNet: processRows.some(row => Boolean(row.sockets))
    readonly property var processColumns: [
        {title: qsTr("Process"), key: "name", size: -1, show: String},
        {title: qsTr("PID"), key: "pid", size: 68, show: String},
        {title: qsTr("User"), key: "user", size: 92, show: String, wide: true},
        {title: qsTr("CPU"), key: "cpu", size: 76, show: value => usageShare(wholeCpu(value))},
        {title: qsTr("GPU"), key: "gpu", size: 70, show: usageShare, hidden: !processGpu},
        {title: qsTr("Disk"), key: "disk", size: 92, show: rate},
        {title: qsTr("Network"), key: "net", size: 92, show: rate, hidden: !processNet},
        {title: qsTr("Memory"), key: "rss", size: 92, show: amount},
        {title: qsTr("Threads"), key: "threads", size: 78, show: String, wide: true}
    ].filter(column => !column.hidden && (!column.wide || room >= 800))
    readonly property var heatMetrics: [
        {key: "cpu", title: qsTr("CPU usage"), heading: qsTr("Process CPU heatmap")},
        {key: "rss", title: qsTr("Resident memory"), heading: qsTr("Process memory heatmap")},
        {key: "disk", title: qsTr("Disk activity"), heading: qsTr("Process disk heatmap")}
    ].concat(processNet || heatmapMetric === "net" ? [{key: "net", title: qsTr("Network activity"), heading: qsTr("Process network heatmap")}] : [])
     .concat(processGpu || heatmapMetric === "gpu" ? [{key: "gpu", title: qsTr("GPU usage"), heading: qsTr("Process GPU heatmap")}] : [])
    readonly property var heatMetric: heatMetrics.find(metric => metric.key === heatmapMetric) || heatMetrics[0]
    readonly property var filteredProcesses: {
        const query = processQuery.trim().toLowerCase()
        const exactPid = /^\d+$/.test(query)
        const rows = processRows.filter(row => !query || (exactPid ? String(row.pid) === query
            : row.name.toLowerCase().includes(query) || row.user.toLowerCase().includes(query)))
        const key = sortKey
        const direction = descending ? -1 : 1
        return rows.sort((a, b) => {
            if (a[key] === null || b[key] === null)
                return (a[key] === null ? 1 : 0) - (b[key] === null ? 1 : 0) || a.pid - b.pid
            const order = typeof a[key] === "string" ? a[key].localeCompare(b[key]) : a[key] - b[key]
            return order * direction || a.pid - b.pid
        })
    }

    function orderBy(key) {
        if (sortKey === key)
            descending = !descending
        else {
            sortKey = key
            descending = key !== "name" && key !== "pid" && key !== "user"
        }
    }

    // One hue, quiet to strong, kept dark (or light) enough for ink on top.
    readonly property var heatColors: [0.08, 0.15, 0.22, 0.29, 0.36, 0.43].map(weight => blend(surface, accent, weight))
    readonly property var heatRows: {
        const key = heatmapMetric
        const rows = filteredProcesses.filter(row => row[key] > 0)
            .sort((first, second) => second[key] - first[key] || first.pid - second.pid)
        const shown = rows.slice(0, 35).map(row => ({name: row.name, pid: row.pid, weight: row[key]}))
        const remaining = rows.slice(shown.length)
        if (remaining.length)
            shown.push({name: qsTr("Other processes (%1)").arg(remaining.length),
                pid: null, weight: remaining.reduce((sum, row) => sum + row[key], 0)})
        return shown
    }

    readonly property bool wideMenu: width >= 960
    readonly property int menuWidth: wideMenu ? 196 : 64
    readonly property real room: width - menuWidth
    readonly property int cardColumns: room >= 900 ? 3 : 2
    readonly property int tileColumns: room >= 900 ? 4 : room >= 720 ? 3 : 2

    Shortcut { sequence: "Ctrl+T"; onActivated: monitor.cycleTheme() }

    Shortcut {
        sequence: "Ctrl+F"
        onActivated: {
            monitor.page = monitor.processesPage
            focusSearch()
        }
    }

    component Heading: Label {
        property real size: 18
        property bool literal: false    // names from the system: keep their case, use the desktop font
        property real fontScale: literal ? 1 : monitor.look.headingScale || 1
        color: monitor.ink
        font.pixelSize: Math.round(size * fontScale)
        font.family: !literal && monitor.look.font || Application.font.family
        font.weight: literal ? Font.DemiBold : monitor.look.weight
        font.variableAxes: ({wght: monitor.look.weight})
        textFormat: Text.PlainText
    }

    // A large reading in the theme's display font.
    component Figure: Heading {
        size: 28
        fontScale: monitor.look.numberScale
        topPadding: monitor.look.numberGap || 0
        bottomPadding: topPadding
    }

    component Caption: Label {
        color: monitor.muted
        font.pixelSize: 12
        textFormat: Text.PlainText
    }

    // A small (i) that explains a panel on hover or tap, in place of a paragraph under it.
    component InfoDot: Rectangle {
        id: dot
        property string text
        implicitWidth: 18
        implicitHeight: 18
        radius: 9
        color: "transparent"
        border.color: monitor.muted
        border.width: 1
        Accessible.role: Accessible.StaticText
        Accessible.name: text
        Label {
            anchors.centerIn: parent
            text: "i"
            color: monitor.muted
            font.pixelSize: 12
            font.bold: true
        }
        HoverHandler { id: dotHover }
        TapHandler { onTapped: dot.shown = !dot.shown }
        property bool shown: false
        ToolTip.visible: dotHover.hovered || shown
        ToolTip.text: text
        ToolTip.delay: 300
    }

    component SectionTitle: RowLayout {
        property alias text: sectionHeading.text
        Layout.fillWidth: true
        Layout.topMargin: 8
        Heading { id: sectionHeading; size: 15; Layout.fillWidth: true; elide: Text.ElideRight }
    }

    component Panel: Rectangle {
        id: panel
        property bool raised: false
        color: monitor.surface
        border.color: monitor.panelLine
        border.width: monitor.look.line
        radius: monitor.look.radius
        Layout.fillWidth: true

        Rectangle {   // hard drop shadow, for the themes that have one
            visible: panel.raised && monitor.look.shadow > 0
            z: -1
            x: monitor.look.shadow
            y: monitor.look.shadow
            width: parent.width
            height: parent.height
            radius: parent.radius
            color: monitor.darkTheme ? "#000000" : monitor.ink
        }
    }

    component Meter: Rectangle {
        id: meter
        property real fraction: 0
        property color fillColor: monitor.mint
        implicitHeight: 8
        radius: Math.min(height / 2, monitor.look.radius)
        color: monitor.borderColor

        Rectangle {
            width: parent.width * Math.max(0, Math.min(1, parent.fraction))
            height: parent.height
            radius: parent.radius
            color: parent.fillColor
            Behavior on width { enabled: monitor.moving; NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
        }
        Repeater {   // notches turn the bar into blocks
            model: monitor.look.chart === "blocks" || monitor.look.chart === "scan" ? Math.max(0, Math.floor(meter.width / 10)) : 0
            Rectangle { required property int index; x: index * 10 + 8; width: 2; height: meter.height; color: monitor.surface }
        }
    }

    // One reading in its own box: a caption, the value, and an optional note. Fixed height and
    // elided text, so a long value can't spill into its neighbour.
    component StatTile: Panel {
        id: tile
        property string label
        property string value
        property string note
        property color valueColor: monitor.ink
        property real fraction: -1
        property color meterColor: monitor.loadColor(fraction)
        property color noteColor: monitor.muted
        Layout.preferredWidth: 1
        implicitHeight: 88
        ToolTip.visible: tileHover.hovered && (tileValue.truncated || tileNote.truncated)
        ToolTip.text: [label, value, note].filter(Boolean).join("\n")
        HoverHandler { id: tileHover }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 2
            Caption { text: tile.label; Layout.fillWidth: true; elide: Text.ElideRight }
            Label {
                id: tileValue
                // Readings wear the display font; names and ids keep their own case and font.
                readonly property bool reading: /^[-\d][\d.,]*(\s|%|$)/.test(tile.value)
                Layout.fillWidth: true
                text: tile.value || "—"
                color: tile.valueColor
                font.pixelSize: Math.round(reading ? 18 * monitor.look.numberScale : 17)
                font.family: reading && monitor.look.font || Application.font.family
                font.weight: reading ? monitor.look.weight : Font.DemiBold
        font.variableAxes: ({wght: monitor.look.weight})
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Caption { id: tileNote; visible: tile.note.length > 0; text: tile.note; color: tile.noteColor; Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 11 }
            Meter { visible: tile.fraction >= 0; fraction: tile.fraction; fillColor: tile.meterColor; Layout.fillWidth: true }
            Item { Layout.fillHeight: true }
        }
    }

    component TemperatureCard: Panel {
        id: thermal
        property string label
        property var reading
        property var limit: null
        property string limitLabel: qsTr("Hardware limit %1")
        readonly property color statusColor: limit > 0 && reading != null
            ? monitor.temperatureColor({value: reading, limit: limit}) : monitor.ink
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        implicitHeight: thermalBody.implicitHeight + 24

        ColumnLayout {
            id: thermalBody
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 12
            spacing: 5
            Caption { Layout.fillWidth: true; elide: Text.ElideRight; text: thermal.label }
            Figure { text: monitor.temperature(thermal.reading); size: 25; color: thermal.statusColor }
            Meter {
                Layout.fillWidth: true
                visible: thermal.limit > 0 && thermal.reading != null
                fraction: thermal.limit > 0 ? thermal.reading / thermal.limit : 0
                fillColor: thermal.statusColor
            }
            Caption {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: thermal.limit > 0 ? thermal.limitLabel.arg(monitor.temperature(thermal.limit))
                    : thermal.reading == null ? qsTr("Reading unavailable") : qsTr("No limit reported")
            }
        }
    }

    component TemperatureGrid: GridLayout {
        property var readings: []
        visible: readings.length > 0
        Layout.fillWidth: true
        columns: monitor.tileColumns
        uniformCellWidths: true
        rowSpacing: 10
        columnSpacing: 10
        Repeater {
            model: readings
            TemperatureCard {
                required property var modelData
                label: modelData.name
                reading: modelData.value
                limit: modelData.limit
            }
        }
    }

    // A chart in a box: label, current value, a line chart, an optional note.
    component ChartBox: Panel {
        id: chartBox
        property string label
        property string value
        property string note
        property var series: []
        property var secondarySeries: []
        property var positions: []
        property color accent: monitor.mint
        property color secondaryAccent: monitor.violet
        property real maxValue: 100
        property var format: monitor.percent
        property int chartHeight: 110
        property color valueColor: monitor.ink
        Layout.preferredWidth: 1
        implicitHeight: chartBody.implicitHeight + 24

        ColumnLayout {
            id: chartBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                Rectangle { implicitWidth: 9; implicitHeight: 9; radius: Math.min(5, monitor.look.radius); color: chartBox.accent }
                Caption { text: chartBox.label; color: monitor.ink; font.weight: Font.DemiBold; Layout.fillWidth: true; elide: Text.ElideRight }
                Figure { text: chartBox.value; size: 15; color: chartBox.valueColor }
            }
            Trend {
                Layout.fillWidth: true
                Layout.preferredHeight: chartBox.chartHeight
                samples: chartBox.series
                secondarySamples: chartBox.secondarySeries
                positions: chartBox.positions
                ink: chartBox.accent
                secondaryInk: chartBox.secondaryAccent
                gridColor: monitor.borderColor
                ceiling: chartBox.maxValue
                format: chartBox.format
            }
            Caption {
                text: chartBox.note || " "
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
        }
    }

    component Metric: Panel {
        id: metric
        property string label
        property string value
        property string subtitle
        property string status          // after the subtitle, in its own color
        property color statusColor: monitor.muted
        property var series: []
        property var secondarySeries: []
        property color secondaryAccent: monitor.violet
        property string actionLabel
        property string secondaryActionLabel
        property string valueLabel
        property real fraction: -1
        signal clicked()
        signal secondaryClicked()
        property color accent: monitor.mint
        property real maxValue: 100
        property string icon
        property var format: monitor.percent
        raised: true
        implicitHeight: 236
        Layout.preferredWidth: 1
        border.color: cardTarget.containsMouse || metricAction.hovered || extraAction.hovered
            ? metric.accent : monitor.panelLine

        MouseArea {
            id: cardTarget
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: metric.clicked()
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 15
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                spacing: 9
                Rectangle {
                    implicitWidth: 28
                    implicitHeight: 28
                    radius: Math.min(9, monitor.look.radius)
                    color: metric.accent
                    PageIcon { anchors.centerIn: parent; width: 18; height: 18; name: metric.icon; ink: monitor.surface }
                }
                Caption { text: metric.label; color: monitor.ink; font.pixelSize: 13; font.weight: Font.DemiBold; Layout.fillWidth: true; elide: Text.ElideRight }
            }
            RowLayout {
                Layout.fillWidth: true
                Figure { text: metric.value; size: 29; elide: Text.ElideRight; Layout.maximumWidth: metric.width - 30 }
                Caption { text: metric.valueLabel; Layout.fillWidth: true; elide: Text.ElideRight }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Caption { text: metric.subtitle; Layout.fillWidth: metric.status === ""; elide: Text.ElideRight }
                Caption { visible: metric.status !== ""; text: metric.status; color: metric.statusColor; Layout.fillWidth: true; elide: Text.ElideRight }
            }
            Meter { visible: metric.fraction >= 0; fraction: metric.fraction; fillColor: metric.accent; Layout.fillWidth: true; Layout.topMargin: 3 }
            Trend {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: 7
                samples: metric.series
                ink: metric.accent
                secondarySamples: metric.secondarySeries
                secondaryInk: metric.secondaryAccent
                gridColor: monitor.borderColor
                ceiling: metric.maxValue
                format: metric.format
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                ToolButton {
                    id: metricAction
                    implicitHeight: 36
                    text: metric.actionLabel + " →"
                    font.pixelSize: 12
                    onClicked: metric.clicked()
                }
                Item { Layout.fillWidth: true }
                ToolButton {
                    id: extraAction
                    visible: metric.secondaryActionLabel.length > 0
                    implicitHeight: 36
                    text: metric.secondaryActionLabel + " →"
                    font.pixelSize: 12
                    onClicked: metric.secondaryClicked()
                }
            }
        }
    }

    component Detail: Panel {
        id: detail
        property string label
        property string value
        property string note
        property color valueColor: monitor.mint
        property real fraction: -1
        implicitHeight: detailContent.implicitHeight + 24

        ColumnLayout {
            id: detailContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 5

            RowLayout {
                Layout.fillWidth: true
                Heading { text: detail.label; size: 14; Layout.fillWidth: true; elide: Text.ElideRight }
                Label { text: detail.value; color: detail.valueColor; textFormat: Text.PlainText }
            }
            Caption { visible: detail.note.length > 0; text: detail.note; Layout.fillWidth: true; wrapMode: Text.Wrap }
            Meter { visible: detail.fraction >= 0; fraction: detail.fraction; Layout.fillWidth: true }
        }
    }

    // A segmented switch for a view option, e.g. Heatmap | List. Drawn here rather than relying on
    // the style's "highlighted" button, which looks different (or not at all) between styles.
    component ViewSwitch: Rectangle {
        id: viewSwitch
        property var options: []     // [{key, title}]
        property string current
        signal picked(string key)
        implicitWidth: switchRow.implicitWidth + 4
        implicitHeight: 32
        radius: Math.min(8, monitor.look.radius)
        color: monitor.surface
        border.color: monitor.borderColor
        Row {
            id: switchRow
            anchors.centerIn: parent
            spacing: 2
            Repeater {
                model: viewSwitch.options
                AbstractButton {
                    id: segment
                    required property var modelData
                    readonly property bool selected: viewSwitch.current === modelData.key
                    implicitWidth: segmentLabel.implicitWidth + 24
                    implicitHeight: 28
                    hoverEnabled: true
                    Accessible.name: modelData.title
                    Accessible.checked: selected
                    background: Rectangle {
                        radius: Math.min(6, monitor.look.radius)
                        color: segment.selected ? monitor.accent
                            : segment.hovered ? monitor.alternateSurface : "transparent"
                    }
                    contentItem: Label {
                        id: segmentLabel
                        text: segment.modelData.title
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.pixelSize: 12
                        color: segment.selected ? monitor.surface : monitor.ink
                    }
                    onClicked: viewSwitch.picked(modelData.key)
                }
            }
        }
    }

    // Label/value pairs in aligned columns: pairs per row set by `pairs`.
    component InfoGrid: GridLayout {
        id: infoGrid
        property var rows: []        // [{label, value}]
        property int pairs: 1
        property int labelWidth: 110
        columns: pairs * 2
        columnSpacing: 14
        rowSpacing: 7
        Repeater {
            model: infoGrid.rows.length * 2
            Label {
                id: cell
                required property int index
                readonly property var row: infoGrid.rows[Math.floor(index / 2)]
                readonly property bool isLabel: index % 2 === 0
                Layout.preferredWidth: isLabel ? infoGrid.labelWidth : 1
                Layout.fillWidth: !isLabel
                Layout.alignment: Qt.AlignTop
                text: row ? (isLabel ? row.label : row.value) : ""
                color: isLabel ? monitor.muted : monitor.ink
                font.pixelSize: isLabel ? 12 : 13
                elide: isLabel ? Text.ElideRight : Text.ElideNone
                wrapMode: isLabel ? Text.NoWrap : Text.Wrap
                textFormat: Text.PlainText
            }
        }
    }

    component UnavailableFans: Panel {
        visible: monitor.unavailableFans.length > 0
        implicitHeight: disclosure.implicitHeight + 8

        ColumnLayout {
            id: disclosure
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 12
            anchors.topMargin: 4
            anchors.bottomMargin: 4
            spacing: 2

            ToolButton {
                id: reveal
                checkable: true
                implicitHeight: 30
                text: (checked ? "▾  " : "▸  ") + qsTr("Unavailable fans (%1)").arg(monitor.unavailableFans.length)
                Accessible.name: qsTr("Unavailable fan readings")
            }

            Caption {
                visible: reveal.checked
                Layout.fillWidth: true
                Layout.leftMargin: 8
                Layout.bottomMargin: 6
                wrapMode: Text.Wrap
                text: monitor.unavailableFans.map(fan => monitor.fanLabel(fan)).join("  ·  ")
            }
        }
    }

    // CPU at a glance: its history is the hills, and the shrew runs as hard as the CPU does.
    component Hero: Panel {
        id: hero
        objectName: "hero"
        raised: true
        implicitHeight: 264
        readonly property bool still: !monitor.moving

        Backdrop {
            anchors.fill: parent
            anchors.margins: monitor.look.line
            radius: Math.max(0, hero.radius - monitor.look.line)
            scene: monitor.scene
            clock: monitor.sceneClock
            plainTop: monitor.blend(monitor.surface, monitor.accent, 0.10)
            plainBottom: monitor.blend(monitor.surface, monitor.accent, 0.30)
        }
        RageWash {
            anchors.fill: parent
            anchors.margins: monitor.look.line
            radius: Math.max(0, hero.radius - monitor.look.line)
        }
        Trend {
            anchors.left: card.right
            anchors.right: parent.right
            anchors.bottom: ground.top
            anchors.leftMargin: 14
            anchors.rightMargin: monitor.look.line
            height: parent.height - ground.height - 40
            samples: monitor.trends.cpu || []
            ink: monitor.accent
            grid: false
            format: monitor.percent
        }
        Rectangle {
            id: ground
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: monitor.look.line
            height: 34
            bottomLeftRadius: Math.max(0, hero.radius - monitor.look.line)
            bottomRightRadius: bottomLeftRadius
            color: monitor.blend(monitor.surface, monitor.accent, 0.16)
            clip: true
            Rectangle { width: parent.width; height: 3; color: monitor.accent }
            Repeater {
                model: Math.ceil(ground.width / 70) + 1
                Rectangle {
                    required property int index
                    x: index * 70 - monitor.groundShift % 70
                    y: 16
                    width: 30
                    height: 5
                    radius: Math.min(3, monitor.look.radius)
                    color: monitor.accent
                    opacity: 0.6
                }
            }
        }
        RunningShrew {
            id: runner
            property real hop: 0
            width: 156
            height: 108
            x: card.x + card.width + (hero.width - card.x - card.width) * 0.46 - width / 2
                + monitor.rage * 0.16 * (hero.width - card.x - card.width) * Math.sin(monitor.stride * 0.11)   // charges back and forth
            y: ground.y - height + 11 - hop
            stride: monitor.stride
            effort: monitor.napping ? 0 : hero.still ? 0.5 : monitor.energy
            asleep: monitor.napping && !monitor.celebration
            hot: monitor.hotSensors.length > 0
            rage: monitor.rage
            pixel: Boolean(monitor.look.pixel)
            outfit: monitor.shownOutfit
            fur: monitor.look.fur
            belly: monitor.look.belly
            outline: monitor.look.chart === "comic" ? monitor.ink : "transparent"
            SequentialAnimation {
                id: jump
                NumberAnimation { target: runner; property: "hop"; to: 62; duration: 230; easing.type: Easing.OutQuad }
                NumberAnimation { target: runner; property: "hop"; to: 0; duration: 260; easing.type: Easing.InQuad }
                PauseAnimation { duration: 500 }
            }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            TapHandler { enabled: monitor.motion !== "off"; onTapped: jump.restart() }
            Connections {
                target: monitor
                function onCelebrationChanged() { if (monitor.celebration && monitor.motion !== "off") jump.restart() }
            }
        }
        Repeater {   // confetti
            model: monitor.celebration && monitor.moving ? 36 : 0
            Rectangle {
                required property int index
                readonly property real fall: (Themes.scatter(index, 3) + monitor.stride * 0.05 + monitor.sceneClock * 0.2) % 1
                x: card.x + card.width + Themes.scatter(index, 1) * (hero.width - card.width - 40)
                y: 6 + fall * (ground.y - 14)
                width: 7
                height: 11
                rotation: 360 * fall + index * 40
                color: [monitor.accent, monitor.mint, monitor.blue, monitor.amber, monitor.violet][index % 5]
            }
        }
        Rectangle {
            visible: monitor.celebration !== "" || jump.running || monitor.napping || runner.hot || monitor.raging
            x: runner.x + runner.width - 18
            y: runner.y - 8
            width: bubble.implicitWidth + 18
            height: bubble.implicitHeight + 8
            radius: Math.min(height / 2, monitor.look.radius)
            color: monitor.surface
            border.color: monitor.panelLine
            border.width: monitor.look.line
            Heading { id: bubble; anchors.centerIn: parent; size: 15; text: monitor.celebration || (monitor.raging ? qsTr("GRRRR!") : jump.running ? qsTr("Squeak!") : runner.hot ? qsTr("Phew!") : qsTr("zzz")) }
        }
        Rectangle {
            id: card
            x: 14
            y: 14
            width: 246
            height: ground.y - 26
            radius: Math.max(0, hero.radius - 5)
            color: Qt.alpha(monitor.surface, 0.95)
            border.color: monitor.panelLine
            border.width: monitor.look.line
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                anchors.bottomMargin: 10
                spacing: 2
                RowLayout {
                    Layout.fillWidth: true
                    Heading { text: qsTr("CPU"); Layout.fillWidth: true }
                    Heading { text: monitor.mood; color: monitor.hotSensors.length ? monitor.heatRed : monitor.ink }
                }
                Figure { text: monitor.percent(monitor.cpuLoads.cpu); size: 54; Layout.fillWidth: true; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 28 }
                Caption {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: [monitor.cpuTemperature ? monitor.temperature(monitor.cpuTemperature.value) : "",
                        monitor.busiestCore === null ? qsTr("Waiting for CPU samples")
                            : qsTr("Busiest core %1").arg(monitor.percent(monitor.busiestCore))].filter(Boolean).join(" · ")
                }
                Item { Layout.fillHeight: true }
                RowLayout {
                    Layout.fillWidth: true
                    ActionButton { text: qsTr("Top processes"); Layout.fillWidth: true; onClicked: monitor.openProcesses("cpu", monitor.processView === "heatmap") }
                    ActionButton { text: qsTr("Cores"); onClicked: monitor.page = monitor.cpuPage }
                }
            }
        }
    }

    // A labelled row of choices on the Customize page.
    component Choice: Panel {
        id: choice
        property string label
        property string note
        property var options: []
        property string current
        signal picked(string key)
        implicitHeight: choiceBody.implicitHeight + 28
        ColumnLayout {
            id: choiceBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 8
            Heading { text: choice.label; size: 16 }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: choice.options
                    ActionButton {
                        required property var modelData
                        text: modelData.title
                        selected: choice.current === modelData.key
                        Accessible.checked: selected
                        onClicked: choice.picked(modelData.key)
                    }
                }
            }
            Caption { visible: choice.note !== ""; text: choice.note; Layout.fillWidth: true; wrapMode: Text.Wrap }
        }
    }

    // Only the open page exists: hidden ones would cost memory, and CPU on every sample.
    component LazyPage: Loader {
        id: lazy
        property int page
        default property Component view
        active: monitor.page === page && !monitor.resting
        sourceComponent: lazy.view
    }

    component PageScroll: ScrollView {
        id: scroller
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        clip: true

        function scrollTo(y) {
            const flickable = contentItem
            flickable.contentY = Math.max(0, Math.min(y, flickable.contentHeight - flickable.height))
        }
    }

    // ── Background and menu ──────────────────────────────────────────────────────────
    Backdrop {
        id: windowBackdrop
        objectName: "windowBackdrop"
        anchors.fill: parent
        visible: monitor.scene !== "plain" && !monitor.showsPicture && !monitor.resting
        scene: visible ? monitor.scene : "plain"
        distant: true
        // On Overview the big panel at the top shows the moving scene, so the window's background holds still where it
        // was rather than moving twice.
        Binding on clock {
            when: monitor.page !== monitor.overviewPage
            value: monitor.sceneClock
            restoreMode: Binding.RestoreNone
        }
    }
    Image {
        id: picture
        anchors.fill: parent
        visible: monitor.showsPicture
        source: monitor.wallpaper === "picture" ? monitor.wallpaperPicture : ""
        sourceSize.width: 2560
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }
    RageWash { anchors.fill: parent }
    Rectangle {   // keeps text readable over any scene or picture
        anchors.fill: parent
        color: monitor.color
        opacity: monitor.showsPicture || monitor.wallpaper !== "theme" ? 0.84 : 0.66
    }
    DropArea {
        anchors.fill: parent
        onDropped: drop => {
            const file = drop.urls.find(url => /\.(png|jpe?g|webp|bmp|svg)$/i.test(String(url)))
            if (file)
                monitor.usePicture(file)
        }
    }
    function usePicture(file) {
        setOption("wallpaperPicture", String(file))
        setOption("wallpaper", "picture")
    }

    Rectangle {
        id: menu
        width: monitor.menuWidth
        height: parent.height
        color: Qt.alpha(monitor.surface, 0.94)
        Rectangle { anchors.right: parent.right; width: monitor.look.line; height: parent.height; color: monitor.panelLine }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 6
                spacing: 8
                ShrewIcon {
                    Layout.preferredWidth: 40
                    Layout.preferredHeight: 40
                    cpu: monitor.cpuLoads.cpu == null ? -1 : monitor.cpuLoads.cpu / 100
                    memory: monitor.mem.MemTotal ? monitor.memoryPercent / 100 : -1
                    hot: monitor.hotSensors.length > 0
                    ink: monitor.ink
                    activityColor: monitor.accent
                    alert: monitor.heatRed
                }
                ColumnLayout {
                    visible: monitor.wideMenu
                    spacing: 0
                    Figure { text: qsTr("Shrew"); size: 24 }
                    Caption {
                        font.pixelSize: 11
                        color: monitor.paused || monitor.sampleFailed ? monitor.heatYellow : monitor.muted
                        text: monitor.paused ? qsTr("Paused") : monitor.sampleFailed ? qsTr("Stale")
                            : monitor.snapshot.time ? (monitor.batteryPowered ? qsTr("Live · %1 s on battery") : qsTr("Live · %1 s"))
                                .arg(monitor.sampleMs / 1000) : qsTr("Connecting…")
                    }
                }
            }
            ListView {
                id: menuList
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: 4
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                model: monitor.tabs
                delegate: AbstractButton {
                    id: entry
                    required property var modelData
                    readonly property bool current: monitor.page === modelData.page
                    width: menuList.width
                    height: Math.max(30, Math.min(38, menuList.height / monitor.tabs.length - menuList.spacing))
                    hoverEnabled: true
                    Accessible.role: Accessible.PageTab
                    Accessible.name: modelData.title
                    Accessible.selected: current
                    ToolTip.visible: hovered && !monitor.wideMenu
                    ToolTip.text: modelData.title
                    onClicked: monitor.page = modelData.page
                    background: Rectangle {
                        radius: Math.min(12, monitor.look.radius)
                        color: entry.current ? monitor.accent : entry.hovered ? monitor.alternateSurface : "transparent"
                        border.width: entry.visualFocus ? 2 : 0
                        border.color: monitor.ink
                        // Red alert in the kernel log (a flood, a failed suspend, a crash): the entry flashes until
                        // Clear, even with moving animations off, because it is a warning, not decoration.
                        Rectangle {
                            id: kernelFlash
                            objectName: entry.modelData.key === "kernel" ? "kernelFlash" : ""
                            readonly property bool on: entry.modelData.key === "kernel" && monitor.kernelTrouble === "bad"
                            anchors.fill: parent
                            radius: parent.radius
                            visible: on
                            color: monitor.heatRed
                            opacity: 0
                            SequentialAnimation on opacity {
                                running: kernelFlash.on && monitor.visible
                                loops: Animation.Infinite
                                NumberAnimation { to: 0.6; duration: 500; easing.type: Easing.InOutSine }
                                NumberAnimation { to: 0.1; duration: 700; easing.type: Easing.InOutSine }
                            }
                        }
                    }
                    contentItem: Item {
                        PageIcon {
                            id: tabIcon
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            name: entry.modelData.key
                            ink: entry.current ? monitor.surface : monitor.ink
                        }
                        Rectangle {   // something unusual in the kernel log
                            visible: entry.modelData.key === "kernel" && monitor.kernelTrouble !== ""
                            x: tabIcon.x + tabIcon.width - (monitor.kernelTrouble === "bad" ? 7 : 5)
                            y: tabIcon.y - (monitor.kernelTrouble === "bad" ? 5 : 3)
                            width: monitor.kernelTrouble === "bad" ? 13 : 9
                            height: width; radius: width / 2
                            color: monitor.kernelColor
                            border.color: monitor.surface
                            border.width: 1
                        }
                        Label {
                            visible: monitor.wideMenu
                            x: 36
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.modelData.title
                            textFormat: Text.PlainText
                            color: entry.current ? monitor.surface : monitor.ink
                            font.pixelSize: 14
                            font.weight: entry.current ? Font.DemiBold : Font.Normal
                        }
                    }
                }
            }
            ViewSwitch {
                visible: monitor.wideMenu
                Layout.fillWidth: true
                // Sets the interval for the power source in use, so battery and charger each keep their own.
                Accessible.name: monitor.batteryPowered ? qsTr("Sampling interval on battery") : qsTr("Sampling interval")
                options: (monitor.batteryPowered ? [1000, 2000, 5000, 10000] : [1000, 2000, 5000])
                    .map(ms => ({key: String(ms), title: qsTr("%1 s").arg(ms / 1000)}))
                current: String(monitor.sampleMs)
                onPicked: key => monitor.setOption(monitor.batteryPowered ? "batteryRefreshMs" : "refreshMs", Number(key))
            }
            ActionButton {
                Layout.fillWidth: true
                leftPadding: 4
                rightPadding: 4
                Accessible.name: monitor.paused ? qsTr("Resume") : qsTr("Pause")
                text: monitor.wideMenu ? Accessible.name : ""
                selected: monitor.paused
                onClicked: monitor.paused = !monitor.paused
                PageIcon {
                    visible: !monitor.wideMenu
                    anchors.centerIn: parent
                    name: monitor.paused ? "play" : "pause"
                    ink: monitor.paused ? monitor.surface : monitor.ink
                }
            }
            Caption {
                id: releaseStatus
                readonly property bool updateAvailable: monitor.availableRelease !== ""
                readonly property string installedVersion: Qt.application.version
                readonly property string description: updateAvailable ? qsTr("Update to %1").arg(monitor.availableRelease)
                    : monitor.releaseChecked ? qsTr("%1 · Current").arg(installedVersion)
                    : qsTr("Version %1").arg(installedVersion)
                Layout.alignment: Qt.AlignHCenter
                Layout.maximumWidth: menu.width - 20
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: monitor.wideMenu ? description : updateAvailable ? monitor.availableRelease
                    : monitor.releaseChecked ? qsTr("%1\nCurrent").arg(installedVersion) : installedVersion
                color: updateAvailable ? monitor.accent : monitor.muted
                font.underline: updateAvailable
                font.bold: activeFocus
                activeFocusOnTab: updateAvailable
                Accessible.role: updateAvailable ? Accessible.Link : Accessible.StaticText
                Accessible.name: description
                Accessible.onPressAction: openReleases()
                Keys.onReturnPressed: openReleases()
                Keys.onSpacePressed: openReleases()
                ToolTip.visible: releaseHover.hovered && !monitor.wideMenu
                ToolTip.text: description

                function openReleases() {
                    if (updateAvailable)
                        Qt.openUrlExternally(monitor.sourceUrl + "/releases")
                }

                HoverHandler {
                    id: releaseHover
                    cursorShape: releaseStatus.updateAvailable ? Qt.PointingHandCursor : Qt.ArrowCursor
                }
                TapHandler {
                    enabled: releaseStatus.updateAvailable
                    onTapped: releaseStatus.openReleases()
                }
            }
        }
    }

    ColumnLayout {
        objectName: "monitorContent"
        anchors.fill: parent
        anchors.margins: 20
        anchors.leftMargin: monitor.menuWidth + 20
        spacing: 14

        Caption {
            Layout.fillWidth: true
            visible: monitor.sampleFailed || monitor.batteryProblem !== "" || monitor.hotSensors.length > 0 || monitor.slowed.length > 0
            color: monitor.amber
            wrapMode: Text.Wrap
            text: monitor.sampleFailed ? qsTr("A sample failed. Displayed readings may be stale.")
                : monitor.batteryProblem !== "" ? monitor.batteryProblem
                : monitor.slowed.length ? qsTr("Running slower to cool down · %1").arg(monitor.slowed.join(", "))
                : qsTr("Temperature limit reached · %1").arg(monitor.hotSensors.map(
                    sensor => sensor.name + " " + monitor.temperature(sensor.value)).join(", "))
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: monitor.page

            // ── Overview ──────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.overviewPage
            PageScroll {
                ColumnLayout {
                    width: parent.width - monitor.look.shadow
                    spacing: 12

                    Hero {}

                    Panel {
                        visible: monitor.kernelTroubleAlerts.length > 0
                        border.color: monitor.kernelColor
                        border.width: 2
                        implicitHeight: kernelBanner.implicitHeight + 20
                        RowLayout {
                            id: kernelBanner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.margins: 12
                            spacing: 10
                            Rectangle { implicitWidth: 10; implicitHeight: 10; radius: 5; color: monitor.kernelColor }
                            Label {
                                Layout.fillWidth: true
                                text: (monitor.kernelTroubleAlerts[0] || {}).text || ""
                                    + (monitor.kernelTroubleAlerts.length > 1 ? qsTr("  (and %1 more)").arg(monitor.kernelTroubleAlerts.length - 1) : "")
                                color: monitor.ink
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                maximumLineCount: 2
                                wrapMode: Text.Wrap
                            }
                            ActionButton { text: qsTr("Kernel"); onClicked: monitor.page = monitor.kernelPage }
                            ActionButton { text: qsTr("Clear"); onClicked: monitor.clearKernelAlerts() }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.cardColumns
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12

                        Metric {
                            icon: "memory"
                            label: qsTr("Memory")
                            value: monitor.mem.MemTotal ? monitor.amount(monitor.memoryUsed) : "—"
                            valueLabel: monitor.mem.MemTotal ? qsTr("of %1").arg(monitor.amount(monitor.mem.MemTotal)) : ""
                            subtitle: monitor.mem.MemTotal ? qsTr("%1 used · %2 cache")
                                .arg(monitor.percent(monitor.memoryPercent)).arg(monitor.amount(monitor.memoryCache)) : ""
                            series: monitor.trends.memory || []
                            accent: monitor.blue
                            actionLabel: qsTr("Top processes")
                            secondaryActionLabel: qsTr("Details")
                            onClicked: monitor.openProcesses("rss", monitor.processView === "heatmap")
                            onSecondaryClicked: monitor.page = monitor.cpuPage
                        }
                        Repeater {
                            model: monitor.graphics
                            Metric {
                                id: gpuCard
                                required property var modelData
                                readonly property var gpu: modelData
                                readonly property var history: monitor.graphicsTrends[gpu.id] || {}
                                readonly property bool hasBusy: gpu.busy !== null
                                readonly property var activity: history.active || []
                                icon: "gpu"
                            format: hasBusy || activity.length ? monitor.percent : value => value.toFixed(0) + " MHz"
                            label: monitor.graphics.length > 1 ? qsTr("GPU · %1").arg(gpu.name) : qsTr("GPU")
                                value: hasBusy ? monitor.percent(gpu.busy)
                                    : activity.length ? monitor.percent(activity[activity.length - 1])
                                    : gpu.clock !== null ? gpu.clock.toFixed(0) + " MHz" : "—"
                                valueLabel: hasBusy ? qsTr("busy") : activity.length ? qsTr("above idle clock") : ""
                                subtitle: [monitor.graphics.length > 1 ? "" : gpu.name,
                                    gpu.clock === null ? "" : gpu.clock.toFixed(0) + " MHz",
                                    gpu.temp === null ? "" : monitor.temperature(gpu.temp)].filter(Boolean).join(" · ")
                                series: hasBusy ? history.busy || [] : activity.length ? activity : history.clock || []
                                maxValue: hasBusy || activity.length ? 100 : Math.max(1, gpu.maxClock || 0, ...series)
                                accent: monitor.violet
                                actionLabel: qsTr("GPU details")
                                onClicked: monitor.page = monitor.gpuPage
                            }
                        }
                        Repeater {
                            model: monitor.npus
                            Metric {
                                objectName: "npuCard"
                                required property var modelData
                                readonly property var npu: modelData
                                icon: "npu"
                                format: monitor.temperature
                                label: monitor.npus.length > 1 ? qsTr("NPU · %1").arg(npu.name) : qsTr("NPU")
                                value: monitor.npuStateText(npu.state)
                                valueLabel: npu.temp === null ? "" : monitor.temperature(npu.temp)
                                subtitle: [monitor.npus.length > 1 ? "" : npu.name,
                                    npu.access === "no access" ? qsTr("no access for apps") : ""].filter(Boolean).join(" · ")
                                series: (monitor.graphicsTrends[npu.id] || {}).temp || []
                                maxValue: Math.max(100, ...series)
                                accent: monitor.mint
                                actionLabel: qsTr("NPU details")
                                onClicked: monitor.page = monitor.gpuPage
                            }
                        }
                        Metric {
                            visible: monitor.hasBattery
                            readonly property var live: monitor.batteryLive
                            icon: "power"
                            format: value => value.toFixed(1) + " W"
                            label: qsTr("Battery")
                            value: monitor.percent(live.percentage)
                            valueLabel: monitor.batteryStateText(live)
                            subtitle: monitor.batteryProblem !== "" ? qsTr("Readings look frozen")
                                : [live.watts === undefined || live.watts === null ? ""
                                    : (live.onBattery ? qsTr("Drawing %1 W") : qsTr("%1 W")).arg(live.watts.toFixed(1)),
                                   live.temperature != null ? monitor.temperature(live.temperature) : "",
                                   monitor.batteryTimeText(live)].filter(Boolean).join(" · ")
                            fraction: live.percentage === undefined || live.percentage === null ? -1 : live.percentage / 100
                            series: monitor.trends.batteryWatts || []
                            maxValue: Math.max(10, ...series)
                            accent: monitor.amber
                            actionLabel: qsTr("Power")
                            onClicked: monitor.page = monitor.powerPage
                        }
                        Metric {
                            icon: "storage"
                            format: monitor.rate
                            label: qsTr("Disk activity")
                            value: monitor.rate(monitor.total(monitor.physicalDisks, "down"))
                            valueLabel: qsTr("read")
                            subtitle: [qsTr("%1 write").arg(monitor.rate(monitor.total(monitor.physicalDisks, "up"))), monitor.driveHealth]
                                .filter(Boolean).join(" · ")
                            series: monitor.trends.diskRead || []
                            secondarySeries: monitor.trends.diskWrite || []
                            maxValue: Math.max(1, ...series, ...secondarySeries)
                            accent: monitor.blue
                            actionLabel: qsTr("Storage")
                            secondaryActionLabel: qsTr("Disk map")
                            onClicked: monitor.page = monitor.storagePage
                            onSecondaryClicked: monitor.page = monitor.diskMapPage
                        }
                        Metric {
                            icon: "network"
                            format: monitor.rate
                            label: qsTr("Network")
                            value: monitor.rate(monitor.total(monitor.networkRows, "down"))
                            valueLabel: qsTr("receive")
                            subtitle: qsTr("%1 send").arg(monitor.rate(monitor.total(monitor.networkRows, "up")))
                            status: monitor.wifi ? qsTr("Wi-Fi %1, %2 dBm").arg(monitor.signalWord(monitor.wifi.signal).toLowerCase()).arg(monitor.wifi.signal) : ""
                            statusColor: monitor.wifi ? monitor.signalColor(monitor.wifi.signal) : monitor.muted
                            series: monitor.trends.receive || []
                            secondarySeries: monitor.trends.send || []
                            secondaryAccent: monitor.blue
                            maxValue: Math.max(1, ...series, ...secondarySeries)
                            actionLabel: qsTr("Interfaces")
                            onClicked: monitor.page = monitor.networkPage
                        }
                        Metric {
                            // The last card fills whatever is left of its row.
                            readonly property int before: 3 + monitor.graphics.length + monitor.npus.length + (monitor.hasBattery ? 1 : 0)
                            Layout.columnSpan: monitor.cardColumns - before % monitor.cardColumns
                            readonly property var sensor: monitor.temperatures[0]
                            icon: "sensors"
                            format: monitor.temperature
                            label: qsTr("Hottest sensor")
                            value: sensor ? monitor.temperature(sensor.value) : "—"
                            subtitle: !sensor ? qsTr("No sensors reported") : sensor.limit > 0
                                ? qsTr("%1 · limit %2").arg(sensor.name).arg(monitor.temperature(sensor.limit)) : sensor.name
                            valueLabel: monitor.aioEnabled && monitor.pumpSensor ? qsTr("Pump %1").arg(monitor.fanSpeed(monitor.pumpSensor)) : ""
                            series: monitor.trends.temperature || []
                            maxValue: Math.max(100, ...series)
                            accent: sensor && sensor.limit > 0 ? monitor.temperatureColor(sensor) : monitor.amber
                            actionLabel: qsTr("Sensors")
                            secondaryActionLabel: monitor.aioEnabled ? qsTr("AIO") : ""
                            onClicked: monitor.page = monitor.sensorsPage
                            onSecondaryClicked: monitor.page = monitor.aioPage
                        }
                    }

                    // Headings stay outside the grids: one spanning every column makes the tiles uneven.
                    Heading { visible: Boolean(monitor.wifi); text: qsTr("Wi-Fi"); Layout.topMargin: 6 }
                    GridLayout {
                        visible: Boolean(monitor.wifi)
                        Layout.fillWidth: true
                        columns: monitor.tileColumns === 3 ? 2 : monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12
                        readonly property var link: monitor.wifi || {}
                        id: wifiTiles
                        StatTile {
                            label: qsTr("Signal")
                            value: monitor.signalWord(wifiTiles.link.signal)
                            note: qsTr("%1 dBm").arg(wifiTiles.link.signal)
                            fraction: Math.max(0, Math.min(1, (wifiTiles.link.signal + 90) / 50))   // -90 unusable, -40 as good as it gets
                            meterColor: monitor.signalColor(wifiTiles.link.signal)
                            valueColor: meterColor
                            noteColor: meterColor
                        }
                        StatTile {
                            label: qsTr("Network")
                            value: wifiTiles.link.ssid || qsTr("Hidden")
                            note: wifiTiles.link.address || qsTr("No IPv4 address")
                        }
                        StatTile {
                            label: qsTr("Band")
                            value: wifiTiles.link.band ? qsTr("%1 GHz").arg(wifiTiles.link.band) : ""
                            note: monitor.wifiChannel(wifiTiles.link)
                        }
                        StatTile {
                            label: qsTr("Link speed")
                            value: monitor.linkSpeed(wifiTiles.link)
                            note: qsTr("Mbit/s at most")
                        }
                    }

                    Heading { visible: Boolean(monitor.history.today); text: qsTr("Today's records"); Layout.topMargin: 6 }
                    GridLayout {
                        visible: Boolean(monitor.history.today)
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12
                        Repeater {
                            model: monitor.records
                            StatTile {
                                required property var modelData
                                label: modelData.label
                                value: modelData.value
                                note: modelData.note
                            }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12
                        StatTile {
                            label: qsTr("Uptime")
                            value: monitor.snapshot.uptime ? monitor.elapsed(monitor.snapshot.uptime) : ""
                        }
                        StatTile {
                            label: qsTr("Load average")
                            value: (monitor.snapshot.load || []).join("  ")
                            note: qsTr("1, 5, 15 min · %1 CPUs").arg(monitor.coreNames.length)
                        }
                        StatTile {
                            label: qsTr("Processes")
                            value: monitor.snapshot.tasks ? String(monitor.snapshot.tasks[0]) : ""
                            note: monitor.snapshot.tasks ? qsTr("%1 threads").arg(monitor.snapshot.tasks[1]) : ""
                        }
                        StatTile {
                            label: qsTr("Swap")
                            value: monitor.mem.SwapTotal ? monitor.amount(monitor.swapUsed) : qsTr("None")
                            note: monitor.mem.SwapTotal ? qsTr("of %1").arg(monitor.amount(monitor.mem.SwapTotal)) : ""
                            fraction: monitor.mem.SwapTotal ? monitor.swapUsed / monitor.mem.SwapTotal : -1
                        }
                    }

                    Panel {
                        visible: monitor.overviewFacts.length > 0
                        implicitHeight: factsBody.implicitHeight + 24
                        ColumnLayout {
                            id: factsBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                Caption { text: qsTr("This computer"); color: monitor.ink; font.weight: Font.DemiBold; Layout.fillWidth: true }
                                ToolButton {
                                    implicitHeight: 28
                                    text: qsTr("System details") + " →"
                                    font.pixelSize: 12
                                    onClicked: monitor.page = monitor.systemPage
                                }
                            }
                            InfoGrid {
                                Layout.fillWidth: true
                                pairs: monitor.room >= 900 ? 2 : 1
                                labelWidth: 70
                                rows: monitor.overviewFacts
                            }
                        }
                    }

                    Caption {
                        text: qsTr("Last 60 samples · second lines show disk writes and network sends · hover a chart to read it, click a card for details · Ctrl+T changes theme")
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }
                }
            }
            }

            // ── Processes ────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.processesPage
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        Field {
                            id: search
                            Layout.fillWidth: true
                            hint: qsTr("Filter by process name, PID or user")
                            text: monitor.processQuery
                            onTextChanged: monitor.processQuery = text
                            Connections {
                                target: monitor
                                function onFocusSearch() { search.forceActiveFocus() }
                                function onProcessQueryChanged() { search.text = monitor.processQuery }
                            }
                        }
                        ViewSwitch {
                            options: [{key: "heatmap", title: qsTr("Heatmap")}, {key: "list", title: qsTr("List")}]
                            current: monitor.processHeatmap ? "heatmap" : "list"
                            onPicked: key => {
                                if (key === "list") {
                                    monitor.sortKey = monitor.heatmapMetric
                                    monitor.descending = true
                                } else {
                                    monitor.heatmapMetric = monitor.heatMetrics.some(metric => metric.key === monitor.sortKey) ? monitor.sortKey : "cpu"
                                }
                                monitor.processHeatmap = key === "heatmap"
                            }
                        }
                        ActionButton {
                            objectName: "favoriteView"
                            readonly property string shown: monitor.processHeatmap ? "heatmap" : "list"
                            selected: monitor.processView === shown
                            text: selected ? "★ " + qsTr("Favorite") : "☆ " + qsTr("Make favorite")
                            Accessible.checked: selected
                            ToolTip.visible: hovered
                            ToolTip.text: selected ? qsTr("Processes opens in this view") : qsTr("Always open Processes in this view")
                            onClicked: monitor.setOption("processView", shown)
                        }
                        Caption {
                            text: qsTr("%1 of %2 processes")
                                .arg(monitor.filteredProcesses.length).arg(monitor.processRows.length)
                        }
                    }

                    RowLayout {
                        visible: !monitor.processHeatmap
                        Layout.fillWidth: true
                        spacing: 0
                        Repeater {
                            model: monitor.processColumns
                            Button {
                                required property var modelData
                                Layout.fillWidth: modelData.size < 0
                                Layout.preferredWidth: Math.max(0, modelData.size)
                                Layout.minimumWidth: modelData.size < 0 ? 100 : modelData.size
                                text: modelData.title + (monitor.sortKey === modelData.key
                                    ? (monitor.descending ? " ↓" : " ↑") : "")
                                flat: true
                                contentItem: Label {
                                    text: parent.text
                                    color: monitor.muted
                                    verticalAlignment: Text.AlignVCenter
                                    horizontalAlignment: modelData.size < 0 ? Text.AlignLeft : Text.AlignHCenter
                                    font.pixelSize: 12
                                }
                                onClicked: monitor.orderBy(modelData.key)
                            }
                        }
                    }

                    Panel {
                        visible: !monitor.processHeatmap
                        Layout.fillHeight: true
                        ListView {
                            cacheBuffer: 0   // rows still being built when the page closes only cause warnings
                            id: table
                            anchors.fill: parent
                            anchors.margins: 1
                            clip: true
                            model: monitor.filteredProcesses
                            reuseItems: true
                            ScrollBar.vertical: ScrollBar {}
                            delegate: Rectangle {
                                id: process
                                required property var modelData
                                required property int index
                                width: table.width
                                height: 34
                                color: index % 2 ? monitor.alternateSurface : monitor.surface

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 0
                                    Repeater {
                                        model: monitor.processColumns.map(column => ({size: column.size, text: column.show(process.modelData[column.key])}))
                                        Label {
                                            required property var modelData
                                            Layout.fillWidth: modelData.size < 0
                                            Layout.preferredWidth: Math.max(0, modelData.size)
                                            Layout.minimumWidth: modelData.size < 0 ? 100 : modelData.size
                                            horizontalAlignment: modelData.size < 0 ? Text.AlignLeft : Text.AlignHCenter
                                            leftPadding: modelData.size < 0 ? 12 : 0
                                            text: modelData.text
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            color: modelData.size < 0 ? monitor.ink : monitor.muted
                                            font.pixelSize: 13
                                        }
                                    }
                                }
                            }
                        }

                        Caption {
                            anchors.centerIn: parent
                            visible: table.count === 0
                            text: monitor.snapshot.time ? qsTr("No matching processes") : qsTr("Reading processes…")
                        }
                    }

                    ColumnLayout {
                        visible: monitor.processHeatmap
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            Heading {
                                Layout.fillWidth: true
                                text: monitor.heatMetric.heading
                            }
                            Picker {
                                Layout.preferredWidth: 180
                                Accessible.name: qsTr("Heatmap metric")
                                model: monitor.heatMetrics.map(metric => metric.title)
                                currentIndex: monitor.heatMetrics.indexOf(monitor.heatMetric)
                                onActivated: index => monitor.heatmapMetric = monitor.heatMetrics[index].key
                            }
                        }

                        Panel {
                            id: heatmap
                            Layout.fillHeight: true
                            clip: true

                            readonly property var tiles: Treemap.layout(monitor.heatRows, width, height, row => row.weight)

                            Repeater {
                                model: heatmap.tiles
                                AbstractButton {
                                    id: heatTile
                                    required property var modelData
                                    readonly property var entry: modelData.row
                                    readonly property bool grouped: entry.pid === null
                                    // Percent of the whole computer, for both the text and the colour.
                                    // Disk and network have no natural ceiling, so 200 MiB/s and 100 Mbit/s count as full.
                                    readonly property real used: ({cpu: monitor.wholeCpu(entry.weight) || 0, gpu: entry.weight,
                                        rss: 100 * entry.weight / (monitor.mem.MemTotal || 1), disk: Math.min(100, entry.weight / 2097152),
                                        net: Math.min(100, entry.weight / 125000)})[monitor.heatmapMetric]
                                    readonly property string reading: monitor.heatmapMetric === "rss" ? monitor.amount(entry.weight) + "  ·  " + monitor.usageShare(used)
                                        : monitor.heatmapMetric === "disk" || monitor.heatmapMetric === "net" ? monitor.rate(entry.weight) : monitor.usageShare(used)
                                    x: modelData.x + 1
                                    y: modelData.y + 1
                                    width: Math.max(0, modelData.w - 2)
                                    height: Math.max(0, modelData.h - 2)
                                    padding: 8
                                    clip: true
                                    hoverEnabled: true
                                    activeFocusOnTab: !grouped && width > 0 && height > 0
                                    Accessible.name: entry.name + (grouped ? "" : " · PID " + entry.pid) + " · "
                                        + reading + (monitor.heatmapMetric === "rss" ? qsTr(" of memory") : monitor.heatmapMetric === "gpu" ? qsTr(" of the GPU")
                                            : monitor.heatmapMetric === "disk" || monitor.heatmapMetric === "net" ? ""
                                            : qsTr(" of total CPU · %1 of one core").arg(monitor.percent(entry.weight)))
                                    ToolTip.visible: hovered
                                    ToolTip.text: Accessible.name
                                    background: Rectangle {
                                        radius: 4
                                        color: heatTile.grouped ? monitor.alternateSurface : monitor.heatColors[
                                            Math.min(monitor.heatColors.length - 1, Math.floor(Math.sqrt(heatTile.used / 100) * monitor.heatColors.length))]
                                        border.width: heatTile.hovered || heatTile.visualFocus ? 1 : 0
                                        border.color: monitor.ink
                                    }
                                    contentItem: Column {
                                        visible: heatTile.width >= 48 && heatTile.height >= 27
                                        spacing: 3
                                        Heading {
                                            width: parent.width
                                            literal: true
                                            text: heatTile.entry.name
                                            elide: Text.ElideRight
                                            size: 14
                                        }
                                        Caption {
                                            width: parent.width
                                            visible: heatTile.height >= 52
                                            color: monitor.ink
                                            opacity: 0.9
                                            elide: Text.ElideRight
                                            text: heatTile.reading
                                        }
                                    }
                                    onClicked: {
                                        if (!grouped) {
                                            monitor.sortKey = monitor.heatmapMetric
                                            monitor.descending = true
                                            monitor.processHeatmap = false
                                            monitor.processQuery = String(entry.pid)
                                        }
                                    }
                                }
                            }

                            Caption {
                                anchors.centerIn: parent
                                visible: !heatmap.tiles.length
                                text: monitor.snapshot.time ? qsTr("No matching processes with measurable usage")
                                    : qsTr("Waiting for process samples…")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Caption {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: qsTr("Numbers and color show actual use. Tile size compares processes with each other. Click one to see its row.")
                            }
                            Caption { text: qsTr("Lower") }
                            Row {
                                spacing: 2
                                Repeater {
                                    model: monitor.heatColors
                                    Rectangle {
                                        required property color modelData
                                        width: 12
                                        height: 12
                                        radius: 2
                                        color: modelData
                                    }
                                }
                            }
                            Caption { text: qsTr("Higher") }
                        }
                    }

                    Caption {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: qsTr("CPU is the share of the whole computer. One fully busy core here is %1. Memory includes shared pages. Disk, network and GPU use are visible for your own processes. Network counts TCP only, so some video and game traffic is missing.")
                            .arg(monitor.percent(monitor.wholeCpu(100)))
                    }
                }
            }
            }

            // ── CPU & Memory ─────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.cpuPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        Heading { Layout.fillWidth: true; text: qsTr("CPU") }
                        ViewSwitch {
                            options: [{key: "bars", title: qsTr("Bars")}, {key: "graphs", title: qsTr("Graphs")}]
                            current: monitor.coreView
                            onPicked: key => monitor.setOption("coreView", key)
                        }
                        ActionButton { text: qsTr("Top CPU processes"); onClicked: monitor.openProcesses("cpu", monitor.processView === "heatmap") }
                    }

                    ChartBox {
                        label: qsTr("All cores")
                        value: monitor.percent(monitor.cpuLoads.cpu)
                        note: monitor.busiestCore === null ? "" : qsTr("Busiest core %1 · load average %2")
                            .arg(monitor.percent(monitor.busiestCore)).arg((monitor.snapshot.load || []).join(" / "))
                        series: monitor.trends.cpu || []
                        accent: monitor.accent
                        chartHeight: 120
                    }

                    TemperatureCard {
                        visible: monitor.cpuTemperature !== null
                        label: qsTr("CPU temperature")
                        reading: monitor.cpuTemperature?.value
                        limit: monitor.cpuTemperature?.limit
                    }

                    // Performance and efficiency cores, where the CPU has both: a legend, then the
                    // cores grouped (graphs) or colour-coded (bars).
                    Flow {
                        visible: monitor.hybridCpu
                        Layout.fillWidth: true
                        spacing: 18
                        Repeater {
                            model: monitor.coreGroups
                            Row {
                                required property var modelData
                                spacing: 6
                                Rectangle { width: 12; height: 12; radius: 3; color: parent.modelData.color; anchors.verticalCenter: parent.verticalCenter }
                                Caption {
                                    text: parent.modelData.title + qsTr(" · %1 cores, up to %2").arg(parent.modelData.names.length)
                                        .arg(monitor.gigahertz(parent.modelData.maxMHz) || "—")
                                    color: monitor.ink
                                }
                            }
                        }
                    }

                    Repeater {
                        model: monitor.coreView === "graphs" ? monitor.coreGroups : []
                        ColumnLayout {
                            id: coreGroup
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 6
                            Caption {
                                visible: monitor.hybridCpu
                                text: coreGroup.modelData.title
                                color: coreGroup.modelData.color
                                font.weight: Font.DemiBold
                            }
                            GridLayout {
                                Layout.fillWidth: true
                                columns: monitor.room >= 900 ? 6 : monitor.room >= 720 ? 4 : 3
                                uniformCellWidths: true
                                columnSpacing: 8
                                rowSpacing: 8
                                Repeater {
                                    model: coreGroup.modelData.names
                                    ChartBox {
                                        required property string modelData
                                        readonly property var clock: monitor.snapshot.cores[modelData]
                                        label: qsTr("CPU %1").arg(modelData.slice(3)) + (monitor.hybridCpu ? " · " + coreGroup.modelData.short : "")
                                        value: monitor.percent(monitor.cpuLoads[modelData])
                                        note: clock === null ? "" : clock.toFixed(0) + " MHz"
                                        series: monitor.coreTrends[modelData] || []
                                        accent: coreGroup.modelData.color
                                        chartHeight: 46
                                    }
                                }
                            }
                        }
                    }

                    Panel {
                        visible: monitor.coreView === "bars"
                        implicitHeight: coreBars.implicitHeight + 24
                        ColumnBars {
                            id: coreBars
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            ink: monitor.ink
                            muted: monitor.muted
                            track: monitor.borderColor
                            columns: monitor.coreNames.map(name => {
                                const load = monitor.cpuLoads[name]
                                const clock = monitor.snapshot.cores[name]
                                const kind = monitor.coreType(name)
                                return {label: (kind ? (kind === "performance" ? "P" : "E") + " " : "") + name.slice(3),
                                    text: load === null || load === undefined ? "—" : load.toFixed(0) + "%",
                                    fraction: (load || 0) / 100,
                                    color: kind ? monitor.coreColor(kind) : monitor.loadColor((load || 0) / 100),
                                    note: clock === null ? "" : (clock / 1000).toFixed(1) + "G"}
                            })
                        }
                    }

                    SectionTitle { text: qsTr("Memory") }
                    TemperatureGrid { readings: monitor.memoryTemperatures }

                    Panel {
                        implicitHeight: memoryBody.implicitHeight + 24
                        ColumnLayout {
                            id: memoryBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8
                            readonly property real totalBytes: monitor.mem.MemTotal || 1
                            readonly property var parts: [
                                {label: qsTr("Used by programs"), bytes: Math.max(0, monitor.memoryUsed - 0), color: monitor.blue},
                                {label: qsTr("Cache"), bytes: monitor.memoryCache, color: monitor.violet},
                                {label: qsTr("Free"), bytes: Math.max(0, (monitor.mem.MemTotal || 0) - monitor.memoryUsed - monitor.memoryCache), color: monitor.borderColor}
                            ]
                            RowLayout {
                                Layout.fillWidth: true
                                Caption { text: qsTr("Memory use"); color: monitor.blue; font.weight: Font.DemiBold; Layout.fillWidth: true }
                                Label {
                                    text: monitor.mem.MemTotal ? qsTr("%1 of %2").arg(monitor.amount(monitor.memoryUsed)).arg(monitor.amount(monitor.mem.MemTotal)) : "—"
                                    color: monitor.ink; font.pixelSize: 15; font.weight: Font.DemiBold
                                }
                            }
                            // Stacked bar: programs, cache, free.
                            Row {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 16
                                spacing: 0
                                Repeater {
                                    model: memoryBody.parts
                                    Rectangle {
                                        required property var modelData
                                        required property int index
                                        width: (memoryBody.width) * modelData.bytes / memoryBody.totalBytes
                                        height: 16
                                        color: modelData.color
                                        radius: 3
                                    }
                                }
                            }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 18
                                Repeater {
                                    model: memoryBody.parts
                                    Row {
                                        required property var modelData
                                        spacing: 6
                                        Rectangle { width: 10; height: 10; radius: 2; color: parent.modelData.color; anchors.verticalCenter: parent.verticalCenter }
                                        Caption { text: parent.modelData.label + "  " + monitor.amount(parent.modelData.bytes) }
                                    }
                                }
                            }
                            Trend {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 90
                                samples: monitor.trends.memory || []
                                ink: monitor.blue
                                gridColor: monitor.borderColor
                                ceiling: 100
                            }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12
                        StatTile {
                            label: qsTr("Swap")
                            value: monitor.mem.SwapTotal ? monitor.amount(monitor.swapUsed) : qsTr("None")
                            note: monitor.mem.SwapTotal ? qsTr("of %1").arg(monitor.amount(monitor.mem.SwapTotal)) : ""
                            fraction: monitor.mem.SwapTotal ? monitor.swapUsed / monitor.mem.SwapTotal : -1
                        }
                        StatTile {
                            label: qsTr("Available")
                            value: monitor.amount(monitor.mem.MemAvailable)
                            note: qsTr("for new programs")
                        }
                        StatTile {
                            label: qsTr("Shared")
                            value: monitor.amount(monitor.mem.Shmem)
                            note: qsTr("tmpfs and shared memory")
                        }
                        StatTile {
                            label: qsTr("Load average")
                            value: (monitor.snapshot.load || []).join("  ")
                            note: qsTr("1, 5 and 15 minutes")
                        }
                        StatTile {
                            readonly property var state: monitor.snapshot.slowdown || {}
                            label: qsTr("Slowed by heat")
                            value: monitor.slowed.length ? monitor.slowed.join(", ") : state.available ? qsTr("No") : qsTr("Not reported")
                            valueColor: monitor.slowed.length ? monitor.heatRed : monitor.ink
                            note: monitor.slowed.length ? qsTr("running slower to cool down") : state.available ? qsTr("CPU and GPU running freely") : ""
                        }
                    }

                    Panel {
                        implicitHeight: pressureBody.implicitHeight + 24
                        ColumnLayout {
                            id: pressureBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8
                            readonly property var pressure: monitor.snapshot.pressure || {}
                            Caption { text: qsTr("Time spent waiting (pressure stalls, last 10 s)"); font.weight: Font.DemiBold }
                            Bars {
                                Layout.fillWidth: true
                                ink: monitor.ink
                                muted: monitor.muted
                                track: monitor.borderColor
                                rows: [["CPU", pressureBody.pressure.cpu], [qsTr("Memory"), pressureBody.pressure.memory],
                                       [qsTr("Disk I/O"), pressureBody.pressure.io]].map(([label, value]) => ({
                                    label: label, fraction: (value || 0) / 100, text: monitor.percent(value),
                                    color: monitor.loadColor((value || 0) / 25)}))
                            }
                        }
                    }
                }
            }
            }

            // ── GPU ──────────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.gpuPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 14

                    Heading { text: monitor.graphics.length > 1 ? qsTr("%1 GPUs").arg(monitor.graphics.length) : qsTr("GPU") }
                    Caption {
                        visible: !monitor.graphics.length
                        text: qsTr("No GPUs reported")
                    }
                    Repeater {
                        model: monitor.graphics
                        Panel {
                            id: adapter
                            required property var modelData
                            readonly property var gpu: modelData
                            readonly property var history: monitor.graphicsTrends[gpu.id] || {}
                            readonly property var activity: history.active || []
                            readonly property var readings: [
                                {name: qsTr("Utilization"), value: monitor.percent(gpu.busy), show: gpu.busy !== null},
                                {name: qsTr("Above idle clock"), value: activity.length ? monitor.percent(activity[activity.length - 1]) : "",
                                    note: qsTr("estimate from clock time"), show: gpu.busy === null && activity.length > 0},
                                {name: qsTr("Memory interface"), value: monitor.percent(gpu.memoryBusy), show: gpu.memoryBusy !== null},
                                {name: qsTr("VRAM"), value: gpu.memory === null ? monitor.amount(gpu.total)
                                    : qsTr("%1 of %2").arg(monitor.amount(gpu.memory)).arg(monitor.amount(gpu.total)),
                                    fraction: gpu.memory !== null && gpu.total > 0 ? gpu.memory / gpu.total : -1,
                                    show: gpu.total > 0 || gpu.memory !== null},
                                {name: qsTr("Clock"), value: gpu.clock === null ? "" : gpu.clock.toFixed(0) + " MHz",
                                    note: gpu.maxClock > 0 ? qsTr("max %1 MHz").arg(gpu.maxClock.toFixed(0)) : "",
                                    fraction: gpu.clock !== null && gpu.maxClock > 0 ? gpu.clock / gpu.maxClock : -1, show: gpu.clock !== null},
                                {name: qsTr("Clock steps"), value: gpu.clockSteps ? String(gpu.clockSteps) : "",
                                    note: (gpu.residency || []).length ? qsTr("%1 – %2 MHz").arg(gpu.residency[0][0].toFixed(0))
                                        .arg(gpu.residency[gpu.residency.length - 1][0].toFixed(0)) : "", show: Boolean(gpu.clockSteps)},
                                {name: qsTr("Memory clock"), value: monitor.frequency(gpu.memoryClock), show: gpu.memoryClock !== null},
                                {name: qsTr("Temperature"), value: monitor.temperature(gpu.temp), show: gpu.temp !== null},
                                {name: qsTr("Hotspot"), value: monitor.temperature(gpu.hotspot), show: gpu.hotspot !== null},
                                {name: qsTr("Memory temperature"), value: monitor.temperature(gpu.memoryTemp), show: gpu.memoryTemp !== null},
                                {name: qsTr("Board power"), value: gpu.watts === null ? qsTr("%1 W limit").arg(gpu.powerLimit)
                                    : gpu.watts.toFixed(1) + " W", note: gpu.watts !== null && gpu.powerLimit > 0
                                    ? qsTr("limit %1 W").arg(gpu.powerLimit.toFixed(0)) : "",
                                    show: gpu.watts !== null || gpu.powerLimit > 0},
                                {name: qsTr("Fan"), value: gpu.fanRpm === null ? monitor.percent(gpu.fanPercent) : gpu.fanRpm.toFixed(0) + " RPM",
                                    show: gpu.fanRpm !== null || gpu.fanPercent !== null},
                                {name: qsTr("PCIe link"), value: [gpu.linkSpeed ||
                                    (gpu.linkGeneration > 0 ? qsTr("Gen %1").arg(gpu.linkGeneration) : ""),
                                    gpu.linkWidth > 0 ? "×" + gpu.linkWidth : ""].filter(Boolean).join(" "),
                                    show: Boolean(gpu.linkSpeed) || gpu.linkGeneration > 0 || gpu.linkWidth > 0},
                                {name: qsTr("Performance state"), value: gpu.performance || "", show: Boolean(gpu.performance)},
                                {name: qsTr("Clock governor"), value: gpu.governor || "", show: Boolean(gpu.governor)},
                                {name: qsTr("Driver"), value: [gpu.driver, gpu.driverVersion].filter(Boolean).join(" "), show: Boolean(gpu.driver)},
                                {name: qsTr("Device"), value: gpu.pciId || gpu.address || gpu.id, note: gpu.pciId ? gpu.address : "",
                                    show: Boolean(gpu.pciId || gpu.address || gpu.id)}
                            ].filter(reading => reading.show)
                            implicitHeight: adapterBody.implicitHeight + 28

                            ColumnLayout {
                                id: adapterBody
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: 14
                                spacing: 12
                                Heading { literal: true; text: adapter.gpu.name; Layout.fillWidth: true; elide: Text.ElideRight }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: monitor.room >= 700 ? 3 : 2
                                    uniformCellWidths: true
                                    columnSpacing: 10
                                    rowSpacing: 10
                                    ChartBox {
                                        readonly property bool hasBusy: adapter.gpu.busy !== null
                                        visible: hasBusy || adapter.activity.length > 0
                                        label: hasBusy ? qsTr("Utilization") : qsTr("Time above idle clock")
                                        value: hasBusy ? monitor.percent(adapter.gpu.busy)
                                            : adapter.activity.length ? monitor.percent(adapter.activity[adapter.activity.length - 1]) : "—"
                                        series: hasBusy ? adapter.history.busy || [] : adapter.activity
                                        accent: monitor.violet
                                        note: hasBusy ? "" : qsTr("This driver doesn't report utilization")
                                    }
                                    ChartBox {
                                        visible: adapter.gpu.clock !== null
                                        label: qsTr("Clock")
                                        value: adapter.gpu.clock === null ? "—" : adapter.gpu.clock.toFixed(0) + " MHz"
                                        series: adapter.history.clock || []
                                        format: value => value.toFixed(0) + " MHz"
                                maxValue: Math.max(1, adapter.gpu.maxClock || 0, ...series)
                                        accent: monitor.blue
                                        note: adapter.gpu.maxClock > 0 ? qsTr("Scale to %1 MHz").arg(adapter.gpu.maxClock.toFixed(0)) : ""
                                    }
                                    ChartBox {
                                        visible: adapter.gpu.temp !== null
                                        label: qsTr("Temperature")
                                        value: monitor.temperature(adapter.gpu.temp)
                                        format: monitor.temperature
                                series: adapter.history.temp || []
                                        maxValue: Math.max(100, ...series)
                                        accent: monitor.amber
                                        note: adapter.gpu.hotspot !== null ? qsTr("Hotspot %1").arg(monitor.temperature(adapter.gpu.hotspot)) : ""
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: adapter.gpu.hotspot !== null || adapter.gpu.memoryTemp !== null
                                    TemperatureCard {
                                        visible: adapter.gpu.hotspot !== null
                                        label: qsTr("GPU hotspot")
                                        reading: adapter.gpu.hotspot
                                    }
                                    TemperatureCard {
                                        visible: adapter.gpu.memoryTemp !== null
                                        label: qsTr("Graphics memory temperature")
                                        reading: adapter.gpu.memoryTemp
                                    }
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: monitor.tileColumns
                                    uniformCellWidths: true
                                    columnSpacing: 10
                                    rowSpacing: 10
                                    Repeater {
                                        model: adapter.readings
                                        StatTile {
                                            required property var modelData
                                            color: monitor.alternateSurface
                                            label: modelData.name
                                            value: modelData.value || ""
                                            note: modelData.note || ""
                                            fraction: modelData.fraction === undefined ? -1 : modelData.fraction
                                        }
                                    }
                                }
                                Caption {
                                    visible: !adapter.readings.length
                                    text: qsTr("This driver exposes the adapter's identity only")
                                }
                            }
                        }
                    }

                    // ── NPUs (collectors/src/npu.rs) ──
                    Heading {
                        visible: monitor.npus.length > 0
                        Layout.topMargin: 6
                        text: monitor.npus.length > 1 ? qsTr("%1 NPUs").arg(monitor.npus.length) : qsTr("NPU")
                    }
                    Repeater {
                        model: monitor.npus
                        Panel {
                            id: npuPanel
                            objectName: "npuPanel"
                            required property var modelData
                            readonly property var npu: modelData
                            readonly property var history: monitor.graphicsTrends[npu.id] || {}
                            readonly property bool listed: npu.apps !== null && npu.apps !== undefined
                            readonly property var apps: (npu.apps || []).filter(app => !app.service)
                            readonly property var services: (npu.apps || []).filter(app => app.service)
                            readonly property var readings: [
                                {name: qsTr("State"), value: monitor.npuStateText(npu.state), color: monitor.npuStateColor(npu.state), show: true},
                                {name: qsTr("Vector units"), value: monitor.temperature(npu.vectorTemp), note: "HVX", show: npu.vectorTemp !== null},
                                {name: qsTr("Matrix units"), value: monitor.temperature(npu.matrixTemp), note: "HMX", show: npu.matrixTemp !== null},
                                {name: qsTr("Access for apps"),
                                    value: npu.access === "ready" ? qsTr("Yes") : npu.access === "no access" ? qsTr("No") : qsTr("No device"),
                                    color: npu.access === "ready" ? monitor.heatGreen : monitor.amber,
                                    note: npu.access === "ready" ? npu.device
                                        : npu.access === "no access" ? qsTr("%1 isn't open to your account").arg(npu.device)
                                        : qsTr("The FastRPC driver isn't loaded"), show: true},
                                {name: qsTr("FastRPC library"), value: npu.runtime ? qsTr("Installed") : qsTr("Not found"),
                                    note: npu.runtime ? "libcdsprpc" : qsTr("Apps may bring their own"),
                                    show: true},
                                {name: qsTr("Firmware"), value: npu.firmware || "", show: Boolean(npu.firmware)},
                                {name: qsTr("Chip"), value: npu.soc || "", note: npu.vendor || "", show: Boolean(npu.soc)}
                            ].filter(reading => reading.show)
                            implicitHeight: npuBody.implicitHeight + 28

                            ColumnLayout {
                                id: npuBody
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: 14
                                spacing: 12
                                Heading { literal: true; text: npuPanel.npu.name; Layout.fillWidth: true; elide: Text.ElideRight }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: monitor.room >= 700 ? 3 : 2
                                    uniformCellWidths: true
                                    columnSpacing: 10
                                    rowSpacing: 10
                                    ChartBox {
                                        visible: npuPanel.npu.temp !== null
                                        Layout.columnSpan: 2
                                        label: qsTr("Temperature")
                                        value: monitor.temperature(npuPanel.npu.temp)
                                        format: monitor.temperature
                                        series: npuPanel.history.temp || []
                                        maxValue: Math.max(100, ...series)
                                        accent: monitor.amber
                                        note: qsTr("Hottest of its vector and matrix units")
                                    }
                                    StatTile {
                                        Layout.fillHeight: true
                                        color: monitor.alternateSurface
                                        label: qsTr("Apps using it")
                                        value: npuPanel.listed ? String(npuPanel.apps.length) : "—"
                                        note: !npuPanel.listed ? ""
                                            : npuPanel.apps.length ? npuPanel.apps.map(app => app.name).join(", ")
                                            : qsTr("None right now")
                                    }
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: monitor.tileColumns
                                    uniformCellWidths: true
                                    columnSpacing: 10
                                    rowSpacing: 10
                                    Repeater {
                                        model: npuPanel.readings
                                        StatTile {
                                            required property var modelData
                                            color: monitor.alternateSurface
                                            label: modelData.name
                                            value: modelData.value || ""
                                            valueColor: modelData.color || monitor.ink
                                            note: modelData.note || ""
                                        }
                                    }
                                }
                                Caption {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: qsTr("Linux doesn't report how busy the NPU is, so Shrew shows its state, its heat and the apps that have it open. "
                                        + "Only your own apps are visible.")
                                        + (npuPanel.services.length ? " " + qsTr("Also open by FastRPC's own service: %1.")
                                            .arg(npuPanel.services.map(app => app.name).join(", ")) : "")
                                }
                            }
                        }
                    }

                    // ── Time at each clock, per GPU: closed until asked for ──
                    Panel {
                        id: clockTimes
                        objectName: "clockTimes"
                        readonly property var adapters: monitor.graphics.map(gpu => {
                            const history = monitor.graphicsTrends[gpu.id] || {}
                            const rows = history.recent || gpu.residency || []
                            return {name: gpu.name, recent: Boolean(history.recent), rows: rows,
                                    total: rows.reduce((sum, row) => sum + row[1], 0)}
                        }).filter(adapter => adapter.total > 0)
                        visible: adapters.length > 0
                        Layout.topMargin: 6
                        implicitHeight: clockTimesBody.implicitHeight + 8

                        ColumnLayout {
                            id: clockTimesBody
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 12
                            anchors.topMargin: 4
                            anchors.bottomMargin: 4
                            spacing: 2

                            ToolButton {
                                objectName: "clockTimesToggle"
                                checkable: true
                                checked: monitor.clockTimesOpen
                                onToggled: monitor.clockTimesOpen = checked
                                implicitHeight: 30
                                text: (checked ? "▾  " : "▸  ") + qsTr("Time at each clock")
                                Accessible.name: qsTr("Time the GPU spent at each clock")
                            }
                            Repeater {
                                // Built only when open.
                                model: monitor.clockTimesOpen ? clockTimes.adapters : []
                                ColumnLayout {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 8
                                    Layout.bottomMargin: 8
                                    spacing: 8
                                    Caption {
                                        text: (clockTimes.adapters.length > 1 ? modelData.name + " · " : "")
                                            + (modelData.recent ? qsTr("since the last sample") : qsTr("since boot"))
                                        font.weight: Font.DemiBold
                                    }
                                    Bars {
                                        Layout.fillWidth: true
                                        ink: monitor.ink
                                        muted: monitor.muted
                                        track: monitor.borderColor
                                        barColor: monitor.violet
                                        labelWidth: 90
                                        valueWidth: 60
                                        barHeight: 8
                                        rows: modelData.rows.slice().reverse().map(row => ({
                                            label: row[0].toFixed(0) + " MHz",
                                            fraction: row[1] / modelData.total,
                                            text: monitor.percent(100 * row[1] / modelData.total)}))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            }

            // ── Power ────────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.powerPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        Heading { Layout.fillWidth: true; text: qsTr("Battery and power") }
                        Picker {
                            Accessible.name: qsTr("Battery history window")
                            model: [qsTr("Last hour"), qsTr("Last 4 hours"), qsTr("Last 24 hours")]
                            currentIndex: Math.max(0, [1, 4, 24].indexOf(monitor.batteryHours))
                            onActivated: index => monitor.batteryHours = [1, 4, 24][index]
                        }
                    }

                    Caption {
                        visible: monitor.batteryLive.percentage === undefined
                        text: qsTr("Waiting for battery readings…")
                    }

                    TemperatureCard {
                        visible: monitor.batteryLive.temperature != null
                        label: qsTr("Battery temperature")
                        reading: monitor.batteryLive.temperature
                    }

                    Panel {
                        visible: monitor.batteryLive.percentage !== undefined
                        implicitHeight: gaugeBody.implicitHeight + 28
                        ColumnLayout {
                            id: gaugeBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8
                            readonly property var live: monitor.batteryLive
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 14
                                Heading { text: monitor.percent(gaugeBody.live.percentage); size: 30 }
                                ColumnLayout {
                                    spacing: 0
                                    Layout.fillWidth: true
                                    Label {
                                        text: [monitor.batteryStateText(gaugeBody.live), monitor.batteryTimeText(gaugeBody.live)]
                                            .filter(Boolean).join(" · ")
                                        color: monitor.ink; font.pixelSize: 15; textFormat: Text.PlainText
                                    }
                                    Caption { text: monitor.batteryStats.profile ? qsTr("Power profile: %1").arg(monitor.batteryStats.profile) : "" }
                                }
                                ColumnLayout {
                                    spacing: 0
                                    Label {
                                        Layout.alignment: Qt.AlignRight
                                        text: gaugeBody.live.watts === undefined || gaugeBody.live.watts === null ? "—" : gaugeBody.live.watts.toFixed(1) + " W"
                                        color: monitor.amber; font.pixelSize: 24; font.weight: Font.DemiBold; textFormat: Text.PlainText
                                    }
                                    Caption {
                                        Layout.alignment: Qt.AlignRight
                                        text: gaugeBody.live.onBattery ? qsTr("power draw") : qsTr("charging rate")
                                    }
                                    Caption {
                                        Layout.alignment: Qt.AlignRight
                                        visible: monitor.energyAverage !== null
                                        text: monitor.energyAverage ? qsTr("%1 W over the last %2 s, from the charge used")
                                            .arg(monitor.energyAverage.watts.toFixed(1)).arg(Math.round(monitor.energyAverage.seconds)) : ""
                                    }
                                }
                            }
                            Meter {
                                Layout.fillWidth: true
                                implicitHeight: 12
                                radius: 6
                                fraction: (gaugeBody.live.percentage || 0) / 100
                                fillColor: (gaugeBody.live.percentage || 0) < 15 ? monitor.heatRed : (gaugeBody.live.percentage || 0) < 30 ? monitor.heatYellow : monitor.mint
                            }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.room >= 900 ? 3 : 2
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        ChartBox {
                            format: value => value.toFixed(1) + " W"
                                label: qsTr("Power draw · live")
                            value: monitor.batteryLive.watts === undefined || monitor.batteryLive.watts === null ? "—"
                                : monitor.batteryLive.watts.toFixed(1) + " W"
                            series: monitor.trends.batteryWatts || []
                            maxValue: Math.max(10, ...series)
                            accent: monitor.amber
                            note: qsTr("Last 60 samples")
                        }
                        Repeater {
                            model: [
                                {label: qsTr("Charge history"), readings: monitor.batteryStats.charge || [], peak: 100,
                                    color: monitor.mint, unit: "%"},
                                {label: qsTr("Power history"), readings: monitor.batteryStats.rate || [], peak: 10,
                                    color: monitor.blue, unit: " W"}
                            ]
                            ChartBox {
                                required property var modelData
                                readonly property var points: modelData.readings
                                format: value => value.toFixed(1) + modelData.unit
                                label: modelData.label
                                value: points.length ? points[points.length - 1][1].toFixed(modelData.unit === "%" ? 0 : 1) + modelData.unit : "—"
                                series: points.map(row => row[1])
                                positions: points.map(row => 1 + (row[0] - Math.floor(Date.now() / 1000)) / (monitor.batteryHours * 3600))
                                maxValue: Math.max(modelData.peak, ...series)
                                accent: modelData.color
                                note: points.length ? qsTr("From UPower · %1").arg([qsTr("last hour"), qsTr("last 4 hours"), qsTr("last 24 hours")][
                                    Math.max(0, [1, 4, 24].indexOf(monitor.batteryHours))]) : qsTr("No history yet")
                            }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.batteryDetails
                            StatTile {
                                required property var modelData
                                label: modelData.label
                                value: modelData.value
                                note: modelData.note || ""
                            }
                        }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 8
                        columns: monitor.room >= 900 ? 2 : 1
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: [
                                {title: qsTr("What's keeping it busy"), apps: false,
                                    info: qsTr("How hard each part worked since the last sample: CPU clusters by average clock and time asleep, graphics by time above its lowest clock, memory and cache by average clock. Faster clocks and less sleep cost more power. Nothing here measures each part's watts; only the battery's total is measured.")},
                                {title: qsTr("Busiest apps"), apps: true,
                                    info: qsTr("Apps keeping the processor or graphics awake since the last sample, with all of an app's processes together. CPU is a share of the whole processor, all its cores, as on Processes. GPU time shows for your own apps only.")}
                            ]
                            Panel {
                                id: powerList
                                required property var modelData
                                readonly property var rows: modelData.apps ? monitor.powerApps : monitor.powerParts
                                implicitHeight: powerListBody.implicitHeight + 24
                                ColumnLayout {
                                    id: powerListBody
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 12
                                    spacing: 7
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Heading { text: powerList.modelData.title; size: 15; Layout.fillWidth: true; elide: Text.ElideRight }
                                        InfoDot { text: powerList.modelData.info }
                                    }
                                    Repeater {
                                        // A fixed number of rows, kept between samples: only their text changes.
                                        model: monitor.powerRows
                                        RowLayout {
                                            required property int index
                                            readonly property var row: powerList.rows[index] || null
                                            Layout.fillWidth: true
                                            spacing: 10
                                            Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                                color: parent.row || parent.index ? monitor.ink : monitor.muted
                                                text: parent.row ? (parent.row.label || parent.row.name) : parent.index ? "" : qsTr("Measuring…")
                                            }
                                            Label {
                                                Layout.preferredWidth: powerList.modelData.apps ? 76 : 120
                                                horizontalAlignment: Text.AlignRight
                                                textFormat: Text.PlainText
                                                color: monitor.ink
                                                text: !parent.row ? "" : powerList.modelData.apps ? qsTr("CPU %1").arg(monitor.usageShare(monitor.wholeCpu(parent.row.cpu))) : parent.row.value
                                            }
                                            Caption {
                                                Layout.preferredWidth: 90
                                                horizontalAlignment: Text.AlignRight
                                                text: !parent.row ? "" : powerList.modelData.apps ? qsTr("GPU %1").arg(monitor.usageShare(parent.row.gpu)) : parent.row.note
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            }

            // ── Storage ──────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.storagePage
            PageScroll {
                id: storageScroll
                ColumnLayout {
                    width: parent.width
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Heading { Layout.fillWidth: true; text: qsTr("Filesystems") }
                        ActionButton { text: qsTr("Disk map"); onClicked: monitor.page = monitor.diskMapPage }
                    }
                    Caption { visible: !(monitor.snapshot.mounts || []).length; text: qsTr("Reading filesystems…") }
                    Panel {
                        visible: (monitor.snapshot.mounts || []).length > 0
                        implicitHeight: mountBars.implicitHeight + 24
                        Bars {
                            id: mountBars
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            ink: monitor.ink
                            muted: monitor.muted
                            track: monitor.borderColor
                            labelWidth: 170
                            valueWidth: 200
                            barHeight: 12
                            rows: (monitor.snapshot.mounts || []).map(mount => ({
                                label: mount.name, fraction: mount.used / mount.total,
                                color: monitor.loadColor(mount.used / mount.total),
                                text: qsTr("%1 free of %2").arg(monitor.amount(mount.available)).arg(monitor.amount(mount.total))}))
                        }
                    }

                    SectionTitle { text: qsTr("Disks") }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.room >= 820 ? 2 : 1
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.physicalDisks
                            ChartBox {
                                required property var modelData
                                readonly property var info: (monitor.snapshot.diskInfo || {})[modelData.name] || {}
                                readonly property var history: monitor.diskTrends[modelData.name] || {}
                                label: [modelData.name, info.model || "", info.capacity > 0 ? monitor.amount(info.capacity) : ""].filter(Boolean).join(" · ")
                                value: qsTr("R %1  W %2").arg(monitor.rate(modelData.down)).arg(monitor.rate(modelData.up))
                                format: monitor.rate
                                series: history.down || []
                                secondarySeries: history.up || []
                                secondaryAccent: monitor.violet
                                maxValue: Math.max(1, ...series, ...secondarySeries)
                                accent: monitor.blue
                                note: [modelData.busy === null ? "" : qsTr("%1 busy").arg(monitor.percent(modelData.busy)),
                                    qsTr("since boot: %1 read, %2 written").arg(monitor.amount(modelData.received)).arg(monitor.amount(modelData.sent))
                                ].filter(Boolean).join(" · ")
                            }
                        }
                    }

                    SectionTitle { text: qsTr("Response time") }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.room >= 820 ? 2 : 1
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.physicalDisks
                            ChartBox {
                                required property var modelData
                                label: modelData.name
                                value: monitor.waitText(modelData.wait)
                                series: (monitor.diskTrends[modelData.name] || {}).wait || []
                                format: monitor.waitText
                                maxValue: Math.max(10, ...series)
                                accent: monitor.amber
                                chartHeight: 70
                                note: qsTr("Average wait per request. SSDs usually stay under a few ms.")
                            }
                        }
                    }

                    SectionTitle { text: qsTr("Freeze log") }
                    Panel {
                        implicitHeight: freezeBody.implicitHeight + 24
                        ColumnLayout {
                            id: freezeBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8
                            Caption {
                                visible: !monitor.driveEvents.length
                                text: monitor.driveLog.events ? qsTr("No stalls, drive errors or sudden stops found.") : qsTr("Reading the system log…")
                            }
                            Repeater {
                                model: monitor.driveEvents
                                RowLayout {
                                    id: event
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Rectangle { implicitWidth: 10; implicitHeight: 10; radius: Math.min(5, monitor.look.radius); color: event.modelData.bad ? monitor.heatRed : monitor.heatYellow }
                                    Caption { text: monitor.eventTime(event.modelData.time); Layout.preferredWidth: 130 }
                                    Label {
                                        text: event.modelData.title + (event.modelData.count > 1 ? " ×" + event.modelData.count : "")
                                        color: monitor.ink
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }
                                    Caption { text: event.modelData.text; Layout.fillWidth: true; elide: Text.ElideRight }
                                }
                            }
                            Caption {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: monitor.driveLog.available === false ? qsTr("The system log isn't readable, so only stalls measured by Shrew are listed.")
                                    : qsTr("Stalls are measured while Shrew or its tray icon runs. Errors come from the last week of the system log, and sudden stops from the last eight startups.")
                            }
                        }
                    }

                    SectionTitle { text: qsTr("Drive health") }
                    Caption {
                        visible: !monitor.smartDrives.length
                        text: monitor.smart.available === false ? qsTr("Drive health needs the UDisks service (udisks2), which isn't running.")
                            : monitor.smart.drives ? qsTr("No drive here reports SMART health.") : qsTr("Reading drive health…")
                    }
                    Repeater {
                        model: monitor.smartDrives
                        Panel {
                            id: healthPanel
                            required property var modelData
                            readonly property var d: modelData
                            readonly property bool ok: d.problems.length === 0
                            readonly property var keyAttributes: (d.attributes || []).filter(attribute => attribute.key)
                            implicitHeight: healthBody.implicitHeight + 28
                            ColumnLayout {
                                id: healthBody
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 14
                                spacing: 10
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Heading {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        size: 15
                                        literal: true
                                        text: [healthPanel.d.model, monitor.decimalAmount(healthPanel.d.size), healthPanel.d.device]
                                            .filter(Boolean).join(" · ")
                                    }
                                    Rectangle {
                                        radius: 10
                                        implicitHeight: 24
                                        implicitWidth: badge.implicitWidth + 20
                                        color: monitor.blend(monitor.surface, healthPanel.ok ? monitor.mint : monitor.heatRed, 0.22)
                                        Label {
                                            id: badge
                                            anchors.centerIn: parent
                                            text: healthPanel.ok ? qsTr("Healthy") : qsTr("Needs attention")
                                            color: healthPanel.ok ? monitor.mint : monitor.heatRed
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                }
                                Caption {
                                    visible: !healthPanel.ok
                                    Layout.fillWidth: true
                                    wrapMode: Text.Wrap
                                    color: monitor.heatRed
                                    text: healthPanel.d.problems.join(" · ")
                                }
                                Bars {
                                    Layout.fillWidth: true
                                    ink: monitor.ink
                                    muted: monitor.muted
                                    track: monitor.borderColor
                                    labelWidth: 120
                                    valueWidth: 190
                                    barHeight: 10
                                    rows: [
                                        healthPanel.d.percentUsed === undefined || healthPanel.d.percentUsed === null ? null : {
                                            label: qsTr("Wear"), fraction: healthPanel.d.percentUsed / 100,
                                            color: monitor.loadColor(healthPanel.d.percentUsed / 100),
                                            text: qsTr("%1% of rated life used").arg(healthPanel.d.percentUsed)},
                                        healthPanel.d.spare === undefined || healthPanel.d.spare === null ? null : {
                                            label: qsTr("Spare capacity"), fraction: healthPanel.d.spare / 100,
                                            color: healthPanel.d.spare <= (healthPanel.d.spareThreshold || 0) ? monitor.heatRed : monitor.mint,
                                            text: qsTr("%1% (minimum %2%)").arg(healthPanel.d.spare).arg(healthPanel.d.spareThreshold)}
                                    ].filter(Boolean)
                                }
                                TemperatureCard {
                                    visible: healthPanel.d.temperature != null
                                    label: qsTr("Drive temperature")
                                    reading: healthPanel.d.temperature
                                    limit: healthPanel.d.warningTemp || healthPanel.d.criticalTemp
                                    limitLabel: healthPanel.d.warningTemp ? qsTr("Warning threshold %1") : qsTr("Hardware limit %1")
                                }
                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: monitor.tileColumns
                                    uniformCellWidths: true
                                    columnSpacing: 10
                                    rowSpacing: 10
                                    Repeater {
                                        model: [
                                            {label: qsTr("Data written"), value: monitor.decimalAmount(healthPanel.d.dataWritten)},
                                            {label: qsTr("Data read"), value: monitor.decimalAmount(healthPanel.d.dataRead)},
                                            {label: qsTr("Powered on"), value: monitor.hours(healthPanel.d.powerOnHours)},
                                            {label: qsTr("Power cycles"), value: monitor.count(healthPanel.d.powerCycles)},
                                            {label: qsTr("Unsafe shutdowns"), value: monitor.count(healthPanel.d.unsafeShutdowns),
                                                note: qsTr("power lost before a clean shutdown")},
                                            {label: qsTr("Media errors"), value: monitor.count(healthPanel.d.mediaErrors),
                                                bad: healthPanel.d.mediaErrors > 0},
                                            {label: qsTr("Error log entries"), value: monitor.count(healthPanel.d.errorLogEntries)},
                                            {label: qsTr("Busy time"), value: monitor.minutes(healthPanel.d.busyMinutes)},
                                            {label: qsTr("Above warning temp."), value: monitor.minutes(healthPanel.d.warningTempMinutes),
                                                bad: healthPanel.d.criticalTempMinutes > 0,
                                                note: healthPanel.d.criticalTempMinutes > 0
                                                    ? qsTr("%1 above critical").arg(monitor.minutes(healthPanel.d.criticalTempMinutes)) : ""},
                                            {label: qsTr("Bad sectors"), value: monitor.count(healthPanel.d.badSectors), bad: healthPanel.d.badSectors > 0},
                                            {label: qsTr("Last self-test"), value: healthPanel.d.selftest || ""}
                                        ].concat(healthPanel.keyAttributes.map(attribute => ({
                                            label: attribute.name, value: attribute.shown, bad: attribute.failing,
                                            note: attribute.threshold > 0 ? qsTr("value %1, threshold %2").arg(attribute.value).arg(attribute.threshold) : ""})))
                                         .filter(tile => tile.value !== "")
                                        StatTile {
                                            required property var modelData
                                            color: monitor.alternateSurface
                                            label: modelData.label
                                            value: modelData.value
                                            note: modelData.note || ""
                                            valueColor: modelData.bad ? monitor.heatRed : monitor.ink
                                        }
                                    }
                                }
                                ToolButton {
                                    id: allAttributes
                                    visible: (healthPanel.d.attributes || []).length > 0
                                    checkable: true
                                    implicitHeight: 30
                                    text: (checked ? "▾  " : "▸  ") + qsTr("All SMART attributes (%1)").arg((healthPanel.d.attributes || []).length)
                                }
                                Bars {
                                    visible: allAttributes.checked
                                    Layout.fillWidth: true
                                    ink: monitor.ink
                                    muted: monitor.muted
                                    track: monitor.borderColor
                                    labelWidth: 220
                                    valueWidth: 220
                                    // Normalised values count down toward the threshold; the bar shows the value out of
                                    // the usual 100 (or 200/253 where the drive starts higher).
                                    rows: (healthPanel.d.attributes || []).map(attribute => ({
                                        label: attribute.id + " " + attribute.name,
                                        fraction: attribute.value / (attribute.value > 200 ? 253 : attribute.value > 100 ? 200 : 100),
                                        color: attribute.failing ? monitor.heatRed : monitor.blue,
                                        text: attribute.shown + qsTr("  ·  %1 (thr %2)").arg(attribute.value).arg(attribute.threshold)}))
                                }
                                Caption {
                                    text: [healthPanel.d.serial ? qsTr("Serial %1").arg(healthPanel.d.serial) : "",
                                        healthPanel.d.updated ? qsTr("Read by the drive %1").arg(monitor.when(healthPanel.d.updated)) : "",
                                        qsTr("via UDisks")].filter(Boolean).join(" · ")
                                }
                            }
                        }
                    }

                    SectionTitle { visible: monitor.otherDisks.length > 0; text: qsTr("Partitions and virtual devices") }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.otherDisks
                            StatTile {
                                required property var modelData
                                readonly property var info: (monitor.snapshot.diskInfo || {})[modelData.name] || {}
                                label: [modelData.name, info.model || ""].filter(Boolean).join(" · ")
                                value: qsTr("R %1  W %2").arg(monitor.rate(modelData.down)).arg(monitor.rate(modelData.up))
                                note: info.capacity > 0 ? monitor.amount(info.capacity) : ""
                            }
                        }
                    }
                }
            }
            }

            DiskMap {
                id: diskMap
                ink: monitor.ink
                muted: monitor.muted
                surface: monitor.surface
                borderColor: monitor.borderColor
                warningColor: monitor.amber
                hoverSurface: monitor.blend(monitor.surface, monitor.accent, monitor.darkTheme ? 0.28 : 0.17)
                tileColors: [monitor.accent, monitor.mint, monitor.blue, monitor.violet, monitor.amber]
                    .map(color => monitor.blend(monitor.surface, color, monitor.darkTheme ? 0.25 : 0.19))
                formatSize: value => monitor.amount(value)
                onScanRequested: path => monitor.scanDirectory(path)
            }

            // ── Network ──────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.networkPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 10

                    Heading { text: qsTr("Network interfaces") }
                    TemperatureGrid { readings: monitor.networkTemperatures }
                    Caption { visible: !monitor.networkRows.length; text: qsTr("No network interfaces reported") }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.room >= 820 ? 2 : 1
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            // Busiest first, then by name.
                            model: monitor.networkRows.slice().sort((a, b) =>
                                (b.received + b.sent) - (a.received + a.sent) || a.name.localeCompare(b.name))
                            ChartBox {
                                required property var modelData
                                readonly property var info: (monitor.snapshot.networkInfo || {})[modelData.name] || {}
                                readonly property var history: monitor.netTrends[modelData.name] || {}
                                label: [modelData.name, info.state || "", info.speed > 0 ? info.speed + " Mbit/s" : ""].filter(Boolean).join(" · ")
                                value: qsTr("↓ %1  ↑ %2").arg(monitor.rate(modelData.down)).arg(monitor.rate(modelData.up))
                                format: monitor.rate
                                series: history.down || []
                                secondarySeries: history.up || []
                                secondaryAccent: monitor.blue
                                maxValue: Math.max(1, ...series, ...secondarySeries)
                                accent: monitor.mint
                                chartHeight: 80
                                note: qsTr("Totals: %1 received, %2 sent").arg(monitor.amount(modelData.received)).arg(monitor.amount(modelData.sent))
                            }
                        }
                    }
                    RowLayout {
                        spacing: 8
                        Rectangle { implicitWidth: 10; implicitHeight: 10; color: monitor.mint }
                        Caption { text: qsTr("Receive") }
                        Rectangle { implicitWidth: 10; implicitHeight: 10; color: monitor.blue }
                        Caption { text: qsTr("Send") }
                    }
                    Repeater {
                        model: monitor.wifiLinks
                        ChartBox {
                            required property var modelData
                            required property int index
                            readonly property var link: modelData
                            label: qsTr("Wi-Fi signal") + (monitor.wifiLinks.length > 1 ? " · " + modelData.name : "")
                            value: monitor.signalWord(link.signal) + "  " + link.signal + " dBm"
                            valueColor: monitor.signalColor(link.signal)
                            format: value => (value - 100).toFixed(0) + " dBm"
                            series: index ? [] : monitor.trends.wifi || []
                            maxValue: 80
                            accent: monitor.violet
                            chartHeight: 80
                            note: [link.ssid, link.address, link.band ? qsTr("%1 GHz").arg(link.band) : "", monitor.wifiChannel(link),
                                monitor.linkSpeed(link) ? qsTr("%1 Mbit/s").arg(monitor.linkSpeed(link)) : ""].filter(Boolean).join(" · ")
                        }
                    }
                    Caption {
                        // Wi-Fi is connected but no signal came back: the collector reads it through iw.
                        visible: !monitor.wifiLinks.length && monitor.adapterDetails.some(adapter => / · Wi-Fi$/.test(adapter.title)
                            && adapter.rows.some(row => row.value === "up"))
                        text: qsTr("Install iw to see the Wi-Fi signal, network name and channel.")
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }
                    SectionTitle { visible: monitor.adapterDetails.length > 0; text: qsTr("Adapter details") }
                    GridLayout {
                        visible: monitor.adapterDetails.length > 0
                        Layout.fillWidth: true
                        columns: monitor.room >= 820 ? 2 : 1
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.adapterDetails
                            Panel {
                                id: adapterPanel
                                required property var modelData
                                Layout.preferredWidth: 1
                                Layout.alignment: Qt.AlignTop
                                implicitHeight: adapterBody.implicitHeight + 24
                                ColumnLayout {
                                    id: adapterBody
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 12
                                    spacing: 8
                                    Caption { text: adapterPanel.modelData.title; color: monitor.accent; font.weight: Font.DemiBold }
                                    InfoGrid { Layout.fillWidth: true; rows: adapterPanel.modelData.rows }
                                }
                            }
                        }
                    }
                    SectionTitle { text: qsTr("Apps using the network") }
                    Panel {
                        implicitHeight: appList.implicitHeight + 24
                        ColumnLayout {
                            id: appList
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 7
                            Repeater {
                                model: monitor.networkApps.slice(0, 8)
                                RowLayout {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 12
                                    Label { text: modelData.name; color: monitor.ink; textFormat: Text.PlainText; elide: Text.ElideRight; Layout.preferredWidth: 170 }
                                    Meter {
                                        Layout.fillWidth: true
                                        fraction: (modelData.rate || 0) / Math.max(1, monitor.networkApps[0].rate || 0)
                                        fillColor: monitor.mint
                                    }
                                    Label { text: monitor.rate(modelData.rate); color: monitor.ink; horizontalAlignment: Text.AlignRight; Layout.preferredWidth: 90 }
                                    Caption { text: modelData.connections === 1 ? qsTr("1 connection") : qsTr("%1 connections").arg(modelData.connections); horizontalAlignment: Text.AlignRight; Layout.preferredWidth: 96 }
                                }
                            }
                            Caption {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: monitor.snapshot.networkApps === null && !monitor.networkApps.length ? qsTr("Reading connections… This needs the ss command (iproute2).")
                                    : !monitor.networkApps.length ? qsTr("None of your apps has a connection open.")
                                    : qsTr("Download and upload together, for your own apps. Counts TCP only, so some video and game traffic is missing.")
                            }
                        }
                    }
                    Panel {
                        implicitHeight: pingBody.implicitHeight + 28
                        ColumnLayout {
                            id: pingBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8
                            Heading { text: qsTr("Ping"); size: 16 }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 8
                                Repeater {
                                    model: [{key: "off", title: qsTr("Off")}, {key: "router", title: qsTr("My router")},
                                        {key: "cloudflare", title: "Cloudflare"}, {key: "google", title: "Google"}]
                                    ActionButton {
                                        required property var modelData
                                        text: modelData.title
                                        selected: monitor.pingTarget === modelData.key
                                        Accessible.checked: selected
                                        onClicked: {
                                            if (!selected) {
                                                monitor.setOption("pingTarget", modelData.key)
                                                monitor.startPing()
                                            }
                                        }
                                    }
                                }
                                Picker {
                                    objectName: "pingCountPicker"
                                    width: 120
                                    visible: monitor.pingTarget !== "off"
                                    enabled: !monitor.pingRunning
                                    Accessible.name: qsTr("Number of pings")
                                    model: monitor.pingCounts.map(count => qsTr("%1 pings").arg(count))
                                    currentIndex: Math.max(0, monitor.pingCounts.indexOf(monitor.pingCount))
                                    onActivated: index => monitor.setOption("pingCount", monitor.pingCounts[index])
                                }
                                ActionButton {
                                    visible: monitor.pingTarget !== "off"
                                    text: monitor.pingRunning ? qsTr("Stop") : monitor.pings.length ? qsTr("Restart") : qsTr("Start")
                                    onClicked: monitor.pingRunning ? monitor.stopPing() : monitor.startPing()
                                }
                            }
                            Caption {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: monitor.pingProblem === "missing" ? qsTr("The ping command isn't installed.")
                                    : monitor.pingProblem === "offline" ? qsTr("Couldn't send a ping. Check that you're connected.")
                                    : monitor.pingTarget === "off" ? qsTr("Check for lag, jitter and lost packets.")
                                    : qsTr("One packet a second, then it stops by itself so nobody blocks you. If your router is slow too, the problem is at home, not your provider.")
                            }
                        }
                    }
                    ChartBox {
                        visible: monitor.pings.length > 0 || monitor.pingRunning
                        label: monitor.pingRunning ? qsTr("Ping %1 of %2").arg(monitor.pings.length).arg(monitor.pingCount) : qsTr("Ping results")
                        value: !monitor.lastPing ? "—" : monitor.lastPing.ms === null ? qsTr("no reply") : monitor.milliseconds(monitor.lastPing.ms)
                        format: monitor.milliseconds
                        series: monitor.pingTimes
                        maxValue: Math.max(20, ...series)
                        accent: monitor.amber
                        chartHeight: 80
                        note: monitor.pings.length ? qsTr("Jitter %1 · %2 of %3 lost").arg(monitor.milliseconds(monitor.pingJitter))
                            .arg(monitor.pings.length - monitor.pingTimes.length).arg(monitor.pings.length) : qsTr("Waiting for a reply…")
                    }
                }
            }
            }

            // ── Sensors ──────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.sensorsPage
            PageScroll {
                id: sensorsScroll
                ColumnLayout {
                    width: parent.width
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Heading { Layout.fillWidth: true; text: qsTr("Temperatures") }
                        Caption { text: qsTr("%1 of %2").arg(monitor.filteredTemperatures.length).arg(monitor.temperatures.length) }
                        Field {
                            Layout.preferredWidth: 190
                            Accessible.name: qsTr("Filter temperature sensors")
                            hint: qsTr("Filter sensors")
                            text: monitor.sensorQuery
                            onTextEdited: monitor.sensorQuery = text
                        }
                        ViewSwitch {
                            options: [{key: "bars", title: qsTr("Bars")}, {key: "list", title: qsTr("Cards")}]
                            current: monitor.sensorView
                            onPicked: key => monitor.setOption("sensorView", key)
                        }
                    }
                    Caption {
                        visible: !monitor.filteredTemperatures.length
                        text: monitor.temperatures.length ? qsTr("No matching sensors") : qsTr("No temperature sensors reported")
                    }
                    Panel {
                        visible: monitor.sensorView === "bars" && monitor.filteredTemperatures.length > 0
                        implicitHeight: temperatureBars.implicitHeight + 24
                        Bars {
                            id: temperatureBars
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            ink: monitor.ink
                            muted: monitor.muted
                            track: monitor.borderColor
                            labelWidth: 170
                            valueWidth: 140
                            // Bars fill toward the sensor's limit, or 110 °C where it doesn't report one.
                            rowsClickable: true
                            onRowMenuRequested: row => sensorMenu.openFor(row.label)
                            rows: monitor.filteredTemperatures.map(sensor => ({
                                label: sensor.name,
                                fraction: sensor.value / (sensor.limit > 0 ? sensor.limit : 110),
                                color: sensor.limit > 0 ? monitor.temperatureColor(sensor) : monitor.blue,
                                text: monitor.temperature(sensor.value) + (sensor.limit > 0 ? " / " + sensor.limit.toFixed(0) + "°" : "")}))
                        }
                    }
                    GridLayout {
                        visible: monitor.sensorView === "list"
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.filteredTemperatures
                            TemperatureCard {
                                required property var modelData
                                label: modelData.name
                                reading: modelData.value
                                limit: modelData.limit
                                HoverHandler { cursorShape: Qt.PointingHandCursor }
                                TapHandler {
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onTapped: sensorMenu.openFor(modelData.name)
                                    onLongPressed: sensorMenu.openFor(modelData.name)
                                }
                            }
                        }
                    }
                    Menu {
                        id: sensorMenu
                        property string sensor
                        function openFor(name) { sensor = name; popup() }
                        MenuItem {
                            text: qsTr("Hide “%1”").arg(sensorMenu.sensor)
                            onTriggered: monitor.hideSensor(sensorMenu.sensor)
                        }
                    }
                    // Hidden sensors stay listed here, reported or not, so they can be brought back.
                    Flow {
                        visible: monitor.hiddenSensors.length > 0
                        Layout.fillWidth: true
                        spacing: 6
                        Caption { text: qsTr("Hidden:"); height: 28; verticalAlignment: Text.AlignVCenter }
                        Repeater {
                            model: Array.from(monitor.hiddenSensors || [])
                            ToolButton {
                                required property string modelData
                                implicitHeight: 28
                                font.pixelSize: 12
                                text: qsTr("%1 · Show").arg(modelData)
                                contentItem: Label {
                                    text: parent.text
                                    font: parent.font
                                    color: monitor.accent
                                    textFormat: Text.PlainText
                                    verticalAlignment: Text.AlignVCenter
                                }
                                Accessible.name: qsTr("Show sensor %1").arg(modelData)
                                onClicked: monitor.showSensor(modelData)
                            }
                        }
                    }
                    Caption {
                        text: qsTr("Bars fill toward each sensor's hardware limit (110 °C where none is reported). Green: >10 °C to spare, yellow: within 10 °C, red: at the limit. Click a sensor to hide it, such as a header with nothing connected that reports a bogus reading.")
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        SectionTitle { Layout.fillWidth: true; text: qsTr("Fans") }
                        ActionButton {
                            text: monitor.aioEnabled ? qsTr("Open AIO") : qsTr("Set up AIO")
                            onClicked: {
                                monitor.setOption("aioEnabled", true)
                                monitor.page = monitor.aioPage
                            }
                        }
                    }
                    GridLayout {
                        visible: monitor.readableFans.length > 0
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.readableFans
                            StatTile {
                                required property var modelData
                                label: monitor.fanLabel(modelData)
                                value: monitor.fanSpeed(modelData)
                                note: modelData.name.split(" · ")[0]
                            }
                        }
                    }
                    UnavailableFans {}

                    SectionTitle { visible: monitor.powerSensors.length > 0 || Boolean(monitor.snapshot.profile); text: qsTr("Power sensors") }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.tileColumns
                        uniformCellWidths: true
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: monitor.powerSensors
                            StatTile {
                                required property var modelData
                                label: modelData.label
                                value: modelData.value
                                note: modelData.note
                            }
                        }
                        StatTile {
                            visible: Boolean(monitor.snapshot.profile)
                            label: qsTr("Platform profile")
                            value: monitor.snapshot.profile || ""
                        }
                    }
                }
            }
            }

            // ── System ───────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.systemPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        Heading { Layout.fillWidth: true; text: qsTr("System") }
                        Caption { id: copiedNote; visible: false; text: qsTr("Copied") ; color: monitor.mint }
                        ActionButton {
                            text: qsTr("Copy details")
                            enabled: monitor.systemReport.length > 0
                            onClicked: {
                                monitor.copyText(monitor.systemReport)
                                copiedNote.visible = true
                                copiedTimer.restart()
                            }
                            Timer { id: copiedTimer; interval: 2000; onTriggered: copiedNote.visible = false }
                        }
                    }
                    Caption { visible: !monitor.system.kernel; text: qsTr("Reading system details…") }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.room >= 900 ? 2 : 1
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12
                        Repeater {
                            model: monitor.systemSections.filter(section => section.rows.length)
                            Panel {
                                id: section
                                required property var modelData
                                Layout.preferredWidth: 1
                                Layout.alignment: Qt.AlignTop
                                Layout.rowSpan: modelData.rows.length > 12 ? 2 : 1
                                implicitHeight: sectionBody.implicitHeight + 24
                                ColumnLayout {
                                    id: sectionBody
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 12
                                    spacing: 8
                                    Caption { text: section.modelData.title; color: monitor.accent; font.weight: Font.DemiBold }
                                    InfoGrid { Layout.fillWidth: true; rows: section.modelData.rows }
                                }
                            }
                        }
                    }

                    Panel {
                        visible: (monitor.sysCpu.clusters || []).length > 0
                        implicitHeight: clusterBody.implicitHeight + 24
                        ColumnLayout {
                            id: clusterBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8
                            Caption { text: qsTr("Core clusters · top clock"); color: monitor.accent; font.weight: Font.DemiBold }
                            Bars {
                                Layout.fillWidth: true
                                ink: monitor.ink
                                muted: monitor.muted
                                track: monitor.borderColor
                                barColor: monitor.accent
                                labelWidth: 120
                                valueWidth: 150
                                rows: (monitor.sysCpu.clusters || []).map(cluster => ({
                                    label: cluster.cpus > 1 ? qsTr("CPUs %1–%2").arg(cluster.first).arg(cluster.first + cluster.cpus - 1)
                                        : qsTr("CPU %1").arg(cluster.first),
                                    fraction: (cluster.maxMHz || 0) / (monitor.sysCpu.maxMHz || 1),
                                    text: monitor.gigahertz(cluster.maxMHz) + (cluster.minMHz ? qsTr(" (min %1)").arg(monitor.gigahertz(cluster.minMHz)) : "")}))
                            }
                        }
                    }
                }
            }
            }

            // ── Kernel ───────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.kernelPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 12

                    Heading { text: qsTr("Kernel") }
                    Caption {
                        visible: Boolean(monitor.system.kernel)
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: [qsTr("Running kernel %1").arg(monitor.system.kernel || ""), monitor.system.arch]
                            .filter(Boolean).join(" · ")
                    }
                    Caption {
                        readonly property var previous: monitor.kernel.previous || null
                        text: [monitor.kernel.available === false ? qsTr("journalctl isn't available: PCIe counters only")
                                : monitor.kernel.uptime === undefined ? qsTr("Reading the kernel log…")
                                : qsTr("This boot: %1 errors, %2 warnings").arg(monitor.kernel.errors || 0).arg(monitor.kernel.warnings || 0),
                            !previous ? "" : previous.clean ? qsTr("previous boot shut down cleanly")
                                : qsTr("previous boot ended without a clean shutdown, %1").arg(monitor.clockTime(previous.ended))]
                            .filter(Boolean).join(" · ")
                        color: previous && !previous.clean ? monitor.amber : monitor.muted
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }

                    // What the previous boot's kernel log was full of before it ended without a shutdown.
                    Panel {
                        id: beforePanel
                        objectName: "kernelBefore"
                        readonly property var previous: monitor.kernel.previous || null
                        readonly property var trouble: previous && !previous.clean ? previous.trouble || [] : []
                        visible: trouble.length > 0
                        border.color: monitor.heatRed
                        implicitHeight: beforeBody.implicitHeight + 24
                        ColumnLayout {
                            id: beforeBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8
                            Caption {
                                Layout.fillWidth: true
                                text: beforePanel.previous && beforePanel.previous.partial
                                    ? qsTr("Before the previous boot ended (its last %1 kernel warnings and errors)").arg(Number(20000).toLocaleString(Qt.locale(), "f", 0))
                                    : qsTr("Before the previous boot ended")
                                color: monitor.heatRed
                                font.weight: Font.DemiBold
                                wrapMode: Text.Wrap
                            }
                            Repeater {
                                model: beforePanel.trouble
                                ColumnLayout {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 2
                                    Label {
                                        Layout.fillWidth: true
                                        text: qsTr("%1× %2").arg(Number(modelData.count).toLocaleString(Qt.locale(), "f", 0)).arg(modelData.message)
                                        color: monitor.ink
                                        textFormat: Text.PlainText
                                        wrapMode: Text.Wrap
                                    }
                                    Caption {
                                        Layout.fillWidth: true
                                        text: qsTr("%1 to %2").arg(monitor.clockTime(modelData.since)).arg(monitor.clockTime(modelData.last))
                                    }
                                }
                            }
                        }
                    }

                    Panel {
                        visible: monitor.kernelAlerts.length > 0
                        border.color: monitor.kernelTrouble ? monitor.kernelColor : monitor.muted
                        implicitHeight: alertBody.implicitHeight + 24
                        ColumnLayout {
                            id: alertBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8
                            RowLayout {
                                Layout.fillWidth: true
                                Caption { Layout.fillWidth: true; text: monitor.kernelTrouble ? qsTr("Unusual right now") : qsTr("For your information"); color: monitor.kernelTrouble ? monitor.kernelColor : monitor.muted; font.weight: Font.DemiBold }
                                ActionButton { text: qsTr("Clear"); onClicked: monitor.clearKernelAlerts() }
                            }
                            Repeater {
                                model: monitor.kernelAlerts
                                RowLayout {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Rectangle {
                                        Layout.alignment: Qt.AlignTop
                                        Layout.topMargin: 5
                                        implicitWidth: 8; implicitHeight: 8; radius: 4
                                        color: monitor.severityColor(modelData.severity)
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: modelData.text
                                        color: monitor.ink
                                        textFormat: Text.PlainText
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }
                        }
                    }

                    // One row per part of the computer; its messages open on a click.
                    Repeater {
                        model: monitor.kernelAreas
                        Panel {
                            id: areaPanel
                            required property var modelData
                            readonly property bool open: Boolean(monitor.kernelOpen[modelData.name])
                            implicitHeight: areaBody.implicitHeight + 16
                            ColumnLayout {
                                id: areaBody
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 6
                                AbstractButton {
                                    Layout.fillWidth: true
                                    implicitHeight: 32
                                    hoverEnabled: true
                                    Accessible.role: Accessible.Button
                                    Accessible.name: areaPanel.modelData.name + ", " + areaPanel.modelData.summary
                                    onClicked: monitor.toggleKernelArea(areaPanel.modelData.name)
                                    background: Rectangle {
                                        radius: Math.min(8, monitor.look.radius)
                                        color: parent.hovered ? monitor.alternateSurface : "transparent"
                                    }
                                    contentItem: RowLayout {
                                        spacing: 10
                                        Label {
                                            text: "›"
                                            rotation: areaPanel.open ? 90 : 0
                                            color: monitor.ink
                                            font.pixelSize: 22
                                            horizontalAlignment: Text.AlignHCenter
                                            Layout.leftMargin: 4
                                            Layout.preferredWidth: 16
                                        }
                                        Rectangle {
                                            implicitWidth: 10; implicitHeight: 10; radius: 5
                                            color: areaPanel.modelData.severity === "ok" ? monitor.heatGreen : monitor.severityColor(areaPanel.modelData.severity)
                                        }
                                        Label {
                                            text: areaPanel.modelData.name
                                            color: monitor.ink
                                            font.pixelSize: 14
                                            font.weight: Font.DemiBold
                                            textFormat: Text.PlainText
                                        }
                                        Caption {
                                            Layout.fillWidth: true
                                            text: areaPanel.modelData.summary
                                            elide: Text.ElideRight
                                        }
                                        Caption { text: monitor.clockTime(areaPanel.modelData.last); Layout.rightMargin: 6 }
                                    }
                                }
                                InfoGrid {
                                    visible: areaPanel.open && areaPanel.modelData.pcie.length > 0
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 32
                                    Layout.rightMargin: 8
                                    labelWidth: 150
                                    rows: areaPanel.modelData.pcie.map(device => ({
                                        label: device.address + (device.label ? " · " + device.label : ""),
                                        value: qsTr("%1 correctable · %2 uncorrectable errors").arg(device.correctable).arg(device.nonfatal + device.fatal)}))
                                }
                                Repeater {
                                    model: areaPanel.open ? areaPanel.modelData.groups : []
                                    RowLayout {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 8
                                        Layout.rightMargin: 14
                                        spacing: 10
                                        Label {
                                            Layout.preferredWidth: 40
                                            Layout.alignment: Qt.AlignTop
                                            horizontalAlignment: Text.AlignRight
                                            text: modelData.count + "×"
                                            color: monitor.severityColor(modelData.severity)
                                            font.pixelSize: 12
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: modelData.message
                                            color: modelData.severity !== "info" ? monitor.ink : monitor.muted
                                            font.pixelSize: 12
                                            textFormat: Text.PlainText
                                            wrapMode: Text.WrapAnywhere
                                        }
                                        Caption { Layout.alignment: Qt.AlignTop; text: monitor.clockTime(modelData.clock) }
                                    }
                                }
                                Item { visible: areaPanel.open; implicitHeight: 4 }
                            }
                        }
                    }
                    Caption {
                        text: qsTr("Warnings and errors from this boot's kernel log, by part of the computer. Green: only routine messages. Clear hides the tab's dot and Overview's banner until something new happens; the messages stay here.")
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }
                }
            }
            }

            LazyPage {
                page: monitor.aioPage
            PageScroll {
                ColumnLayout {
                    width: parent.width
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        Heading { Layout.fillWidth: true; text: qsTr("AIO liquid cooler") }
                        ActionButton {
                            text: qsTr("Hide AIO page")
                            onClicked: {
                                monitor.page = monitor.sensorsPage
                                if (monitor.startPage === "aio")
                                    monitor.setOption("startPage", "sensors")
                                monitor.setOption("aioEnabled", false)
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        StatTile {
                            Layout.fillWidth: true
                            label: qsTr("Pump speed")
                            value: monitor.pumpSensor ? monitor.fanSpeed(monitor.pumpSensor) : "—"
                            note: monitor.pumpSensor ? monitor.pumpSensor.name
                                : monitor.pumpSensorId ? qsTr("Saved sensor unavailable") : qsTr("Select a pump sensor below")
                        }
                        TemperatureCard {
                            label: qsTr("CPU temperature")
                            reading: monitor.cpuTemperature?.value
                            limit: monitor.cpuTemperature?.limit
                        }
                    }
                    Caption {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: qsTr("Select the RPM sensor for the motherboard header connected to your pump lead. Compare the readings with your UEFI hardware monitor if the channels are unlabeled.")
                    }
                    Picker {
                        Layout.fillWidth: true
                        objectName: "pumpSensorPicker"
                        Accessible.name: qsTr("Pump RPM sensor")
                        textRole: "name"
                        valueRole: "id"
                        model: [{id: "", name: qsTr("Select a pump sensor")}].concat(monitor.pumpChoices)
                        currentIndex: 1 + monitor.pumpChoices.findIndex(sensor => sensor.id === monitor.pumpSensorId)
                        onActivated: index => monitor.setOption("pumpSensorId", valueAt(index))
                    }
                    Caption {
                        visible: !monitor.pumpChoices.length
                        text: qsTr("No RPM sensors reported.")
                    }
                }
            }
            }

            // ── Customize ────────────────────────────────────────────────────────────
            LazyPage {
                page: monitor.customizePage
            PageScroll {
                id: customize
                // The tray's "About Shrew" lands here, scrolled down once the page has laid out.
                Timer {
                    interval: 150
                    running: monitor.aboutRequested
                    onTriggered: {
                        customize.scrollTo(aboutPanel.y)
                        monitor.aboutRequested = false
                    }
                }
                ColumnLayout {
                    width: parent.width
                    spacing: 12

                    Heading { text: qsTr("Pick a world"); size: 24 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: monitor.cardColumns
                        uniformCellWidths: true
                        columnSpacing: 12
                        rowSpacing: 12
                        Repeater {
                            model: monitor.page === monitor.customizePage ? Themes.themes : []
                            AbstractButton {
                                id: world
                                required property var modelData
                                readonly property bool current: monitor.look.key === modelData.key
                                // "My desktop" has no palette of its own to preview.
                                readonly property color paper: modelData.surface || monitor.systemSurface
                                readonly property color text_: modelData.ink || systemColors.windowText
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: 178
                                hoverEnabled: true
                                Accessible.name: modelData.name
                                Accessible.checked: current
                                onClicked: monitor.setOption("theme", modelData.key)
                                background: Rectangle {
                                    color: world.paper
                                    radius: world.modelData.radius
                                    border.width: world.current || world.visualFocus ? 4 : world.hovered ? 3 : 1
                                    border.color: world.current || world.hovered || world.visualFocus ? monitor.ink : monitor.borderColor
                                }
                                contentItem: Item {
                                    Backdrop {
                                        id: preview
                                        x: 4
                                        y: 4
                                        width: parent.width - 8
                                        height: 112
                                        radius: Math.max(0, world.modelData.radius - 4)
                                        // The background the user chose for this theme; a picture shows over it below.
                                        readonly property string chosen: monitor.customLook(world.modelData.key).wallpaper || "theme"
                                        scene: chosen === "theme" || chosen === "picture" ? world.modelData.scene : chosen
                                        clock: world.hovered ? monitor.sceneClock : 20
                                        plainTop: systemColors.window
                                        plainBottom: systemColors.highlight
                                    }
                                    Image {
                                        visible: preview.chosen === "picture" && status === Image.Ready
                                        x: preview.x
                                        y: preview.y
                                        width: preview.width
                                        height: preview.height
                                        source: preview.chosen === "picture" ? monitor.customLook(world.modelData.key).wallpaperPicture || "" : ""
                                        sourceSize.width: 400
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        clip: true
                                    }
                                    RunningShrew {
                                        objectName: "cardShrew-" + world.modelData.key
                                        width: 104
                                        height: 72
                                        x: 22
                                        y: preview.y + preview.height - height + 4
                                        stride: world.hovered ? monitor.stride : 0.7
                                        effort: 0.5
                                        pixel: Boolean(world.modelData.pixel)
                                        outfit: monitor.outfitFor(world.modelData)
                                        fur: world.modelData.fur
                                        belly: world.modelData.belly
                                        outline: world.modelData.chart === "comic" ? "#15131a" : "transparent"
                                    }
                                    Column {
                                        x: 16
                                        y: preview.y + preview.height + 8
                                        width: parent.width - 32
                                        spacing: world.modelData.numberGap || 0
                                        Label {
                                            text: world.modelData.name + (world.current ? "  ✓" : "")
                                            color: world.text_
                                            font.family: world.modelData.font || Application.font.family
                                            font.weight: world.modelData.weight
                                            font.variableAxes: ({wght: world.modelData.weight})
                                            font.pixelSize: Math.round(19 * world.modelData.numberScale)
                                        }
                                        Label { width: parent.width; elide: Text.ElideRight; text: world.modelData.blurb; color: world.text_; font.pixelSize: 12 }
                                    }
                                }
                            }
                        }
                    }

                    Choice {
                        label: qsTr("Background")
                        note: monitor.wallpaper === "picture" && picture.status === Image.Error
                            ? qsTr("That picture can't be opened, so the theme's background is showing.")
                            : pictureLoader.status === Loader.Error ? qsTr("No file picker is installed. Drag a picture onto the window instead.")
                            : qsTr("You can also drag a picture onto the window.")
                        options: [{key: "theme", title: qsTr("Match theme")}]
                            .concat(Themes.scenes.map(item => ({key: item.key, title: item.name})))
                            .concat([{key: "plain", title: qsTr("Plain")}, {key: "picture", title: qsTr("My picture…")}])
                        current: monitor.wallpaper
                        onPicked: key => {
                            if (key !== "picture")
                                monitor.setOption("wallpaper", key)
                            else if (pictureLoader.item)
                                pictureLoader.item.open()
                            else
                                pictureLoader.source = "PictureDialog.qml"
                        }
                        Loader {
                            id: pictureLoader
                            onLoaded: item.open()
                        }
                        Connections {
                            target: pictureLoader.item
                            function onAccepted() { monitor.usePicture(pictureLoader.item.selectedFile) }
                        }
                    }
                    // The shrew wears each choice as you pick it. Saved for the current theme only.
                    Panel {
                        id: dressing
                        implicitHeight: Math.max(dressBody.implicitHeight, dressStage.height) + 28
                        Rectangle {
                            id: dressStage
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.margins: 14
                            width: 150
                            height: 112
                            radius: Math.max(0, monitor.look.radius - 4)
                            color: monitor.darkTheme ? Qt.rgba(1, 1, 1, 0.05) : Qt.rgba(0, 0, 0, 0.04)
                            clip: true
                            Backdrop {
                                anchors.fill: parent
                                radius: parent.radius
                                scene: monitor.scene
                                clock: dressHover.hovered ? monitor.sceneClock : 20
                                plainTop: systemColors.window
                                plainBottom: systemColors.highlight
                            }
                            Image {
                                anchors.fill: parent
                                visible: monitor.showsPicture
                                source: monitor.showsPicture ? monitor.wallpaperPicture : ""
                                sourceSize.width: 300
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                            RunningShrew {
                                objectName: "dressingShrew"
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                width: 132
                                height: 92
                                stride: dressHover.hovered ? monitor.stride : 0.7
                                effort: 0.5
                                pixel: Boolean(monitor.look.pixel)
                                outfit: monitor.shownOutfit
                                fur: monitor.look.fur
                                belly: monitor.look.belly
                                outline: monitor.look.chart === "comic" ? monitor.ink : "transparent"
                            }
                            HoverHandler { id: dressHover }
                        }
                        ColumnLayout {
                            id: dressBody
                            anchors.left: dressStage.right
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8
                            Heading { text: qsTr("Dress the shrew"); size: 16 }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 8
                                Repeater {
                                    model: [{key: "theme", title: qsTr("Match theme")}]
                                        .concat(Themes.outfits.map(item => ({key: item.key, title: item.name})))
                                        .concat([{key: "none", title: qsTr("Just fur")}])
                                    ActionButton {
                                        required property var modelData
                                        text: modelData.title
                                        selected: monitor.outfit === modelData.key
                                        Accessible.checked: selected
                                        onClicked: monitor.setOption("outfit", modelData.key)
                                    }
                                }
                            }
                            Caption {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: qsTr("Saved for %1. Each theme keeps its own outfit and background.").arg(monitor.look.name)
                            }
                        }
                    }
                    Choice {
                        label: qsTr("Moving animations")
                        note: qsTr("Backgrounds and the shrew. Any movement keeps the screen and graphics chip awake, so by default they hold still on battery. They also slow or stop if Shrew starts using too much CPU.")
                        options: [{key: "on", title: qsTr("On")}, {key: "battery", title: qsTr("Still on battery")}, {key: "off", title: qsTr("Off")}]
                        current: ["on", "battery", "off"].indexOf(monitor.motion) >= 0 ? monitor.motion : "battery"
                        onPicked: key => monitor.setOption("motion", key)
                    }
                    Choice {
                        label: qsTr("Open Shrew on")
                        options: [{key: "last", title: qsTr("Last page used")}].concat(monitor.tabs.filter(tab => tab.key !== "diskmap" && tab.key !== "customize"))
                        current: monitor.startPage
                        onPicked: key => monitor.setOption("startPage", key)
                    }
                    Choice {
                        label: qsTr("Processes open as")
                        options: [{key: "heatmap", title: qsTr("Heatmap")}, {key: "list", title: qsTr("List")}]
                        current: monitor.processView
                        onPicked: key => {
                            monitor.setOption("processView", key)
                            monitor.processHeatmap = key === "heatmap"
                        }
                    }

                    SectionTitle { text: qsTr("About") }
                    Panel {
                        id: aboutPanel
                        objectName: "aboutPanel"
                        implicitHeight: aboutBody.implicitHeight + 28
                        ColumnLayout {
                            id: aboutBody
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 10
                            RowLayout {
                                spacing: 12
                                ShrewIcon {
                                    Layout.preferredWidth: 44
                                    Layout.preferredHeight: 44
                                    ink: monitor.ink
                                    alert: monitor.ink
                                }
                                ColumnLayout {
                                    spacing: 2
                                    Heading { text: "Shrew"; size: 22 }
                                    Caption { text: qsTr("Version %1").arg(Qt.application.version) }
                                }
                            }
                            Label {
                                Layout.fillWidth: true
                                text: qsTr("A small, quick system monitor that keeps an eye on your computer.")
                                color: monitor.ink
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                            }
                            InfoGrid {
                                Layout.fillWidth: true
                                rows: [
                                    {label: qsTr("License"), value: qsTr("Open source, under the MIT license")},
                                    {label: qsTr("Fonts"), value: qsTr("Audiowide, Bangers, Fredoka, Press Start 2P and VT323, under the SIL Open Font License")},
                                    {label: qsTr("Copyright"), value: "© 2026 thinhammer"},
                                    {label: qsTr("Running on"), value: [monitor.osSummary, monitor.system.kernel ? "Linux " + monitor.system.kernel : ""].filter(Boolean).join(" · ")},
                                    {label: qsTr("Graphics"), value: monitor.graphicsInUse},
                                ].filter(row => row.value)
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                Label {
                                    text: qsTr("Draw with")
                                    color: monitor.ink
                                }
                                ViewSwitch {
                                    objectName: "graphicsSwitch"
                                    enabled: monitor.graphicsReason !== "environment"
                                    current: monitor.drawWith
                                    options: [{key: "auto", title: qsTr("Automatic")}, {key: "vulkan", title: "Vulkan"},
                                              {key: "opengl", title: "OpenGL"}]
                                    onPicked: key => monitor.pickGraphics(key)
                                }
                                ActionButton {
                                    objectName: "restartShrew"
                                    visible: monitor.drawWith !== monitor.graphicsStarted
                                        || (monitor.drawWith === "vulkan" && monitor.graphicsReason === "failed")
                                    text: qsTr("Restart Shrew")
                                    onClicked: monitor.restartShrew()
                                }
                                Item { Layout.fillWidth: true }
                            }
                            Caption {
                                objectName: "graphicsNote"
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: monitor.graphicsNote
                                    || (monitor.drawWith !== monitor.graphicsStarted ? qsTr("The change takes effect when Shrew restarts.")
                                    : monitor.graphicsReason === "failed" ? (monitor.drawWith === "vulkan" ? qsTr("Vulkan didn't start on this computer, so Shrew uses OpenGL. Restart to try it again.")
                                        : qsTr("Vulkan didn't start on this computer, so Shrew uses OpenGL. Pick Vulkan to try it again."))
                                    : monitor.graphicsReason === "noVulkan" ? qsTr("No working Vulkan driver was found, so Shrew uses OpenGL.")
                                    : monitor.graphicsReason === "environment" ? qsTr("Set by SHREW_GRAPHICS or QSG_RHI_BACKEND when Shrew was started.")
                                    : qsTr("Automatic uses Vulkan when your graphics driver supports it, which costs less CPU, and OpenGL otherwise."))
                            }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 8
                                ActionButton {
                                    text: qsTr("Website")
                                    onClicked: Qt.openUrlExternally(monitor.sourceUrl)
                                }
                                ActionButton {
                                    text: qsTr("Report a problem")
                                    onClicked: Qt.openUrlExternally(monitor.sourceUrl + "/issues")
                                }
                                ActionButton {
                                    objectName: "licenses"
                                    visible: monitor.noticesUrl.toString() !== ""
                                    text: qsTr("Licenses")
                                    onClicked: Qt.openUrlExternally(monitor.noticesUrl)
                                }
                                ActionButton {
                                    objectName: "copyVersion"
                                    text: qsTr("Copy version details")
                                    onClicked: monitor.copyText(["Shrew " + Qt.application.version, monitor.osSummary,
                                        monitor.system.kernel ? "Linux " + monitor.system.kernel : "", monitor.system.arch || "", monitor.graphicsInUse].filter(Boolean).join("\n"))
                                }
                            }
                        }
                    }
                }
            }
            }
        }
    }
}
