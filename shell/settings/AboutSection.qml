import QtQuick
import "../ui"
import "../models/MessageModel.js" as Message
import "../models/SystemModel.js" as Model
import "../models/UiStateModel.js" as State

// The facts of SystemInfo in groups. What is not known has no row.
Column {
  id: root

  required property var shell
  readonly property var system: shell.system
  readonly property var groups: system.data ? Model.about(system.data, shell.theme.name, shell.i18n.t) : []
  readonly property var hints: system.data ? system.data.hints : []
  readonly property var state: State.about(root.system, shell.i18n.t)

  spacing: shell.theme.geometry.spacing * 2

  StateNotice { objectName: "about-state"; shell: root.shell; width: parent.width; state: root.state }

  Repeater {
    model: root.groups
    Column {
      id: section
      required property var modelData
      width: root.width
      spacing: root.shell.skin.space.s
      Heading { shell: root.shell; text: section.modelData.title }
      Group {
        shell: root.shell
        width: parent.width
        Repeater {
          model: section.modelData.rows
          Fact {
            required property var modelData
            required property int index
            shell: root.shell
            width: section.width
            divided: index > 0
            title: modelData.title
            value: modelData.detail
          }
        }
      }
    }
  }

  Group {
    shell: root.shell
    width: root.width
    visible: !!root.system.data
    Repeater {
      model: root.hints
      Fact {
        required property string modelData
        shell: root.shell
        width: root.width
        title: root.shell.i18n.t("shell.settings.about_hardware_attention", {}, "Hardware that needs attention")
        detail: Message.hint(modelData, root.shell.i18n.t)
      }
    }
    Fact {
      shell: root.shell
      width: parent.width
      divided: root.hints.length > 0
      title: root.shell.i18n.t("shell.settings.about_request_title", {}, "For a request for help")
      detail: root.shell.i18n.t("shell.settings.about_request_detail", {}, "The facts on this page as text.")
      action: root.shell.i18n.t("shell.settings.about_copy_report", {}, "Copy report")
      onActed: root.system.copyReport()
    }
  }
}
