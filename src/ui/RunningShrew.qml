pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

// The mascot, facing right, drawn on a 130 × 90 board with its feet at the bottom.
Item {
    id: shrew

    property real stride: 0       // leg phase in radians
    property real effort: 0       // 0 = standing, 1 = flat out
    property bool asleep: false
    property bool hot: false
    property real rage: 0         // 0 = calm, 1 = furious
    property bool pixel: false
    property string outfit: "none"
    property color fur: "#a9795a"
    property color belly: "#e8c7a4"
    property color outline: "transparent"
    readonly property color coat: Qt.tint(fur, Qt.rgba(0.86, 0.08, 0.06, 0.6 * rage))
    readonly property color shade: Qt.darker(coat, 1.35)

    implicitWidth: 130
    implicitHeight: 90

    Item {
        id: board
        width: 130; height: 90
        anchors.centerIn: parent
        scale: Math.min(shrew.width / width, shrew.height / height)
        // Drawing into a tiny texture turns the same artwork into pixel art.
        layer.enabled: shrew.pixel
        layer.smooth: false
        layer.textureSize: Qt.size(52, 36)

        component Leg: Rectangle {
            property real lead: 0
            visible: !shrew.asleep
            width: 8; height: 20; radius: 4
            y: 66
            transformOrigin: Item.Top
            rotation: Math.sin(shrew.stride + lead) * 42 * Math.min(1, shrew.effort * 1.6)
        }
        component Ink: ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
        }

        Item {
            width: 130; height: 90
            y: shrew.asleep ? 16 : -Math.abs(Math.sin(shrew.stride)) * 5 * shrew.effort
            rotation: shrew.asleep ? 0 : Math.sin(shrew.stride * 2) * 2.5 * shrew.effort

            Shape {   // tail
                width: 130; height: 90
                transform: Rotation { origin.x: 28; origin.y: 62; angle: shrew.asleep ? -14 : Math.sin(shrew.stride * 0.5) * 9 }
                preferredRendererType: Shape.CurveRenderer
                Ink { strokeColor: shrew.shade; strokeWidth: 5; fillColor: "transparent"; PathSvg { path: "M30 62 C18 66 14 52 3 48" } }
            }
            Leg { x: 46; color: shrew.shade; lead: Math.PI }
            Leg { x: 84; color: shrew.shade; lead: 0.6 }

            Shape {
                width: 130; height: 90
                visible: shrew.outfit === "cape"
                preferredRendererType: Shape.CurveRenderer
                transform: Rotation { origin.x: 76; origin.y: 32; angle: Math.sin(shrew.stride) * 6 * shrew.effort + (shrew.asleep ? -10 : 6) }
                Ink {
                    fillColor: "#1557d6"; strokeColor: "#15131a"; strokeWidth: 2
                    PathSvg { path: "M78 31 C58 18 34 14 6 20 C14 27 8 34 14 41 C24 38 28 46 38 48 C54 46 66 44 76 46 Z" }
                }
            }

            Shape {   // body, then belly
                width: 130; height: 90
                preferredRendererType: Shape.CurveRenderer
                Ink {
                    fillColor: shrew.coat; strokeColor: shrew.outline; strokeWidth: shrew.outline.a > 0 ? 3 : -1
                    PathSvg { path: "M26 58 C25 38 44 27 64 29 C74 29 82 32 90 38 C98 43 106 51 124 55 C128 56 128 60 124 60 C110 62 100 69 88 70 C74 76 42 77 33 71 C28 68 26 63 26 58 Z" }
                }
                Ink { fillColor: shrew.belly; PathSvg { path: "M40 70 C52 63 72 66 86 63 C98 60 108 59 124 59 C110 62 100 68 88 69 C74 74 50 75 40 70 Z" } }
                Ink { strokeColor: shrew.shade; strokeWidth: 1.3; fillColor: "transparent"; PathSvg { path: "M110 59 L104 69 M112 59 L110 70 M108 58 L98 65" } }
            }
            Leg { x: 38; color: shrew.coat; visible: !shrew.asleep }
            Leg { x: 76; color: shrew.coat; lead: Math.PI + 0.6; visible: !shrew.asleep }

            Rectangle { x: 73; y: 22; width: 19; height: 19; radius: 10; color: shrew.shade; Rectangle { anchors.centerIn: parent; width: 11; height: 11; radius: 6; color: "#f2a3a0" } }
            Rectangle { x: 122; y: 53; width: 8; height: 8; radius: 4; color: "#f07a86" }
            Rectangle { visible: !shrew.asleep; x: 97; y: 46; width: 7; height: 7; radius: 4; color: "#17110f"; Rectangle { x: 3.6; y: 1; width: 2.4; height: 2.4; radius: 1.2; color: "white" } }
            Rectangle { visible: shrew.asleep; x: 96; y: 50; width: 9; height: 2; radius: 1; color: "#17110f"; rotation: 12 }
            Rectangle { x: 93; y: 56; width: 8; height: 5; radius: 3; color: "#ff5a4d"; opacity: shrew.hot ? 0.9 : 0.25 }

            Loader {
                sourceComponent: ({headlamp: headlamp, shades: shades, snorkel: snorkel, headphones: headphones, crown: crown})[shrew.outfit] || null
            }
            Loader {
                active: shrew.rage > 0 && !shrew.asleep
                opacity: shrew.rage
                sourceComponent: fury
            }
        }
    }

    // Glowing eye, angry brow, bared teeth, raised hackles and steam.
    Component {
        id: fury
        Item {
            Repeater {
                model: 5
                Rectangle {
                    required property int index
                    readonly property real rise: (shrew.stride * 0.09 + index / 5) % 1
                    width: 5 + 13 * rise; height: width; radius: width / 2
                    x: 78 - 46 * rise - width / 2; y: 20 - 26 * rise - width / 2
                    color: "white"; opacity: 0.8 * (1 - rise)
                }
            }
            Shape {
                width: 130; height: 90
                preferredRendererType: Shape.CurveRenderer
                Ink { fillColor: shrew.shade; PathSvg { path: "M34 42 L30 30 L43 35 L43 23 L53 31 L56 19 L64 30 L69 21 L73 32 L60 34 Z" } }
                Ink { fillColor: "#4a0710"; PathSvg { path: "M100 58 C108 58 116 59 123 60 C117 69 106 71 100 66 Z" } }
                Ink { fillColor: "white"; PathSvg { path: "M103 58 L106 64 L109 58.5 Z M110 58.5 L113 64.5 L116 59 Z M104 68 L107 63.5 L110 67.5 Z" } }
            }
            Rectangle { x: 94; y: 43; width: 13; height: 13; radius: 7; color: "#ffd21f"; opacity: 0.45 }
            Rectangle { x: 96.5; y: 45.5; width: 8; height: 8; radius: 4; color: "#fff2a0"; Rectangle { x: 3.5; y: 2.5; width: 3.5; height: 3.5; radius: 2; color: "#c00010" } }
            Rectangle { x: 91; y: 41; width: 18; height: 4.5; radius: 2; color: "#17110f"; rotation: 28 }
        }
    }
    Component {
        id: headlamp
        Shape {
            width: 130; height: 90
            preferredRendererType: Shape.CurveRenderer
            Ink { fillGradient: LinearGradient { x1: 101; y1: 40; x2: 190; y2: 40; GradientStop { position: 0; color: shrew.asleep ? "transparent" : "#88fff0a8" } GradientStop { position: 1; color: "#00fff0a8" } }
                PathSvg { path: "M101 35 L190 8 L190 74 L101 43 Z" } }
            Ink { strokeColor: "#e2483d"; strokeWidth: 5; fillColor: "transparent"; PathSvg { path: "M78 33 C84 31 92 33 97 38" } }
            Ink { fillColor: "#ffe68a"; strokeColor: "#6b4a1a"; strokeWidth: 2; PathAngleArc { centerX: 98; centerY: 38; radiusX: 5; radiusY: 5; startAngle: 0; sweepAngle: 360 } }
        }
    }
    Component {
        id: shades
        Item {
            Rectangle { x: 82; y: 45; width: 16; height: 3; color: "#0d0b16"; rotation: 6 }
            Rectangle { x: 93; y: 44; width: 17; height: 10; radius: 3; color: "#0d0b16"; rotation: 14; Rectangle { x: 3; y: 2; width: 6; height: 2; radius: 1; color: "#ff8ad0" } }
        }
    }
    Component {
        id: snorkel
        Item {
            Rectangle { x: 82; y: 12; width: 5; height: 46; radius: 3; color: "#ff8a3d" }
            Rectangle { x: 82; y: 12; width: 5; height: 9; radius: 3; color: "#ffe14d" }
            Rectangle { x: 92; y: 41; width: 18; height: 15; radius: 7; color: "#77c9f5ff"; border.color: "#ff8a3d"; border.width: 2.5; rotation: 14 }
        }
    }
    Component {
        id: headphones
        Shape {
            width: 130; height: 90
            preferredRendererType: Shape.CurveRenderer
            Ink { strokeColor: "#20242a"; strokeWidth: 4.5; fillColor: "transparent"; PathSvg { path: "M80 38 C76 20 92 18 99 36" } }
            Ink { fillColor: "#39ff6a"; strokeColor: "#20242a"; strokeWidth: 3; PathAngleArc { centerX: 82; centerY: 39; radiusX: 7; radiusY: 8; startAngle: 0; sweepAngle: 360 } }
        }
    }
    Component {
        id: crown
        Shape {
            width: 130; height: 90
            preferredRendererType: Shape.CurveRenderer
            Ink { fillColor: "#ffd91f"; strokeColor: "#a8660a"; strokeWidth: 2; PathSvg { path: "M84 34 L80 14 L88 22 L94 11 L98 24 L107 19 L101 39 Z" } }
        }
    }
}
