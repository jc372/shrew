import QtQuick
import QtQuick.Shapes

Item {
    id: shrew

    // Fractions from 0 to 1, or negative before the first sample.
    property real cpu: -1
    property real memory: -1
    property bool hot: false
    property color ink: "white"
    property color activityColor: ink
    property color alert: "red"

    readonly property color activeInk: hot ? alert : activityColor

    function whiskerLength(value) {
        return value < 0 ? 2.5 : 1.8 + 3.2 * Math.max(0, Math.min(1, value))
    }

    Shape {
        width: 24
        height: 24
        anchors.centerIn: parent
        scale: Math.min(shrew.width, shrew.height) / 24
        preferredRendererType: Shape.CurveRenderer

        // Round ear and a long, tapered snout in profile.
        ShapePath {
            strokeColor: shrew.hot ? shrew.alert : shrew.ink
            strokeWidth: 1.75
            fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin
            capStyle: ShapePath.RoundCap
            PathSvg { path: "M21 12.5 Q17.6 11.6 14.4 8.4 Q12.7 6.8 10.5 7 Q10.7 3.7 7.7 3.7 Q4.6 3.7 5 7.8 Q2.5 10.1 2.5 13.4 Q2.5 18.7 8.2 19 Q13 19.2 16.8 15.9 L21 12.5 Z" }
        }
        ShapePath {
            strokeColor: "transparent"
            fillColor: shrew.ink
            PathAngleArc { centerX: 11.4; centerY: 10.8; radiusX: 1.15; radiusY: 1.15; startAngle: 0; sweepAngle: 360 }
        }

        // The upper and lower whiskers grow with CPU and memory use.
        ShapePath {
            strokeColor: shrew.activeInk
            strokeWidth: 1.4
            capStyle: ShapePath.RoundCap
            fillColor: "transparent"
            startX: 16.5
            startY: 14.1
            PathLine { x: 16.5 + shrew.whiskerLength(shrew.cpu); y: 15.4 }
        }
        ShapePath {
            strokeColor: shrew.activeInk
            strokeWidth: 1.4
            capStyle: ShapePath.RoundCap
            fillColor: "transparent"
            startX: 15.2
            startY: 16.1
            PathLine { x: 15.2 + shrew.whiskerLength(shrew.memory); y: 18.7 }
        }
    }
}
