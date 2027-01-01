import QtQuick
import "../ui"
import "../settings"
import "../models/SettingsModel.js" as Model

// Rows of Settings by key, and what went wrong when one was saved.
Column {
  id: root

  required property var shell
  property var keys: []
  readonly property var settings: shell.settings
  readonly property var items: Model.items(settings.view, settings.pending, settings.lists, shell.i18n.t)

  spacing: shell.theme.geometry.spacing

  Group {
    shell: root.shell
    width: root.width
    Repeater {
      model: root.keys
      SettingRow {
        required property string modelData
        required property int index
        shell: root.shell
        width: root.width
        item: root.items[modelData]
        divided: index > 0
      }
    }
  }
  Notice { shell: root.shell; width: parent.width; problem: true; text: root.settings.error }
}
