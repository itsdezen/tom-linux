import QtQuick
import "../ui"
import "../models/CatalogModel.js" as Model

// The change that goes on, or how it ended, below every page of the window.
Rectangle {
  id: root

  required property var shell
  readonly property var catalog: shell.catalog
  readonly property var job: catalog.job
  readonly property bool refused: catalog.refusal !== ""
  readonly property bool failed: refused || !!job && job.phase === "failed"
  readonly property bool running: Model.running(job)
  readonly property real part: running ? Model.fraction(job) : -1
  property bool details: false
  readonly property string output: !refused && failed && job.problem ? job.problem.output || "" : ""

  onJobChanged: if (running) details = false

  visible: refused || catalog.jobShown
  height: visible ? Math.max(words.implicitHeight, buttons.implicitHeight) + 24 : 0
  color: shell.theme.colors.surface

  Rectangle { width: parent.width; height: 1; color: root.shell.theme.colors.border }

  Column {
    id: words
    anchors { left: parent.left; right: buttons.left; top: parent.top; leftMargin: shell.skin.space.xl; rightMargin: 12; topMargin: 12 }
    spacing: 6

    Label {
      objectName: "job-title"
      shell: root.shell
      width: parent.width
      text: root.refused ? shell.i18n.t("shell.catalog.job_cancelled", {}, "Nothing was changed") : root.job ? Model.jobTitle(root.job, shell.i18n.t) : ""
      font.bold: true
      Accessible.role: root.failed ? Accessible.AlertMessage : Accessible.StaticText
    }
    Notice {
      objectName: "job-detail"
      shell: root.shell
      width: parent.width
      problem: root.failed
      text: root.refused ? root.catalog.refusal : root.job ? Model.jobDetail(root.job, shell.i18n.t) : ""
    }
    ProgressBar {
      objectName: "job-progress"
      shell: root.shell
      width: parent.width
      visible: root.running
      value: root.part
      Accessible.name: root.job ? shell.i18n.t("shell.catalog.job_progress", { title: Model.jobTitle(root.job, shell.i18n.t), percent: Math.round(root.part * 100) }, Model.jobTitle(root.job, shell.i18n.t) + (root.part >= 0 ? ", " + Math.round(root.part * 100) + " percent" : "")) : ""
    }
    PageScroller {
      width: parent.width
      height: Math.min(contentHeight, 140)
      visible: root.details && root.output !== ""
      contentHeight: said.implicitHeight
      Label {
        id: said
        objectName: "job-output"
        shell: root.shell
        width: parent.width
        text: root.output
        font.family: shell.theme.typography.mono_family
        elide: Text.ElideNone
        wrapMode: Text.WrapAnywhere
        scaleBy: 0.82
      }
    }
  }

  Row {
    id: buttons
    anchors { right: parent.right; rightMargin: shell.skin.space.xl; top: parent.top; topMargin: 12 }
    spacing: 8
    PanelButton {
      objectName: "job-details"
      shell: root.shell
      visible: root.output !== ""
      label: root.details ? shell.i18n.t("shell.catalog.job_hide_details", {}, "Hide details") : shell.i18n.t("shell.catalog.job_details", {}, "Details")
      onClicked: root.details = !root.details
    }
    PanelButton {
      objectName: "job-retry"
      shell: root.shell
      visible: root.failed && !root.refused || root.refused && !!root.catalog.item
      label: shell.i18n.t("shell.common.try_again", {}, "Try again")
      onClicked: {
        if (root.refused) root.catalog.ask()
        else if (root.job.verb === "apply") root.catalog.repair()
        else {
          if (root.job.kind === "module") root.catalog.showModule(root.job.id)
          else root.catalog.show(root.job.id)
          root.catalog.ask()
        }
      }
    }
    PanelButton {
      objectName: "job-dismiss"
      shell: root.shell
      visible: !root.running
      label: shell.i18n.t("shell.common.dismiss", {}, "Dismiss")
      onClicked: root.catalog.settle()
    }
  }
}
