import QtQuick

// A small chart of the last five minutes of a reading: a filled line, and optionally a second, thinner one.
Canvas {
    id: spark

    property var samples: []
    property var secondary: []
    property color ink: "white"
    property color secondaryInk: "gray"
    property real ceiling: 100
    readonly property int span: 60   // readings shown: five minutes at one reading every 5 s

    onSamplesChanged: requestPaint()
    onSecondaryChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function trace(context, series) {
        const step = (width - 2) / (span - 1)
        const y = value => height - 1 - (height - 3) * Math.max(0, Math.min(1, value / Math.max(0.001, ceiling)))
        series.forEach((value, index) => {
            const x = width - 1 - (series.length - 1 - index) * step
            if (index === 0)
                context.moveTo(x, y(value))
            else
                context.lineTo(x, y(value))
        })
        return width - 1 - (series.length - 1) * step
    }

    onPaint: {
        const context = getContext("2d")
        context.clearRect(0, 0, width, height)
        context.lineJoin = "round"
        context.lineCap = "round"
        const recent = samples.slice(-span), other = secondary.slice(-span)
        if (recent.length > 1) {
            context.beginPath()
            const left = trace(context, recent)
            context.lineTo(width - 1, height)
            context.lineTo(left, height)
            context.closePath()
            context.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.18)
            context.fill()
            context.beginPath()
            trace(context, recent)
            context.lineWidth = 2
            context.strokeStyle = ink
            context.stroke()
        }
        if (other.length > 1) {
            context.beginPath()
            trace(context, other)
            context.lineWidth = 1.2
            context.strokeStyle = secondaryInk
            context.stroke()
        }
    }
}
