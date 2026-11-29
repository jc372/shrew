import QtQuick

Canvas {
    id: plot

    property var samples: []
    property var secondarySamples: []
    property var positions: []
    property color secondaryInk: "#c5adff"
    property color ink: "#69d8b2"
    property color gridColor: "#253447"
    property real ceiling: 100

    onSamplesChanged: requestPaint()
    onSecondarySamplesChanged: requestPaint()
    onPositionsChanged: requestPaint()
    onSecondaryInkChanged: requestPaint()
    onInkChanged: requestPaint()
    onGridColorChanged: requestPaint()
    onCeilingChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        const context = getContext("2d")
        context.clearRect(0, 0, width, height)
        context.lineWidth = 1
        context.strokeStyle = gridColor
        context.beginPath()
        for (let i = 0; i <= 4; ++i) {
            const y = Math.min(height - 0.5, 0.5 + i * (height - 1) / 4)
            context.moveTo(0, y)
            context.lineTo(width, y)
        }
        context.stroke()
        drawSeries(context, samples, ink, true)
        drawSeries(context, secondarySamples, secondaryInk, false)
    }

    function drawSeries(context, series, lineColor, area) {
        if (!series.length)
            return
        const step = (width - 1) / 59
        const xAt = index => positions.length === series.length ? (width - 1) * positions[index]
            : width - 1 - (series.length - 1 - index) * step
        const firstX = xAt(0)
        const scale = Math.max(1, ceiling)
        const yAt = value => height - 2 - (height - 4) * Math.min(1, value / scale)
        if (series.length === 1) {
            context.fillStyle = lineColor
            context.fillRect(firstX - 3, yAt(series[0]) - 1, 3, 2)
            return
        }
        context.beginPath()
        context.moveTo(firstX, yAt(series[0]))
        for (let i = 1; i < series.length; ++i)
            context.lineTo(xAt(i), yAt(series[i]))
        if (area) {
            const gradient = context.createLinearGradient(0, 0, 0, height)
            gradient.addColorStop(0, Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.32))
            gradient.addColorStop(1, Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.025))
            context.lineTo(xAt(series.length - 1), height)
            context.lineTo(firstX, height)
            context.closePath()
            context.fillStyle = gradient
            context.fill()
        }

        context.beginPath()
        context.moveTo(firstX, yAt(series[0]))
        for (let i = 1; i < series.length; ++i)
            context.lineTo(xAt(i), yAt(series[i]))
        context.lineWidth = 2
        context.strokeStyle = lineColor
        context.stroke()
    }
}
