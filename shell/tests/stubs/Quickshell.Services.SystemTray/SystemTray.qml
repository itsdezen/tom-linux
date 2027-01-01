pragma Singleton
import QtQuick

// One app with a menu that has a submenu. `done` collects what was asked of it.
QtObject {
  id: root
  property var done: []
  function act(what) { done = done.concat([what]) }
  function row(text, more) {
    return Object.assign({ text: text, isSeparator: false, enabled: true, buttonType: 0, checkState: 0, hasChildren: false,
      triggered: function() { root.act(text) } }, more || {})
  }
  readonly property var items: ({ values: rows })
  readonly property var rows: [{
    id: "sync", done: function() { return root.done }, title: "Sync", tooltipTitle: "Sync: up to date", icon: "", onlyMenu: false, hasMenu: true,
    activate: function() { root.act("activate") }, secondaryActivate: function() { root.act("secondary") },
    menu: { rows: [
      row("Paused", { enabled: false }), row("", { isSeparator: true }), row("Start at login", { buttonType: 1, checkState: 2 }),
      row("Folders", { hasChildren: true, rows: [row("Documents"), row("Pictures")] }), row("Quit Sync")
    ] }
  }]
}
