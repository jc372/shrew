import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Horizontal bars: one row per entry, label on the left, bar in the middle, reading on the right.
// rows: [{label, fraction (0..1), text, color (optional), note (optional)}]
ColumnLayout {
    id: bars

    property var rows: []
    property color ink: "white"
    property color muted: "gray"
    property color track: "#333"
    property color barColor: "#73d9ac"
    property int labelWidth: 150
    property int valueWidth: 90
    property int barHeight: 10
    // Rows open a per-row menu on click, right-click or long press, with a pointing cursor.
    property bool rowsClickable: false
    signal rowMenuRequested(var row)

    spacing: 6

    Repeater {
        model: bars.rows
        RowLayout {
            id: row
            required property var modelData
            Layout.fillWidth: true
            spacing: 10

            HoverHandler {
                enabled: bars.rowsClickable
                cursorShape: Qt.PointingHandCursor
            }
            TapHandler {
                enabled: bars.rowsClickable
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onTapped: bars.rowMenuRequested(row.modelData)
                onLongPressed: bars.rowMenuRequested(row.modelData)
            }

            Label {
                Layout.preferredWidth: bars.labelWidth
                Layout.maximumWidth: bars.labelWidth
                text: row.modelData.label
                color: bars.ink
                elide: Text.ElideRight
                font.pixelSize: 12
                textFormat: Text.PlainText
                ToolTip.visible: hover.hovered && truncated
                ToolTip.text: row.modelData.label
                HoverHandler { id: hover }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: bars.barHeight
                radius: height / 2
                color: bars.track
                Rectangle {
                    width: Math.max(row.modelData.fraction > 0 ? height : 0,
                                    parent.width * Math.max(0, Math.min(1, row.modelData.fraction || 0)))
                    height: parent.height
                    radius: height / 2
                    color: row.modelData.color || bars.barColor
                }
            }
            Label {
                Layout.preferredWidth: bars.valueWidth
                Layout.maximumWidth: bars.valueWidth
                horizontalAlignment: Text.AlignRight
                text: row.modelData.text
                color: row.modelData.color || bars.muted
                elide: Text.ElideLeft
                font.pixelSize: 12
                textFormat: Text.PlainText
            }
        }
    }
}
