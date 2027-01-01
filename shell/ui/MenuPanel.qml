import QtQuick
import "../models/UiStateModel.js" as State

// The system menu from shell.actions.tree.
Menu {
  id: root

  // The submenu being shown, by id, so it stays open when the tree is rebuilt.
  property string group: home
  // Where it starts, and does not go back from.
  property string home: ""
  readonly property var parentItem: shell.actions.tree.find(function(item) { return item.id === root.group }) || null

  objectName: "menu-panel"
  entries: parentItem ? parentItem.children : shell.actions.tree
  title: group !== home && parentItem ? parentItem.title : ""
  onEntered: function(entry) { group = entry.id }
  onWentBack: group = home
  onChosen: function(entry) { shell.actions.run(entry.id) }
  Component.onCompleted: {
    forceActiveFocus()
    shell.actions.refresh()
  }

  StateNotice {
    objectName: "menu-state"
    shell: root.shell
    width: root.width
    state: State.menu(root.entries.length, root.shell.i18n.t)
  }
}
