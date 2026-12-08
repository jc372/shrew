import QtQuick
import QtQuick.Controls

// A live chart of up to 60 samples. The theme picks how it's drawn; hovering reads a value.
Canvas {
    id: plot

    property var samples: []
    property var secondarySamples: []
    property var positions: []
    property color secondaryInk: "#c5adff"
    property color ink: "#69d8b2"
    property color gridColor: "#253447"
    property real ceiling: 100
    property bool grid: true
    property bool readout: true
    property var format: value => value.toFixed(1)
    readonly property var host: ApplicationWindow.window
    property string style: host && host.look ? host.look.chart : "line"
    property color outline: host && host.ink ? host.ink : "black"

    onSamplesChanged: requestPaint()
    onSecondarySamplesChanged: requestPaint()
    onPositionsChanged: requestPaint()
    onSecondaryInkChanged: requestPaint()
    onInkChanged: requestPaint()
    onGridColorChanged: requestPaint()
    onCeilingChanged: requestPaint()
    onStyleChanged: requestPaint()
    onOutlineChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function xAt(series, index) {
        return positions.length === series.length ? (width - 1) * positions[index]
            : width - 1 - (series.length - 1 - index) * (width - 1) / 59
    }
    function yAt(value) { return height - 2 - (height - 6) * Math.max(0, Math.min(1, value / Math.max(0.001, ceiling))) }
    function tint(color, alpha) { return Qt.rgba(color.r, color.g, color.b, alpha) }

    onPaint: {
        const context = getContext("2d")
        context.clearRect(0, 0, width, height)
        if (grid) {
            context.lineWidth = 1
            context.strokeStyle = tint(gridColor, 0.6)
            context.beginPath()
            for (const step of [0, 0.5, 1]) {
                const y = Math.min(height - 0.5, 0.5 + Math.round(step * (height - 1)))
                context.moveTo(0, y)
                context.lineTo(width, y)
            }
            context.stroke()
        }
        // History at uneven times has no fixed column width, so it's always a line.
        const columns = (style === "blocks" || style === "scan") && !positions.length
        if (columns)
            drawColumns(context, samples, ink)
        else
            drawLine(context, samples, ink, true)
        drawLine(context, secondarySamples, secondaryInk, false)
    }

    function drawColumns(context, series, color) {
        const step = (width - 1) / 59
        const blocks = style === "blocks"
        // Pixel blocks need room, so narrow charts join neighbouring samples by their peak.
        const join = blocks ? Math.max(1, Math.ceil(6 / step)) : 1
        const cell = blocks ? Math.max(5, Math.min(9, height / 10)) : 0
        for (let end = series.length; end > 0; end -= join) {
            const value = Math.max(...series.slice(Math.max(0, end - join), end))
            const right = width - (series.length - end) * step
            const top = yAt(value)
            const breadth = Math.max(1, step * join - (blocks ? 2 : Math.min(2, step * 0.4)))
            if (blocks) {
                const lit = Math.max(1, Math.round((height - top) / cell))
                for (let row = 0; row < lit; ++row) {
                    context.fillStyle = tint(color, row === lit - 1 ? 1 : 0.55)
                    context.fillRect(right - breadth, height - (row + 1) * cell + 1, breadth, cell - 2)
                }
            } else {
                context.fillStyle = tint(color, 0.28)
                context.fillRect(right - breadth, top, breadth, height - top)
                context.fillStyle = color
                context.fillRect(right - breadth, top - 1, breadth, 3)
            }
        }
    }

    // A monotone curve: smooth, and never above or below the real samples.
    function trace(context, series) {
        const n = series.length
        const x = series.map((_, i) => xAt(series, i)), y = series.map(value => yAt(value))
        const slopes = []
        for (let i = 0; i < n - 1; ++i)
            slopes.push((y[i + 1] - y[i]) / Math.max(0.001, x[i + 1] - x[i]))
        const tangent = i => i === 0 ? slopes[0] : i === n - 1 ? slopes[n - 2]
            : slopes[i - 1] * slopes[i] <= 0 ? 0 : 2 * slopes[i - 1] * slopes[i] / (slopes[i - 1] + slopes[i])
        context.moveTo(x[0], y[0])
        for (let i = 0; i < n - 1; ++i) {
            const third = (x[i + 1] - x[i]) / 3
            context.bezierCurveTo(x[i] + third, y[i] + tangent(i) * third,
                x[i + 1] - third, y[i + 1] - tangent(i + 1) * third, x[i + 1], y[i + 1])
        }
    }

    function drawLine(context, series, color, area) {
        if (!series.length)
            return
        const last = series.length - 1
        context.lineJoin = "round"
        context.lineCap = "round"
        if (last > 0) {
            if (area) {
                context.beginPath()
                trace(context, series)
                context.lineTo(xAt(series, last), height)
                context.lineTo(xAt(series, 0), height)
                context.closePath()
                const fill = context.createLinearGradient(0, 0, 0, height)
                const strong = style === "comic" ? 0.85 : style === "soft" ? 0.55 : 0.34
                fill.addColorStop(0, tint(color, strong))
                fill.addColorStop(1, tint(color, style === "comic" ? 0.85 : style === "soft" ? 0.14 : 0.03))
                context.fillStyle = fill
                context.fill()
            }
            const strokes = style === "neon" ? [[9, tint(color, 0.16)], [5, tint(color, 0.3)], [2, color]]
                : style === "comic" ? (area ? [[3, outline]] : [[6, outline], [3, color]]) : [[style === "soft" ? 3 : 2, color]]
            for (const [breadth, shade] of strokes) {
                context.beginPath()
                trace(context, series)
                context.lineWidth = breadth
                context.strokeStyle = shade
                context.stroke()
            }
        }
        // Mark the newest reading.
        context.beginPath()
        context.arc(Math.min(width - 5, xAt(series, last)), Math.max(5, Math.min(height - 5, yAt(series[last]))), 4, 0, Math.PI * 2)
        context.fillStyle = color
        context.fill()
    }

    HoverHandler { id: pointer; enabled: plot.readout && plot.samples.length > 0 }
    readonly property int picked: {
        if (!pointer.hovered || !samples.length)
            return -1
        let best = 0
        for (let i = 1; i < samples.length; ++i)
            if (Math.abs(xAt(samples, i) - pointer.point.position.x) < Math.abs(xAt(samples, best) - pointer.point.position.x))
                best = i
        return best
    }
    Rectangle {
        visible: plot.picked >= 0
        x: plot.picked >= 0 ? plot.xAt(plot.samples, plot.picked) : 0
        width: 1; height: plot.height
        color: plot.outline; opacity: 0.7
    }
    Rectangle {
        visible: plot.picked >= 0
        x: Math.max(0, Math.min(plot.width - width, (plot.picked >= 0 ? plot.xAt(plot.samples, plot.picked) : 0) - width / 2))
        width: tip.implicitWidth + 14; height: tip.implicitHeight + 6; radius: 5
        color: plot.outline
        Text {
            id: tip
            anchors.centerIn: parent
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: plot.host ? plot.host.color : "white"
            textFormat: Text.PlainText
            text: {
                if (plot.picked < 0)
                    return ""
                const other = plot.picked - plot.samples.length + plot.secondarySamples.length
                return plot.format(plot.samples[plot.picked])
                    + (other >= 0 && plot.secondarySamples.length ? "  /  " + plot.format(plot.secondarySamples[other]) : "")
            }
        }
    }
}
