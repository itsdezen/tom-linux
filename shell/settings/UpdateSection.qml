import QtQuick
import "../ui"
import "../models/SystemModel.js" as Model
import "../models/UiStateModel.js" as State

// What the last check found, what installing it would do, and the snapshots.
Column {
  id: root

  required property var shell
  readonly property var updates: shell.updates
  readonly property var status: updates.data
  readonly property var packages: status ? status.packages : []
  readonly property var state: State.updates(root.updates, root.shell.i18n.t)
  readonly property int few: 8
  property bool all: false

  spacing: shell.theme.geometry.spacing * 2

  StateNotice { objectName: "updates-state"; shell: root.shell; width: root.width; state: root.state }

  Group {
    shell: root.shell
    width: root.width
    visible: !!root.status
    Fact {
      shell: root.shell
      width: parent.width
      title: Model.headline(root.status, root.updates.checking, root.shell.i18n.t)
      detail: root.updates.error || Model.problemText(root.status, root.updates.now, root.shell.i18n.t) || Model.checkedText(root.status, root.updates.now, root.shell.i18n.t)
      detailColor: root.updates.error || root.status && root.status.problem ? shell.theme.colors.red : shell.theme.colors.muted
      action: root.status && !root.updates.checking ? root.shell.i18n.t("shell.settings.updates_check_now", {}, "Check now") : ""
      onActed: root.updates.check()
    }
    Repeater {
      model: root.all ? root.packages : root.packages.slice(0, root.few)
      Fact {
        required property var modelData
        shell: root.shell
        width: root.width
        divided: true
        title: modelData.name
        value: modelData.from + " \u2192 " + modelData.to + (modelData.held ? root.shell.i18n.t("shell.settings.updates_held_back", {}, ", held back") : "")
      }
    }
    Fact {
      shell: root.shell
      width: parent.width
      visible: root.packages.length > root.few && !root.all
      height: visible ? implicitHeight : 0
      divided: true
      title: root.shell.i18n.t("shell.settings.updates_more", { count: root.packages.length - root.few }, (root.packages.length - root.few) + " more")
      action: root.shell.i18n.t("shell.settings.updates_show_all", {}, "Show all")
      onActed: root.all = true
    }
  }

  Titled {
    title: root.shell.i18n.t("shell.settings.updates_installing", {}, "Installing them would")
    visible: !!root.status && root.status.plan.length > 0
    Repeater {
      model: root.status ? root.status.plan : []
      Fact {
        required property string modelData
        required property int index
        shell: root.shell
        width: root.width
        divided: index > 0
        title: ""
        detail: (index + 1) + ". " + modelData
        detailColor: shell.theme.colors.foreground
      }
    }
  }

  Titled {
    title: root.shell.i18n.t("shell.settings.updates_snapshots", {}, "Snapshots")
    visible: !!root.status
    Fact {
      readonly property var snapshots: root.status ? root.status.snapshots : ({ list: [] })
      shell: root.shell
      width: parent.width
      visible: snapshots.list.length === 0
      height: visible ? implicitHeight : 0
      title: root.shell.i18n.t("shell.settings.updates_none_snapshots", {}, "None to show")
      detail: snapshots.reason || root.shell.i18n.t("shell.settings.updates_none_snapshots_detail", {}, "None has been taken so far.")
    }
    Repeater {
      model: root.status ? root.status.snapshots.list : []
      Fact {
        required property var modelData
        required property int index
        readonly property var preview: root.updates.preview && root.updates.preview.number === modelData.number ? root.updates.preview : null
        shell: root.shell
        width: root.width
        divided: index > 0
        title: Model.snapshotTitle(modelData, root.shell.i18n.t)
        detail: modelData.date + (preview ? "\n" + (preview.text || root.shell.i18n.t("shell.settings.updates_comparing", {}, "Comparing\u2026")) : "")
        action: preview ? root.shell.i18n.t("shell.settings.updates_hide", {}, "Hide") : root.shell.i18n.t("shell.settings.updates_compare", {}, "Compare")
        onActed: root.updates.compare(modelData.number)
      }
    }
  }

  Titled {
    title: "Tom"
    visible: !!root.status
    Fact {
      shell: root.shell
      width: parent.width
      title: root.shell.i18n.t("shell.settings.updates_runs_from", {}, "Runs from")
      value: root.status ? Model.sourceText(root.status, root.shell.i18n.t) : ""
    }
  }

  component Titled: Column {
    property string title
    default property alias rows: group.rows
    width: root.width
    spacing: root.shell.skin.space.s
    Heading { shell: root.shell; text: parent.title }
    Group { id: group; shell: root.shell; width: parent.width }
  }
}
