import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

// What this copy of the desktop widget shows. Add the widget twice for two different sets.
KCM.SimpleKCM {
    id: page
    property var cfg_shown: []
    property alias cfg_mascot: mascot.checked

    readonly property var choices: [
        {key: "cpu", title: qsTr("CPU")}, {key: "memory", title: qsTr("Memory")}, {key: "gpu", title: qsTr("GPU")},
        {key: "temperature", title: qsTr("Hottest sensor")}, {key: "network", title: qsTr("Network")},
        {key: "disk", title: qsTr("Disk activity")}, {key: "battery", title: qsTr("Battery")}]

    Kirigami.FormLayout {
        Repeater {
            model: page.choices
            CheckBox {
                required property var modelData
                required property int index
                Kirigami.FormData.label: index === 0 ? qsTr("Show:") : ""
                text: modelData.title
                checked: page.cfg_shown.indexOf(modelData.key) >= 0
                onToggled: {
                    // Keep the fixed order, whatever order they're ticked in.
                    const keys = page.choices.map(choice => choice.key)
                    const next = page.cfg_shown.filter(key => key !== modelData.key)
                    if (checked)
                        next.push(modelData.key)
                    page.cfg_shown = keys.filter(key => next.indexOf(key) >= 0)
                }
            }
        }
        CheckBox {
            id: mascot
            Kirigami.FormData.label: qsTr("Shrew:")
            text: qsTr("Show the shrew, asleep or running with the CPU")
        }
    }
}
