import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

ComboBox {
    id: picker
    readonly property var host: ApplicationWindow.window
    implicitHeight: 36
    topPadding: 0
    bottomPadding: 0
    font.pixelSize: 13
    background: Rectangle {
        implicitWidth: 120
        radius: Math.min(height / 2, picker.host?.look.radius ?? 8)
        color: picker.hovered ? picker.host?.borderColor ?? "gray" : picker.host?.alternateSurface ?? "black"
        border.width: picker.visualFocus ? 2 : picker.host?.look.line ?? 1
        border.color: picker.visualFocus ? picker.host?.accent ?? "white" : picker.host?.panelLine ?? "gray"
    }
}
