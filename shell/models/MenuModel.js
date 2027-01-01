// The system menu as data. Both styles draw the same tree, and search lists
// its leaves as actions. A leaf's `run` is one of:
//   { surface: name }   open a shell surface
//   { tom: [args] }     run the tom CLI, so the menu has no private state
//   { settings: page }  open Settings, at its first page if empty
//   { help: target }    open Help at a topic, "manual" or "diagnostics"
//   { catalog: id }     open Install Software, at an app if not empty
//   { modules: id }     open the modules there, at one if not empty
//   { welcome: true }   open the welcome
//   { lock: true }      lock the screen
//   { capture: mode }   a screenshot and the like, see services/Capture.qml
//   { exec: [argv] }    run a system command
// `confirm` holds the question asked first.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function choice(kind, item, active) {
  return {
    id: kind + "." + item.id,
    title: item.name,
    checked: item.id === active,
    keywords: [kind, "appearance"],
    glyph: kind === "theme" && item.mode === "light" ? "sun" : kind === "theme" ? "moon" : "layout",
    run: { tom: [kind, "set", item.id] }
  }
}

// Screenshots and what else can be done with the screen. A program that comes
// with a module leads there while it is missing.
function capture(state, t) {
  var programs = state.programs || []
  function has() { return Array.prototype.every.call(arguments, function(name) { return programs.indexOf(name) >= 0 }) }
  function row(id, title, glyph, keywords, run) {
    return { id: "capture." + id, title: title, glyph: glyph, keywords: ["screenshot", "capture"].concat(keywords), run: run }
  }
  var rows = []
  if (state.recording) {
    rows.push(row("stop", msg(t, "shell.menu.capture_stop", "Stop Recording"), "stop", ["video"], { capture: "stop" }))
  }
  if (has("grim")) rows.push(row("screen", msg(t, "shell.menu.capture_screen", "Whole Screen"), "display", ["picture"], { capture: "screen" }))
  if (has("grim", "slurp")) {
    rows.push(row("region", msg(t, "shell.menu.capture_region", "Part of the Screen"), "crop", ["picture", "area"], { capture: "region" }))
    if (has("wl-copy")) rows.push(row("copy", msg(t, "shell.menu.capture_copy", "Copy Part of the Screen"), "crop", ["picture", "clipboard"], { capture: "copy-region" }))
  }
  if (!state.recording && has("slurp", "wf-recorder")) {
    rows.push(row("record-screen", msg(t, "shell.menu.capture_record_screen", "Record the Screen"), "record", ["video"], { capture: "record-screen" }))
    rows.push(row("record-region", msg(t, "shell.menu.capture_record_region", "Record Part of the Screen"), "record", ["video", "area"], { capture: "record-region" }))
  } else if (!state.recording) {
    rows.push(row("add-recording", msg(t, "shell.menu.capture_add_recording", "Add Screen Recording\u2026"), "store", ["video", "record"], { modules: "screen-recording" }))
  }
  if (has("grim", "slurp", "wl-copy", "tesseract")) {
    rows.push(row("text", msg(t, "shell.menu.capture_text", "Copy Text from the Screen"), "document", ["ocr", "recognize", "read"], { capture: "text" }))
  } else {
    rows.push(row("add-text", msg(t, "shell.menu.capture_add_text", "Add Text Recognition\u2026"), "store", ["ocr", "read"], { modules: "text-recognition" }))
  }
  if (has("hyprpicker", "wl-copy")) rows.push(row("color", msg(t, "shell.menu.capture_color", "Copy a Color"), "palette", ["picker", "pixel", "hex"], { capture: "color" }))
  return rows
}

// Actions that search and shortcuts know, but the menu does not show.
function extra(t) {
  return [
    { id: "clipboard", title: msg(t, "shell.menu.clipboard", "Clipboard History"), glyph: "document", keywords: ["copied", "paste"], run: { surface: "clipboard" } },
    { id: "emoji", title: msg(t, "shell.menu.emoji", "Emoji"), glyph: "keyboard", keywords: ["symbols", "smiley"], run: { surface: "emoji" } },
    { id: "trash.empty", title: msg(t, "shell.menu.empty_trash", "Empty the Trash\u2026"), glyph: "trash", keywords: ["delete", "bin", "files"],
      confirm: msg(t, "shell.menu.empty_trash_confirm", "Empty the Trash? What is in it cannot be brought back."), run: { exec: ["gio", "trash", "--empty"] } }
  ]
}

// state: { styles, themes, style, theme, sessionId, unwelcomed }, where
// `unwelcomed` says that the welcome was left before its end; `capture` is
// { programs, recording }. `t` translates
// catalog keys; without it the menu is English, which the model tests use.
function tree(state, t) {
  var power = [
    { id: "session.lock", title: msg(t, "shell.menu.lock", "Lock"), glyph: "lock", keywords: ["screen", "away"], run: { lock: true } },
    { id: "session.sleep", title: msg(t, "shell.menu.sleep", "Sleep"), glyph: "moon", keywords: ["suspend"], run: { exec: ["systemctl", "suspend"] } },
    { id: "session.restart", title: msg(t, "shell.menu.restart", "Restart\u2026"), glyph: "restart", keywords: ["reboot"],
      confirm: msg(t, "shell.menu.restart_confirm", "Restart this computer? Unsaved work will be lost."), run: { exec: ["systemctl", "reboot"] } },
    { id: "session.shutdown", title: msg(t, "shell.menu.shutdown", "Shut Down\u2026"), glyph: "power", keywords: ["power off"],
      confirm: msg(t, "shell.menu.shutdown_confirm", "Shut down this computer? Unsaved work will be lost."), run: { exec: ["systemctl", "poweroff"] } }
  ]
  if (state.sessionId) {
    power.push({ id: "session.logout", title: msg(t, "shell.menu.logout", "Log Out\u2026"), glyph: "logout", keywords: ["sign out", "exit"],
      confirm: msg(t, "shell.menu.logout_confirm", "Log out? Unsaved work will be lost."), run: { exec: ["loginctl", "terminate-session", state.sessionId] } })
  }
  // Offered here, too, until the welcome is finished or dismissed.
  var start = { id: "welcome.start", title: msg(t, "shell.menu.get_started", "Get Started"), glyph: "tom", keywords: ["tour", "welcome"], run: { welcome: true } }
  return (state.unwelcomed ? [start] : []).concat([
    { id: "apps", title: msg(t, "shell.menu.applications", "Applications"), glyph: "grid", keywords: ["launcher"], run: { surface: "launcher" } },
    { id: "software", title: msg(t, "shell.menu.install_software", "Install Software\u2026"), glyph: "store", keywords: ["catalog", "store", "download", "remove", "uninstall", "programs", "apps", "modules"], run: { catalog: "" } },
    { id: "search", title: msg(t, "shell.menu.search", "Search"), glyph: "search", keywords: ["find"], run: { surface: "search" } },
    { id: "controls", title: msg(t, "shell.menu.action_center", "Action Center"), glyph: "sliders", keywords: ["volume", "wi-fi", "notifications"], run: { surface: "action-center" } },
    { id: "capture", title: msg(t, "shell.menu.capture", "Screenshot"), glyph: "camera", children: capture(state.capture || {}, t) },
    { id: "appearance", title: msg(t, "shell.menu.appearance", "Appearance"), glyph: "moon", keywords: ["light", "dark", "mode"],
      children: [
        { id: "appearance.light", title: msg(t, "shell.menu.appearance_light", "Light"), glyph: "sun", checked: String(state.theme).indexOf("light") >= 0,
          keywords: ["appearance", "light"], run: { tom: ["settings", "set", "appearance.mode", "light"] } },
        { id: "appearance.dark", title: msg(t, "shell.menu.appearance_dark", "Dark"), glyph: "moon", checked: String(state.theme).indexOf("dark") >= 0,
          keywords: ["appearance", "dark"], run: { tom: ["settings", "set", "appearance.mode", "dark"] } }
      ] },
    { id: "settings", title: msg(t, "shell.menu.settings", "Settings\u2026"), glyph: "settings", keywords: ["preferences", "options"], run: { settings: "" } },
    { id: "shortcuts", title: msg(t, "shell.menu.keyboard_shortcuts", "Keyboard Shortcuts"), glyph: "keyboard", keywords: ["cheat sheet", "keys", "help", "bindings"], run: { surface: "shortcuts" } },
    { id: "help", title: msg(t, "shell.menu.help", "Help"), glyph: "help", children: [
      { id: "help", title: msg(t, "shell.menu.help_tom", "Tom Help"), glyph: "help", keywords: ["guide", "support", "how to"], run: { help: "" } },
      { id: "manual", title: msg(t, "shell.menu.user_manual", "User Manual"), glyph: "document", keywords: ["guide", "handbook", "documentation", "help"], run: { help: "manual" } },
      { id: "diagnostics", title: msg(t, "shell.menu.get_help", "Get Help\u2026"), glyph: "info", keywords: ["diagnostics", "report", "support", "problem"], run: { help: "diagnostics" } },
      { id: "welcome", title: msg(t, "shell.menu.welcome", "Welcome to Tom"), glyph: "tom", keywords: ["tour", "get started", "first steps"], run: { welcome: true } }
    ] },
    { id: "session", title: msg(t, "shell.menu.session", "Session"), glyph: "power", children: power }
  ]).filter(function(item) { return !item.children || item.children.length > 0 })
}

function leaves(items) {
  return items.reduce(function(found, item) {
    return found.concat(item.children ? leaves(item.children) : [item])
  }, [])
}

function find(items, id) {
  var all = leaves(items)
  for (var i = 0; i < all.length; i++) if (all[i].id === id) return all[i]
  return null
}

if (typeof module !== "undefined") {
  module.exports = { tree: tree, extra: extra, leaves: leaves, find: find }
}
