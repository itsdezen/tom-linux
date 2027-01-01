import QtQuick
import "../models/OptionModel.js" as Model

// A compact popup button with the current choice. The list opens over its
// window, with search and a checkmark on the chosen row.
StatusButton {
  id: root

  property var options: []
  property var value
  property string none: ""
  property string title
  property string note: ""
  property string prefix: "option="
  property bool open: false
  readonly property var current: options[Model.place(options, value)] || null
  // Wide enough for the longest choice, so the button does not jump when the
  // choice changes or the theme switches between light and dark labels.
  property real natural: 0
  function updateNatural() {
    var widest = 0
    for (var i = 0; i < options.length; i++) {
      var option = options[i] || {}
      measure.text = String(option.label !== undefined && option.label !== null ? option.label : option.value !== undefined ? option.value : "")
      widest = Math.max(widest, Math.min(measure.advanceWidth, longest))
    }
    natural = Math.ceil(widest) + 12 + shell.skin.space.xs + shell.skin.space.hair + padding * 2
  }
  onOptionsChanged: Qt.callLater(updateNatural)
  onLongestChanged: Qt.callLater(updateNatural)
  Component.onCompleted: updateNatural()

  signal chosen(var value)

  function close() {
    open = false
    forceActiveFocus()
  }

  label: current ? current.label : value !== null && value !== undefined && value !== "" ? String(value) : none
  implicitHeight: 28
  height: implicitHeight
  padding: shell.skin.space.m
  trailing: "forward"
  trailingRotation: 90
  idleColor: Qt.alpha(shell.theme.colors.foreground, 0.07)
  tint: shell.theme.colors.foreground
  activeFocusOnTab: true
  Accessible.name: title + ", " + label
  onClicked: open = true

  TextMetrics {
    id: measure
    font.family: root.shell.theme.typography.ui_family
    font.pointSize: root.shell.theme.typography.ui_size
  }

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
        maximumHeight: Math.max(108, Math.min(380, root.Window.height - 260))
        options: root.options
        value: root.value
        prefix: root.prefix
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
