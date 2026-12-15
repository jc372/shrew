import QtQuick
import QtQuick.Shapes

// Line icons on a 24-unit grid, drawn here so they match on every desktop.
Item {
    id: icon
    property string name
    property color ink: "white"
    implicitWidth: 20
    implicitHeight: 20
    readonly property var paths: ({
        overview: "M4 13 A8 8 0 0 1 20 13 M12 13 L16 8 M4 18 H20",
        processes: "M4 5 H11 V13 H4 Z M14 5 H20 V9 H14 Z M14 12 H20 V19 H14 Z M4 16 H11 V19 H4 Z",
        cpu: "M7 7 H17 V17 H7 Z M10 3 V7 M14 3 V7 M10 17 V21 M14 17 V21 M3 10 H7 M3 14 H7 M17 10 H21 M17 14 H21",
        memory: "M3 8 H21 V16 H3 Z M7 11 V13 M12 11 V13 M17 11 V13 M6 16 V19 M18 16 V19",
        gpu: "M3 6 V19 M3 8 H21 V16 H3 M8 12 A2 2 0 1 0 12 12 A2 2 0 1 0 8 12 M16 11 V13",
        npu: "M7 7 H17 V17 H7 Z M10 3 V7 M14 3 V7 M10 17 V21 M14 17 V21 M3 12 H7 M17 12 H21 M10 14.5 L12 9.5 L14 14.5 Z",
        power: "M13 3 L5 14 H11 L10 21 L19 10 H13 Z",
        storage: "M4 6 H20 V18 H4 Z M4 13 H20 M16 15.5 H17",
        diskmap: "M4 4 H20 V20 H4 Z M13 4 V20 M13 11 H20 M4 14 H13",
        network: "M8 20 V5 L4 9 M8 5 L12 9 M16 4 V19 L12 15 M16 19 L20 15",
        sensors: "M10 14 V5 A2 2 0 0 1 14 5 V14 A4 4 0 1 1 10 14 M12 10 V17",
        system: "M3 5 H21 V16 H3 Z M9 20 H15 M12 16 V20",
        kernel: "M4 5 H20 V19 H4 Z M7 9 L10 12 L7 15 M12 15 H16",
        aio: "M12 3 C8 9 6 12 6 15 A6 6 0 0 0 18 15 C18 12 16 9 12 3 Z",
        customize: "M4 20 C4 16 6 15 9 15 L9 15 C11 17 9 20 4 20 M9 14 L18 4 L20 6 L11 16",
        pause: "M8 5 V19 M16 5 V19",
        play: "M7 5 L19 12 L7 19 Z"
    })
    Shape {
        width: 24; height: 24
        anchors.centerIn: parent
        scale: Math.min(icon.width, icon.height) / 24
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: icon.ink; strokeWidth: 2; fillColor: "transparent"
            capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
            PathSvg { path: icon.paths[icon.name] || "" }
        }
    }
}
