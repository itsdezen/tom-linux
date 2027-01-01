import QtQuick
import "../models/StatusModel.js" as Status

// A slider with a button in front of it that switches the same thing on or off,
// and the value behind it.
Row {
  id: root

  required property var shell
  property string glyph
  property string title
  // What the button does; without it the glyph is only a picture.
  property string toggleName: ""
  property bool off: false
  property real value: 0

  signal toggled()
  signal requested(real value)

  spacing: shell.theme.geometry.spacing

  StatusButton {
    id: button
    shell: root.shell
    anchors.verticalCenter: parent.verticalCenter
    width: shell.skin.space.control
    height: shell.skin.space.control
    enabled: root.toggleName !== ""
    activeFocusOnTab: true
    glyph: root.glyph
    tint: root.off ? shell.theme.colors.muted : shell.theme.colors.foreground
    Accessible.name: root.toggleName || root.title
    onClicked: root.toggled()
  }
  Slider {
    shell: root.shell
    width: root.width - button.width - number.width - root.spacing * 2
    anchors.verticalCenter: parent.verticalCenter
    opacity: root.off ? 0.5 : 1
    value: root.value
    Accessible.name: root.title
    // Left and Right move the slider, so its button is hard to get to.
    Keys.onSpacePressed: if (root.toggleName !== "") root.toggled()
    onRequested: function(value) { root.requested(value) }
  }
  Label {
    id: number
    shell: root.shell
    anchors.verticalCenter: parent.verticalCenter
    width: 40
    horizontalAlignment: Text.AlignRight
    text: Status.percent(root.value) + "%"
    color: shell.theme.colors.muted
    scaleBy: 0.85
  }
}
