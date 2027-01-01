import QtQuick
import "../ui"

// Lists exactly what a page reset changes.
Dialog {
  id: root

  readonly property var question: shell.settings.question || ({ title: "", rows: [] })

  name: "reset"
  title: shell.i18n.t("shell.settings.reset_page_confirm", { page: root.question.title }, "Reset " + root.question.title + "?")
  accept: shell.i18n.t("shell.settings.reset", {}, "Reset")
  danger: true
  onCancelled: shell.settings.answer(false)
  onAccepted: shell.settings.answer(true)

  Column {
    width: parent.width
    Repeater {
      model: root.question.rows
      Label {
        required property var modelData
        shell: root.shell
        width: parent.width
        text: modelData.title + ": " + modelData.from + " \u2192 " + modelData.to
      }
    }
  }
  Notice {
    shell: root.shell
    width: parent.width
    text: shell.i18n.t("shell.settings.reset_backup", {}, "A dated backup of each file is kept next to it.")
  }
}
