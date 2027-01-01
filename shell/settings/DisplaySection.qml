import QtQuick
import "../ui"
import "../models/DisplayModel.js" as Model

// The displays that are connected, each with its size and refresh rate.
Column {
  id: root

  required property var shell
  readonly property var displays: shell.displays

  spacing: shell.skin.space.xl
  Component.onCompleted: displays.look()

  Notice {
    objectName: "display-problem"
    shell: root.shell
    width: parent.width
    problem: root.displays.problem !== ""
    text: root.displays.problem || (root.displays.known && root.displays.list.length === 0
      ? shell.i18n.t("shell.displays.none", {}, "The displays cannot be read here. They can be changed in a running session.") : "")
  }

  Repeater {
    model: root.displays.list
    Column {
      id: display
      required property var modelData
      width: root.width
      spacing: root.shell.skin.space.s

      Heading {
        shell: root.shell
        width: parent.width
        text: display.modelData.builtin ? shell.i18n.t("shell.displays.builtin", {}, "Built-in display") : display.modelData.title
      }
      Group {
        shell: root.shell
        width: parent.width
        Row {
          title: shell.i18n.t("shell.displays.size", {}, "Resolution")
          note: display.modelData.own_rule ? shell.i18n.t("shell.displays.own_rule", {}, "Your own ~/.config/hypr/monitors.lua has rules, which win over a choice here.")
            : shell.i18n.t("shell.displays.now", { size: Model.size(display.modelData.current.width / display.modelData.current.scale, display.modelData.current.height / display.modelData.current.scale), pixels: Model.size(display.modelData.current.width, display.modelData.current.height) },
              "Looks like " + Model.size(display.modelData.current.width / display.modelData.current.scale, display.modelData.current.height / display.modelData.current.scale) + ", with " + Model.size(display.modelData.current.width, display.modelData.current.height) + " pixels.")
          OptionPicker {
            objectName: "display-size-" + display.modelData.name
            shell: root.shell
            enabled: !root.displays.busy && !display.modelData.own_rule
            title: shell.i18n.t("shell.displays.size", {}, "Resolution")
            note: shell.i18n.t("shell.displays.size_note", {}, "Smaller numbers make everything larger. At full resolution the picture stays sharp.")
            options: Model.sizes(display.modelData, shell.i18n.t)
            value: Model.value(display.modelData)
            prefix: "display-size="
            onChosen: function(value) { root.displays.choose(display.modelData.name, value) }
          }
        }
        Row {
          visible: display.modelData.rates.length > 1
          divided: true
          title: shell.i18n.t("shell.displays.rate", {}, "Refresh rate")
          OptionPicker {
            objectName: "display-rate-" + display.modelData.name
            shell: root.shell
            enabled: !root.displays.busy && !display.modelData.own_rule
            title: shell.i18n.t("shell.displays.rate", {}, "Refresh rate")
            options: Model.rates(display.modelData)
            value: Model.currentRate(display.modelData)
            prefix: "display-rate="
            onChosen: function(value) { root.displays.chooseRate(display.modelData.name, value) }
          }
        }
      }
    }
  }

  Loader {
    active: root.displays.question !== null
    parent: root.Window.contentItem
    anchors.fill: parent
    z: 110
    sourceComponent: Dialog {
      shell: root.shell
      name: "display-question"
      title: shell.i18n.t("shell.displays.keep_title", {}, "Keep this resolution?")
      cancel: shell.i18n.t("shell.displays.revert", {}, "Go back")
      accept: shell.i18n.t("shell.displays.keep", {}, "Keep")
      onCancelled: root.displays.revert()
      onAccepted: root.displays.keep()
      Notice {
        shell: root.shell
        width: parent.width
        text: root.displays.question ? shell.i18n.t("shell.displays.keep_note", { seconds: root.displays.question.left },
          "Without an answer the one from before is back in " + root.displays.question.left + " seconds.") : ""
      }
    }
  }

  component Row: Item {
    id: row
    property string title
    property string note
    property bool divided: false
    default property alias control: holder.data
    width: parent ? parent.width : 0
    implicitHeight: visible ? Math.max(words.implicitHeight, root.shell.skin.space.control) + root.shell.skin.space.m * 2 : 0
    height: implicitHeight

    Rectangle {
      visible: row.divided
      x: root.shell.skin.space.l
      width: parent.width - root.shell.skin.space.l * 2
      height: 1
      color: root.shell.theme.colors.border
    }
    Column {
      id: words
      anchors { left: parent.left; leftMargin: root.shell.skin.space.l; right: holder.left; rightMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
      Label { shell: root.shell; width: parent.width; text: row.title }
      Label { shell: root.shell; width: parent.width; visible: text !== ""; text: row.note; color: shell.theme.colors.muted; wrapMode: Text.Wrap; scaleBy: 0.88 }
    }
    Item {
      id: holder
      anchors { right: parent.right; rightMargin: root.shell.skin.space.l; verticalCenter: parent.verticalCenter }
      width: childrenRect.width
      height: root.shell.skin.space.control
    }
  }
}
