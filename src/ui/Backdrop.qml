pragma ComponentBehavior: Bound

import QtQuick
import "Themes.js" as Themes

// An animated scene. `clock` is the only thing that moves it: whoever owns the clock sets the
// frame rate and speed, and a constant clock gives a still picture.
Item {
    id: backdrop

    property string scene: "plain"
    property real clock: 0
    property real radius: 0
    property bool distant: false    // behind a page full of panels: leave out the foreground props
    property color plainTop: "#333"
    property color plainBottom: "#222"
    readonly property real unit: Math.max(0.4, Math.min(1.6, height / 420))

    function wrap(value, span) { return span > 0 ? ((value % span) + span) % span : 0 }
    function rnd(index, salt) { return Themes.scatter(index, salt) }

    clip: true

    Loader {
        anchors.fill: parent
        sourceComponent: ({burrow: burrow, nightdrive: nightdrive, arcade: arcade, reef: reef,
            comic: comic, hacker: hacker})[backdrop.scene] || plain
    }

    component Sky: Rectangle {
        id: sky
        property color upper
        property color lower
        anchors.fill: parent
        radius: backdrop.radius
        gradient: Gradient {
            GradientStop { position: 0; color: sky.upper }
            GradientStop { position: 1; color: sky.lower }
        }
    }

    Component {
        id: plain
        Sky { upper: backdrop.plainTop; lower: backdrop.plainBottom }
    }

    // Soil strata with pebbles, roots and mushrooms; glow-worms wander through.
    Component {
        id: burrow
        Item {
            Sky { upper: "#3a2618"; lower: "#150e0b" }
            Canvas {
                anchors.fill: parent
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d"), u = backdrop.unit
                    c.clearRect(0, 0, width, height)
                    const strata = ["#4a2f1d", "#33211a", "#241713"]
                    for (let band = 0; band < 3; ++band) {
                        c.fillStyle = strata[band]
                        c.beginPath()
                        c.moveTo(0, height)
                        for (let x = 0; x <= width + 20; x += 20)
                            c.lineTo(x, height * (0.22 + band * 0.25) + Math.sin(x / (90 + band * 40) + band * 2) * 14 * u)
                        c.lineTo(width, height)
                        c.closePath()
                        c.fill()
                    }
                    c.strokeStyle = "#6b4528"
                    c.lineCap = "round"
                    for (let i = 0; i < width / 110; ++i) {
                        const x = (i + backdrop.rnd(i, 1)) * 110, length = (40 + 90 * backdrop.rnd(i, 2)) * u
                        c.lineWidth = (2 + 3 * backdrop.rnd(i, 3)) * u
                        c.beginPath()
                        c.moveTo(x, -4)
                        c.bezierCurveTo(x + 18 * u, length * 0.4, x - 18 * u, length * 0.6, x + 8 * u, length)
                        c.stroke()
                    }
                    for (let i = 0; i < width * height / 9000; ++i) {
                        c.fillStyle = i % 3 ? "#5b4030" : "#7a5a42"
                        c.beginPath()
                        const r = (2 + 5 * backdrop.rnd(i, 6)) * u
                        c.ellipse(backdrop.rnd(i, 4) * width, height * (0.3 + 0.65 * backdrop.rnd(i, 5)), r * 2, r * 1.4)
                        c.fill()
                    }
                }
            }
            Repeater {
                model: backdrop.distant ? 0 : Math.ceil(backdrop.width / 130)
                Item {
                    id: mushroom
                    required property int index
                    readonly property real size: (22 + 26 * backdrop.rnd(index, 8)) * backdrop.unit
                    readonly property color glow: ["#55d6a4", "#f07fba", "#7fb8ff"][index % 3]
                    x: (index + 0.75 * backdrop.rnd(index, 7)) * 130
                    y: backdrop.height - size * 1.7 - 26 * backdrop.unit
                    opacity: 0.8 + 0.2 * Math.sin(backdrop.clock * 1.4 + index * 2)
                    Repeater {
                        model: 3
                        Rectangle {
                            required property int index
                            width: mushroom.size * (1.5 + index * 0.7); height: width; radius: width / 2
                            x: (mushroom.size - width) / 2; y: (mushroom.size * 0.6 - height) / 2
                            color: mushroom.glow; opacity: 0.07
                        }
                    }
                    Rectangle { x: mushroom.size * 0.39; y: mushroom.size * 0.4; width: mushroom.size * 0.22; height: mushroom.size * 1.4; radius: width / 2; color: "#e8d2b4" }
                    Rectangle {
                        width: mushroom.size; height: mushroom.size * 0.55
                        topLeftRadius: height; topRightRadius: height; bottomLeftRadius: 4; bottomRightRadius: 4
                        color: mushroom.glow
                        Rectangle { x: parent.width * 0.25; y: parent.height * 0.35; width: parent.width * 0.16; height: width; radius: width / 2; color: "white"; opacity: 0.6 }
                        Rectangle { x: parent.width * 0.6; y: parent.height * 0.25; width: parent.width * 0.12; height: width; radius: width / 2; color: "white"; opacity: 0.6 }
                    }
                }
            }
            Repeater {
                model: 14
                Rectangle {
                    required property int index
                    width: 4 + index % 3; height: width; radius: width / 2
                    color: index % 2 ? "#ffd166" : "#8df5cb"
                    x: backdrop.wrap(backdrop.rnd(index, 9) * backdrop.width + backdrop.clock * (6 + index), backdrop.width)
                    y: backdrop.height * (0.15 + 0.7 * backdrop.rnd(index, 10)) + Math.sin(backdrop.clock + index) * 12
                    opacity: 0.35 + 0.55 * Math.abs(Math.sin(backdrop.clock * 0.8 + index * 1.7))
                }
            }
        }
    }

    // A striped sun over a grid that rushes toward you.
    Component {
        id: nightdrive
        Item {
            id: road
            readonly property real horizon: height * 0.56
            Sky { upper: "#0d0829"; lower: "#5a1d6e" }
            Repeater {
                model: 36
                Rectangle {
                    required property int index
                    width: index % 5 ? 1.5 : 3; height: width; radius: width
                    x: backdrop.rnd(index, 1) * road.width; y: backdrop.rnd(index, 2) * road.horizon * 0.85
                    opacity: 0.35 + 0.5 * Math.abs(Math.sin(backdrop.clock * 0.7 + index))
                }
            }
            Canvas {
                id: sun
                visible: !backdrop.distant
                width: road.horizon * 1.05; height: width
                x: road.width * 0.66 - width / 2; y: road.horizon - height * 0.78
                onWidthChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    const fill = c.createLinearGradient(0, 0, 0, height)
                    fill.addColorStop(0, "#ffe05c")
                    fill.addColorStop(0.5, "#ff7a6b")
                    fill.addColorStop(1, "#ff2f92")
                    c.fillStyle = fill
                    c.beginPath()
                    c.arc(width / 2, height / 2, width / 2 - 1, 0, Math.PI * 2)
                    c.fill()
                    for (let i = 0; i < 6; ++i)
                        c.clearRect(0, height * (0.42 + i * 0.075), width, height * (0.008 + i * 0.005))
                }
            }
            Canvas {
                id: ground
                y: road.horizon; width: road.width; height: road.height - y
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    c.fillStyle = "#170a38"
                    c.fillRect(0, 0, width, height)
                    c.strokeStyle = "#c23a9c"
                    c.lineWidth = 1.5
                    const middle = width * 0.66
                    for (let i = -30; i <= 30; ++i) {
                        c.beginPath()
                        c.moveTo(middle + i * width / 40, 0)
                        c.lineTo(middle + i * width / 6, height)
                        c.stroke()
                    }
                }
            }
            Rectangle { y: road.horizon - 1; width: road.width; height: 3; color: "#ff8ad0" }
            Repeater {
                model: 10
                Rectangle {
                    required property int index
                    readonly property real depth: backdrop.wrap(index / 10 + backdrop.clock * 0.16, 1)
                    width: road.width; height: 1 + 2 * depth
                    y: road.horizon + ground.height * depth * depth
                    color: "#ff5fc0"; opacity: 0.25 + 0.65 * depth
                }
            }
        }
    }

    // Square stars in three speeds, stepped clouds and a drifting cheese moon.
    Component {
        id: arcade
        Item {
            id: pixels
            readonly property int dot: Math.max(2, Math.round(5 * backdrop.unit))
            Sky { upper: "#0b0d1a"; lower: "#27306b" }
            Repeater {
                model: 46
                Rectangle {
                    required property int index
                    width: index % 3 + 2; height: width
                    color: ["#ffffff", "#ffd91f", "#45b0ff", "#ff6fcf"][index % 4]
                    x: Math.round(backdrop.wrap(backdrop.rnd(index, 1) * pixels.width - backdrop.clock * 14 * (1 + index % 3), pixels.width) / 2) * 2
                    y: Math.round(backdrop.rnd(index, 2) * pixels.height * 0.9)
                }
            }
            component Sprite: Item {
                id: sprite
                property var map: []
                property var colors: ({})
                width: map[0].length * pixels.dot; height: map.length * pixels.dot
                Repeater {
                    model: sprite.map.join("").length
                    Rectangle {
                        required property int index
                        readonly property string mark: sprite.map.join("")[index]
                        visible: mark !== "."
                        width: pixels.dot; height: pixels.dot
                        x: index % sprite.map[0].length * pixels.dot
                        y: Math.floor(index / sprite.map[0].length) * pixels.dot
                        color: sprite.colors[mark] || "transparent"
                    }
                }
            }
            Sprite {
                x: pixels.width * 0.8; y: pixels.height * 0.1 + Math.round(Math.sin(backdrop.clock) * 2) * pixels.dot
                colors: ({y: "#ffd91f", o: "#e09a12"})
                map: ["...yyyy...", ".yyyyyyyy.", ".yyooyyyy.", "yyyooyyyyy", "yyyyyyyooy", "yyyyyyyooy", "yoyyyyyyyy", ".yyyyoyyy.", ".yyyyyyyy.", "...yyyy..."]
            }
            Repeater {
                model: 3
                Sprite {
                    required property int index
                    x: Math.round((backdrop.wrap(pixels.width * (0.15 + index * 0.4) - backdrop.clock * (9 + 5 * index), pixels.width + width) - width) / pixels.dot) * pixels.dot
                    y: pixels.height * (0.18 + 0.2 * index)
                    opacity: 0.6
                    colors: ({w: "#8e9be8", s: "#5563b8"})
                    map: ["....wwww......", "..wwwwwwww....", ".wwwwwwwwwwww.", "wwwwwwwwwwwwww", ".ssssssssssss."]
                }
            }
        }
    }

    // Light shafts, kelp, fish and bubbles.
    Component {
        id: reef
        Item {
            id: sea
            Sky { upper: "#1593ad"; lower: "#031c30" }
            Repeater {
                model: 5
                Rectangle {
                    required property int index
                    x: sea.width * (0.05 + index * 0.23); y: -sea.height * 0.3
                    width: 50 * backdrop.unit; height: sea.height * 1.3
                    rotation: 16 + Math.sin(backdrop.clock * 0.25 + index) * 3
                    color: "#c8fbff"; opacity: 0.07
                }
            }
            Repeater {
                model: Math.ceil(sea.width / 46)
                Rectangle {
                    required property int index
                    width: (9 + 6 * backdrop.rnd(index, 2)) * backdrop.unit
                    height: (50 + 120 * backdrop.rnd(index, 1)) * backdrop.unit
                    radius: width / 2
                    x: (index + 0.6 * backdrop.rnd(index, 3)) * 46; y: sea.height - height + 8
                    color: ["#0f7a6a", "#126a7c", "#c2557a", "#1c8f66"][index % 4]
                    transformOrigin: Item.Bottom
                    rotation: Math.sin(backdrop.clock * 0.9 + index * 0.8) * 7
                }
            }
            Repeater {
                model: 6
                Item {
                    id: fish
                    required property int index
                    readonly property real size: (18 + 14 * backdrop.rnd(index, 5)) * backdrop.unit
                    readonly property color tint: ["#ff9b80", "#ffd86b", "#e79cff"][index % 3]
                    x: backdrop.wrap(backdrop.rnd(index, 4) * sea.width + backdrop.clock * (16 + 7 * index), sea.width + 80) - 60
                    y: sea.height * (0.14 + 0.12 * index) + Math.sin(backdrop.clock * 1.3 + index) * 6
                    Rectangle { x: -fish.size * 0.22; y: fish.size * 0.12; width: fish.size * 0.42; height: width; rotation: 45; color: Qt.darker(fish.tint, 1.2) }
                    Rectangle { width: fish.size * 1.35; height: fish.size * 0.7; radius: height / 2; color: fish.tint }
                    Rectangle { x: fish.size * 0.98; y: fish.size * 0.2; width: fish.size * 0.13; height: width; radius: width; color: "#06222f" }
                }
            }
            Repeater {
                model: 26
                Rectangle {
                    required property int index
                    width: (5 + 13 * backdrop.rnd(index, 6)) * backdrop.unit; height: width; radius: width / 2
                    color: "#22ffffff"; border.color: "#aae8fbff"
                    x: backdrop.rnd(index, 7) * sea.width + Math.sin(backdrop.clock * 1.5 + index) * 8
                    y: sea.height - backdrop.wrap(backdrop.rnd(index, 8) * sea.height + backdrop.clock * (22 + width * 2), sea.height + 30)
                }
            }
        }
    }

    // Slow sunburst under halftone dots.
    Component {
        id: comic
        Item {
            id: page
            Sky { upper: "#ffd93b"; lower: "#ffd93b" }
            Canvas {
                width: Math.ceil(Math.hypot(page.width, page.height) * 1.5); height: width
                x: page.width * 0.66 - width / 2; y: page.height * 0.6 - height / 2
                rotation: backdrop.clock * 3
                onWidthChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d"), r = width / 2
                    c.clearRect(0, 0, width, height)
                    c.fillStyle = "#ffc21a"
                    for (let i = 0; i < 18; ++i) {
                        c.beginPath()
                        c.moveTo(r, r)
                        c.lineTo(r + r * Math.cos(i * Math.PI / 9), r + r * Math.sin(i * Math.PI / 9))
                        c.lineTo(r + r * Math.cos((i + 0.5) * Math.PI / 9), r + r * Math.sin((i + 0.5) * Math.PI / 9))
                        c.closePath()
                        c.fill()
                    }
                }
            }
            Canvas {
                anchors.fill: parent
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    c.fillStyle = "#ff8a2b"
                    for (let row = 0; row * 11 < height; ++row) {
                        const r = 5 * (row * 11 / height - 0.45)
                        for (let x = row % 2 ? 0 : 7; r > 0.3 && x < width + 7; x += 14) {
                            c.beginPath()
                            c.arc(x, row * 11, r, 0, Math.PI * 2)
                            c.fill()
                        }
                    }
                }
            }
        }
    }

    Component {
        id: hacker
        Item {
            id: rain
            Sky { upper: "#020703"; lower: "#06180b" }
            Repeater {
                model: Math.ceil(rain.width / 24)
                Text {
                    required property int index
                    readonly property int length: 6 + Math.floor(12 * backdrop.rnd(index, 1))
                    x: index * 24
                    y: backdrop.wrap(backdrop.rnd(index, 2) * 900 + backdrop.clock * (28 + 60 * backdrop.rnd(index, 3)), rain.height + height) - height
                    font.family: "VT323"; font.pixelSize: 18
                    lineHeight: 0.85
                    color: index % 4 ? "#1f9e48" : "#39ff6a"
                    opacity: 0.35 + 0.5 * backdrop.rnd(index, 4)
                    textFormat: Text.PlainText
                    text: Array.from({length: length}, (_, row) =>
                        "01<>/{}[]$#*+=;:sudolsgrepcat"[Math.floor(29 * backdrop.rnd(index * 31 + row, 5))]).join("\n")
                }
            }
        }
    }
}
