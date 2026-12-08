import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

Button {
    id: button
    readonly property var host: ApplicationWindow.window
    property bool selected: false
    implicitHeight: 36
    topInset: 0
    bottomInset: 0
    topPadding: 0
    bottomPadding: 0
    leftPadding: 14
    rightPadding: 14
    opacity: enabled ? 1 : 0.5
    font.pixelSize: 13
    contentItem: Label {
        text: button.text
        font: button.font
        color: button.selected ? button.host?.surface ?? "black" : button.host?.ink ?? "white"
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        textFormat: Text.PlainText
    }
    background: Rectangle {
        radius: Math.min(height / 2, button.host?.look.radius ?? 8)
        color: button.selected ? button.host?.accent ?? "white"
            : button.hovered || button.down ? button.host?.borderColor ?? "gray" : button.host?.alternateSurface ?? "black"
        border.width: button.visualFocus ? 2 : button.host?.look.line ?? 1
        border.color: button.visualFocus ? button.host?.accent ?? "white" : button.host?.panelLine ?? "gray"
    }
}
