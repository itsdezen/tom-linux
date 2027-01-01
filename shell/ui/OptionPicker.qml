import QtQuick
import "../models/OptionModel.js" as Model

// A button with what is chosen, which opens the list over its window.
StatusButton {
  id: root

  property var options: []
  property var value
  // What to say while nothing is chosen.
  property string none: ""
  property string title
  // A sentence above the list.
  property string note: ""
  property string prefix: "option="
  property bool open: false
  readonly property var current: options[Model.place(options, value)] || null

  signal chosen(var value)

  function close() {
    open = false
    forceActiveFocus()
  }

  label: current ? current.label : value !== null && value !== undefined && value !== "" ? String(value) : none
  implicitHeight: shell.skin.space.control
  height: implicitHeight
  padding: shell.skin.space.m
  trailing: "expand"
  idleColor: Qt.alpha(shell.theme.colors.foreground, 0.08)
  activeFocusOnTab: true
  Accessible.name: title + ", " + label
  onClicked: open = true

  Loader {
    active: root.open
    parent: root.Window.contentItem
    anchors.fill: parent
    z: 100
    sourceComponent: Dialog {
      shell: root.shell
      name: "picker"
      title: root.title
      focusCancel: false
      onOutside: Qt.callLater(root.close)
      onCancelled: Qt.callLater(root.close)

      Notice { shell: root.shell; width: parent.width; text: root.note }
      OptionList {
        shell: root.shell
        width: parent.width
        maximumHeight: Math.max(108, Math.min(360, root.Window.height - 280))
        options: root.options
        value: root.value
        prefix: root.prefix
        // Tab would leave the question for what is behind it.
        Keys.onTabPressed: function(event) { event.accepted = true }
        Keys.onBacktabPressed: function(event) { event.accepted = true }
        onChosen: function(value) {
          Qt.callLater(root.close)
          if (value !== root.value) root.chosen(value)
        }
      }
    }
  }
}
