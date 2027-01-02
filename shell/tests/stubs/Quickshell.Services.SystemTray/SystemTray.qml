pragma Singleton
import QtQuick

// One real tray app with a menu and submenu, plus the input method's own
// StatusNotifierItem, which the bar hides behind its input-source badge.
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
    id: "Fcitx", title: "Input Method", tooltipTitle: "Unikey", icon: "fcitx-unikey",
    onlyMenu: false, hasMenu: false,
    activate: function() { root.act("fcitx-activate") }, secondaryActivate: function() { root.act("fcitx-secondary") }
  }, {
    id: "sync", done: function() { return root.done }, title: "Sync", tooltipTitle: "Sync: up to date", icon: "", onlyMenu: false, hasMenu: true,
    activate: function() { root.act("activate") }, secondaryActivate: function() { root.act("secondary") },
    menu: { rows: [
      row("Paused", { enabled: false }), row("", { isSeparator: true }), row("Start at login", { buttonType: 1, checkState: 2 }),
      row("Folders", { hasChildren: true, rows: [row("Documents"), row("Pictures")] }), row("Quit Sync")
    ] }
  }]
}
