import QtQuick
import QtQuick.Dialogs

// Loaded on demand: QtQuick.Dialogs is a separate package on some distributions.
FileDialog {
    title: qsTr("Choose a background picture")
    nameFilters: [qsTr("Pictures (*.png *.jpg *.jpeg *.webp *.bmp *.svg)")]
}
