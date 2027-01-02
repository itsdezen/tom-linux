import QtQuick

// The menus of the active app in the bar: one with its name, and one for its
// windows. Menus that apps export themselves are not read yet, so these are
// the same for all. While one is open, Left and Right lead to the other.
Row {
  id: root

  required property var shell
  required property var window
  property bool present: true
  // Shows the title of the window instead, with one menu for that window.
  property bool titled: false
  property real inset: 0
  readonly property var windows: shell.windows
  readonly property var active: windows.activeHandle
  readonly property var siblings: windows.activeApp ? windows.forApp(windows.activeApp.id) : []
  readonly property var t: shell.i18n.t

  height: parent ? parent.height : implicitHeight
  spacing: root.shell.skin.space.xs

  function other(popup, step) {
    var next = popup === app ? second : first
    if (!next.visible) return
    popup.close()
    next.popup.toggle(true)
  }

  Entry {
    id: first
    objectName: "bar-app"
    readonly property string title: root.active ? root.active.title || root.windows.activeName : ""
    popup: app
    visible: label !== ""
    bold: !root.titled
    label: !root.titled ? root.windows.activeName || root.t("shell.app_menu.desktop", {}, "Desktop") : title.length > 48 ? title.slice(0, 47) + "\u2026" : title
  }
  Entry {
    id: second
    objectName: "bar-windows"
    popup: windowMenu
    visible: !root.titled && !!root.active
    label: root.t("shell.app_menu.window", {}, "Window")
  }

  PopupMenu {
    id: app
    shell: root.shell
    host: root.window
    target: first
    entries: {
      if (root.titled) return windowMenu.common
      if (!root.active) return [
        { id: "surface", value: "launcher", title: root.t("shell.menu.applications", {}, "Applications"), glyph: "grid" },
        { id: "surface", value: "search", title: root.t("shell.menu.search", {}, "Search"), glyph: "search" },
        { separator: true },
        { id: "settings", title: root.t("shell.menu.settings", {}, "Settings\u2026"), glyph: "settings" }
      ]
      var extra = root.windows.activeApp ? root.shell.apps.actions(root.windows.activeApp.id) : []
      return [
        { id: "new", title: root.t("shell.app_menu.new_window", {}, "New Window"), enabled: !!root.windows.activeApp && !root.windows.activeApp.own },
        { id: "close", title: root.t("shell.app_menu.close_window", {}, "Close Window") }
      ].concat(extra.map(function(action) { return { id: "action", value: action.id, title: action.name } }), [
        { separator: true },
        { id: "hide", title: root.t("shell.app_menu.hide", {}, "Hide") },
        { id: "hide-others", title: root.t("shell.app_menu.hide_others", {}, "Hide Others") },
        { separator: true },
        { id: "quit", title: root.t("shell.app_menu.quit", {}, "Quit") }
      ])
    }
    onWalked: function(step) { root.other(app, step) }
    onChosen: function(entry) {
      switch (entry.id) {
      case "surface": root.shell.surfaces.open(entry.value, root.window.screen); break
      case "settings": root.shell.settings.open(""); break
      case "new": root.shell.apps.launch(root.windows.activeApp.id); break
      case "action": root.shell.apps.launch(root.windows.activeApp.id, entry.value); break
      case "hide": root.windows.hideActive(false); break
      case "hide-others": root.windows.hideActive(true); break
      case "quit": root.windows.quitActive(); break
      default: root.windows.act(entry.id, root.active)
      }
    }
  }
  PopupMenu {
    id: windowMenu
    readonly property var common: [
      { id: "minimize", title: root.t("shell.window.minimize", {}, "Minimize") },
      { id: "maximize", title: root.t("shell.window.maximize", {}, "Maximize") },
      { id: "fullscreen", title: root.t("shell.window.fullscreen", {}, "Full Screen") },
      { id: "float", title: root.t("shell.window.float", {}, "Float Above Tiles") },
      { id: "left-half", title: root.t("shell.window.left_half", {}, "Left Half"), enabled: root.windows.halves(root.active) },
      { id: "right-half", title: root.t("shell.window.right_half", {}, "Right Half"), enabled: root.windows.halves(root.active) }
    ].concat(root.titled ? [{ separator: true }, { id: "close", title: root.t("shell.app_menu.close_window", {}, "Close Window") }] : [])
    shell: root.shell
    host: root.window
    target: second
    entries: common.concat([{ separator: true }, { id: "overview", title: root.t("shell.overview.title", {}, "All Windows") }],
      root.siblings.length > 0 ? [{ separator: true }] : [], root.siblings.map(function(window) {
        return { id: "focus", handle: window.handle, title: window.title || window.name, checked: window.active }
      }))
    onVisibleChanged: if (visible) root.shell.windowActions.refresh()
    onWalked: function(step) { root.other(windowMenu, step) }
    onChosen: function(entry) {
      if (entry.id === "overview") root.shell.surfaces.open("overview", root.window.screen)
      else root.windows.act(entry.id, entry.handle || root.active)
    }
  }

  component Entry: StatusButton {
    required property var popup
    shell: root.shell
    height: root.height
    reach: root.inset
    highlighted: popup.visible
    quiet: true
    onClicked: popup.toggle()
    onVisibleChanged: if (!visible) popup.close()
  }
}
