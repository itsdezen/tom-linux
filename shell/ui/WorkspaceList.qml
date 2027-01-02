import QtQuick

// The workspaces as numbers or letters: the current one on a single pill that
// slides between them, those with windows bright, empty ones quiet. Scrolling
// steps through them and the bar's sliding window follows.
Item {
  id: root

  required property var shell
  property bool present: true
  property real inset: 0
  readonly property var entries: shell.workspaces.entries
  readonly property int focusedIndex: {
    for (var i = 0; i < entries.length; i++) if (entries[i].focused) return i
    return -1
  }
  readonly property Item focusedItem: {
    var list = root.entries
    if (root.focusedIndex < 0 || root.focusedIndex >= list.length) return null
    return entriesRepeater.count > root.focusedIndex ? entriesRepeater.itemAt(root.focusedIndex) : null
  }
  readonly property color activeColor: Qt.alpha(shell.theme.colors.foreground, shell.theme.mode === "light" ? 0.10 : 0.16)
  readonly property real pillHeight: Math.max(18, root.height - 6)
  readonly property bool sliding: shell.skin.motion.move && shell.skin.motion.normal > 0
  readonly property int moveDuration: shell.skin.motion.normal

  width: workspaceRow.width
  height: parent ? parent.height : implicitHeight
  implicitWidth: workspaceRow.width
  implicitHeight: root.shell.skin.space.xl

  function step(steps) { shell.workspaces.step(steps) }

  Rectangle {
    id: activePill
    objectName: "workspace-pill"
    visible: root.focusedItem !== null
    x: root.focusedItem ? root.focusedItem.x + 1 : 0
    y: (root.height - height) / 2
    width: root.focusedItem ? Math.max(0, root.focusedItem.width - 2) : 0
    height: root.pillHeight
    radius: root.shell.skin.pill(height)
    color: root.activeColor
    Behavior on x {
      enabled: root.sliding
      NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutCubic }
    }
    Behavior on width {
      enabled: root.sliding
      NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutCubic }
    }
  }

  Row {
    id: workspaceRow
    objectName: "bar-workspaces"
    readonly property var entries: root.entries
    height: root.height
    spacing: root.shell.skin.space.xs

    Repeater {
      id: entriesRepeater
      model: root.entries
      Pressable {
        id: entry
        required property var modelData
        objectName: "workspace-" + modelData.id
        shell: root.shell
        height: root.height
        width: Math.max(Math.ceil(number.implicitWidth) + root.shell.skin.space.s * 2, 22)
        color: "transparent"
        quiet: true
        reach: root.inset
        Accessible.name: shell.i18n.t("shell.bar.workspace", { name: modelData.name }, "Workspace " + modelData.name)
        Accessible.selected: modelData.focused
        onClicked: root.shell.workspaces.activate(modelData.id)
        wheel: true
        onScrolled: function(steps) { root.step(steps) }

        Rectangle {
          objectName: "workspace-used"
          visible: entry.modelData.used && !entry.modelData.focused
          anchors.centerIn: parent
          width: parent.width - 2
          height: root.pillHeight
          radius: root.shell.skin.pill(height)
          color: Qt.alpha(root.shell.theme.colors.foreground, 0.06)
        }
        Label {
          id: number
          shell: root.shell
          anchors.centerIn: parent
          text: entry.modelData.label.toLowerCase()
          font.bold: true
          scaleBy: 0.82
          color: entry.modelData.urgent ? shell.theme.colors.red
            : entry.modelData.used || entry.modelData.focused ? shell.theme.colors.foreground : shell.theme.colors.muted
        }
      }
    }
  }
}
