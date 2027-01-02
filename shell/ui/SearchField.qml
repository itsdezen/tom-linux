import QtQuick

// The text field of launchers and search. Up, Down and Enter are passed on, so
// the results can be used without leaving the field.
Rectangle {
  id: root

  required property var shell
  property alias text: input.text
  property string placeholder: "Search"
  property bool grabFocus: true
  // Whether Left and Right are for the results, too.
  property bool sideways: false
  // Whether Tab goes through the results instead of leaving the field.
  property bool tabMoves: false
  // For search and the app grid, where it is the first thing to see: big letters.
  property bool large: false
  // Without a frame it is part of the panel it is on.
  property bool framed: true
  // Whether keyboard focus shows a 1 px ring. The launcher field stays flat.
  property bool focusRing: true

  signal moved(int step)
  signal movedSideways(int step)
  signal accepted()

  onActiveFocusChanged: if (activeFocus && !input.activeFocus) input.forceActiveFocus()
  implicitHeight: Math.max(large ? 56 : 32, input.implicitHeight + shell.skin.space.s * 2)
  // A large field nests inside its panel, keeping the panel's curve inset by
  // the small spacing instead of turning into a capsule of its own.
  radius: large ? Math.min(shell.skin.inner(shell.skin.radius.panel, shell.skin.space.xs), height / 2) : shell.skin.radius.field
  color: framed ? Qt.alpha(shell.theme.colors.foreground, shell.theme.mode === "light" ? 0.06 : 0.08) : "transparent"
  border.width: framed && focusRing && input.activeFocus ? 1 : 0
  border.color: shell.theme.colors.accent

  Glyph {
    id: icon
    anchors { left: parent.left; leftMargin: root.large ? root.shell.skin.space.l : root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
    name: "search"
    size: root.large ? 26 : 16
    color: root.shell.theme.colors.muted
  }

  TextInput {
    id: input
    anchors { left: icon.right; right: parent.right; leftMargin: root.large ? root.shell.skin.space.m : root.shell.skin.space.s; rightMargin: root.large ? root.shell.skin.space.l : root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
    Component.onCompleted: if (root.grabFocus) forceActiveFocus()
    activeFocusOnTab: true
    clip: true
    color: root.shell.theme.colors.foreground
    selectionColor: root.shell.theme.colors.selection
    selectedTextColor: root.shell.theme.colors.selection_foreground
    font.family: root.shell.theme.typography.ui_family
    font.pointSize: root.shell.theme.typography.ui_size * (root.large ? 2 : 1.05)
    Accessible.name: root.placeholder
    Keys.onUpPressed: root.moved(-1)
    Keys.onDownPressed: root.moved(1)
    Keys.onTabPressed: function(event) {
      if (root.tabMoves) root.moved(1)
      event.accepted = root.tabMoves
    }
    Keys.onBacktabPressed: function(event) {
      if (root.tabMoves) root.moved(-1)
      event.accepted = root.tabMoves
    }
    Keys.onLeftPressed: function(event) {
      if (root.sideways) root.movedSideways(-1)
      event.accepted = root.sideways
    }
    Keys.onRightPressed: function(event) {
      if (root.sideways) root.movedSideways(1)
      event.accepted = root.sideways
    }
    onAccepted: root.accepted()

    Label {
      shell: root.shell
      anchors.verticalCenter: parent.verticalCenter
      visible: input.text === ""
      text: root.placeholder
      color: root.shell.theme.colors.muted
      font.pointSize: input.font.pointSize
    }
  }
}
