import QtQuick

// The workspaces as numbers or letters: the current one on a pill, those with
// windows bright, empty ones quiet. Scrolling steps through them and the bar's
// sliding window follows.
Row {
  id: root

  required property var shell
  property real inset: 0
  readonly property var entries: shell.workspaces.entries

  objectName: "bar-workspaces"
  height: parent ? parent.height : implicitHeight

  function step(steps) { shell.workspaces.step(steps) }

  Repeater {
    model: root.entries
    Pressable {
      id: entry
      required property var modelData
      objectName: "workspace-" + modelData.id
      shell: root.shell
      height: root.height
      width: Math.max(number.implicitWidth + 12, 22) + 2
      color: "transparent"
      quiet: true
      reach: root.inset
      Accessible.name: shell.i18n.t("shell.bar.workspace", { name: modelData.name }, "Workspace " + modelData.name)
      Accessible.selected: modelData.focused
      onClicked: root.shell.workspaces.activate(modelData.id)
      wheel: true
      onScrolled: function(steps) { root.step(steps) }

      Rectangle {
        anchors.centerIn: parent
        width: parent.width - 2
        height: parent.height
        radius: root.shell.skin.pill(height)
        color: entry.modelData.focused ? entry.activeColor : entry.modelData.active ? root.shell.theme.colors.border : "transparent"
      }
      Label {
        id: number
        shell: root.shell
        anchors.centerIn: parent
        text: entry.modelData.label
        font.bold: entry.modelData.focused
        color: entry.modelData.urgent ? shell.theme.colors.red
          : entry.modelData.used || entry.modelData.focused ? shell.theme.colors.foreground : shell.theme.colors.muted
      }
    }
  }
}
