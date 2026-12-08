import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

TextField {
    id: field
    readonly property var host: ApplicationWindow.window
    implicitHeight: 36
    topPadding: 0
    bottomPadding: 0
    leftPadding: 12
    rightPadding: 12
    verticalAlignment: TextInput.AlignVCenter
    font.pixelSize: 13
    color: host?.ink ?? "white"
    // Material floats its placeholder over the border, so draw a plain one.
    property string hint
    Accessible.name: hint
    Label {
        visible: !field.text && !field.preeditText
        x: field.leftPadding
        width: field.width - 2 * x
        anchors.verticalCenter: parent.verticalCenter
        text: field.hint
        elide: Text.ElideRight
        color: field.host?.muted ?? "gray"
        font: field.font
    }
    background: Rectangle {
        radius: Math.min(height / 2, field.host?.look.radius ?? 8)
        color: field.host?.surface ?? "black"
        border.width: field.activeFocus ? 2 : field.host?.look.line ?? 1
        border.color: field.activeFocus ? field.host?.accent ?? "white" : field.host?.panelLine ?? "gray"
    }
}
