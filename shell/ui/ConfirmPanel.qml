import QtQuick

// Asks before an action that cannot be undone.
DialogBody {
  id: root

  readonly property var question: shell.surfaces.question

  objectName: "confirm-panel"
  name: "confirm"
  title: question ? question.title.replace("\u2026", "") : ""
  says: root.question ? root.question.confirm : ""
  accept: title
  danger: true
  onCancelled: shell.actions.answer(false)
  onAccepted: shell.actions.answer(true)

  Label {
    shell: root.shell
    width: parent.width
    text: root.says
    wrapMode: Text.Wrap
    lineHeight: 1.15
  }
}
