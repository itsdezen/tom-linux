import QtQuick
import "../ui"
import "../models/CatalogModel.js" as Model

// Lists what installing or removing changes.
Dialog {
  id: root

  readonly property var catalog: shell.catalog
  readonly property var plan: catalog.plan
  readonly property var question: plan && !plan.blocked ? Model.question(plan, catalog.size, shell.i18n.t) : null
  // What a module changes is more than one can guess.
  readonly property bool set: !!plan && plan.kind === "module"
  property bool all: set

  title: question ? question.title : plan || catalog.planError ? shell.i18n.t("shell.catalog.question_cannot", {}, "This cannot be done now") : shell.i18n.t("shell.catalog.question_looking", {}, "Looking at what would change\u2026")
  cancel: question ? shell.i18n.t("shell.common.cancel", {}, "Cancel") : shell.i18n.t("shell.common.close", {}, "Close")
  accept: question ? question.accept : ""
  danger: !!question && question.danger
  onCancelled: catalog.answer(false)
  onAccepted: catalog.answer(true)

  Notice {
    shell: root.shell
    width: parent.width
    problem: true
    text: root.plan && root.plan.blocked ? root.plan.blocked.message : root.catalog.planError
  }
  Column {
    width: parent.width
    spacing: 4
    visible: !!root.question
    Repeater {
      model: root.question ? root.question.points : []
      Label {
        required property string modelData
        shell: root.shell
        width: parent.width
        text: modelData
        wrapMode: Text.Wrap
      }
    }
  }
  PanelButton {
    objectName: "question-packages"
    shell: root.shell
    visible: !!root.question && root.question.packages.length > (root.set ? 0 : 1)
    label: root.set ? (root.all ? shell.i18n.t("shell.catalog.question_hide_list", {}, "Hide the list") : shell.i18n.t("shell.catalog.question_show_everything", {}, "Show everything")) : root.all ? shell.i18n.t("shell.catalog.question_hide_packages", {}, "Hide the packages")
      : shell.i18n.t("shell.catalog.question_show_packages", { count: root.question ? root.question.packages.length : 0 }, "Show all " + (root.question ? root.question.packages.length : 0) + " packages")
    onClicked: root.all = !root.all
  }
  PageScroller {
    width: parent.width
    height: Math.min(contentHeight, 180, root.height - 320)
    visible: root.all && !!root.question
    activeFocusOnTab: true
    Accessible.role: Accessible.StaticText
    Accessible.name: names.text
    contentHeight: names.implicitHeight
    Keys.onUpPressed: contentY = Math.max(contentY - 40, 0)
    Keys.onDownPressed: contentY = Math.max(Math.min(contentY + 40, contentHeight - height), 0)
    Label {
      id: names
      shell: root.shell
      width: parent.width
      text: root.question ? root.question.packages.join("\n") : ""
      color: shell.theme.colors.muted
      elide: Text.ElideNone
      wrapMode: Text.Wrap
      scaleBy: 0.88
    }
  }
}
