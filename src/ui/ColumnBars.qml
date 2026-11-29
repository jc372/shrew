import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Vertical bars side by side, e.g. one per CPU core: reading above, label below.
// columns: [{label, fraction (0..1), text, note (optional), color (optional)}]
RowLayout {
    id: chart

    property var columns: []
    property color ink: "white"
    property color muted: "gray"
    property color track: "#333"
    property color barColor: "#73d9ac"
    property int barAreaHeight: 140

    spacing: 6

    Repeater {
        model: chart.columns
        ColumnLayout {
            id: column
            required property var modelData
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            spacing: 3

            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: column.modelData.text
                color: chart.ink
                font.pixelSize: 11
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: chart.barAreaHeight
                radius: 4
                color: chart.track
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: parent.height * Math.max(0, Math.min(1, column.modelData.fraction || 0))
                    radius: 4
                    color: column.modelData.color || chart.barColor
                }
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: column.modelData.label
                color: chart.muted
                font.pixelSize: 11
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Label {
                visible: Boolean(column.modelData.note)
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: column.modelData.note || ""
                color: chart.muted
                font.pixelSize: 10
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }
    }
}
