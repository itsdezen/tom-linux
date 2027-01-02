#!/bin/bash
# S0 (settings models) — registry use, search, page contents and change queue.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

command -v node >/dev/null || { skip "settings models" "node not found"; exit 0; }

TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "settings models"
const assert = require("assert/strict")
const { readFileSync } = require("fs")
const model = name => require(`${process.env.TOM_ROOT}/shell/models/${name}.js`)
const Settings = model("SettingsModel"), Search = model("SearchModel"), App = model("AppModel")
const Menu = model("MenuModel"), State = model("StateModel"), { GLYPHS } = model("Glyphs")
const registry = Settings.parse(readFileSync(`${process.env.TOM_ROOT}/shell/settings/registry.json`, "utf8"))

// --- registry ----------------------------------------------------------------
for (const page of registry.pages) {
  assert.ok(GLYPHS[page.glyph], `glyph ${page.glyph}`)
  assert.ok(page.group, `${page.id} has a sidebar group`)
  for (const key of page.advanced_keys || []) assert.ok(registry.settings.some(s => s.key === key && s.page === page.id), `${page.id}: advanced ${key}`)
}
assert.ok(registry.pages.findIndex(p => p.id === "appearance") === 0, "Appearance stays first")
assert.equal(registry.pages.findIndex(p => p.id === "shortcuts"), registry.pages.findIndex(p => p.id === "keyboard") + 1, "Shortcuts follows Keyboard")
// Pages with a section of their own in StatusSection.qml.
const statusPages = ["sound"]
for (const page of registry.pages) {
  assert.ok(registry.settings.some(s => s.page === page.id) || page.links || statusPages.includes(page.id), `${page.id} is not empty`)
  for (const link of page.links || []) if (link.page) assert.ok(Settings.resolve(registry, link.page), link.page)
}
assert.equal(Settings.parse("{oops"), null)
assert.equal(Settings.parse("[]"), null)

// --- deep links --------------------------------------------------------------
assert.deepEqual(Settings.resolve(registry, ""), { page: "appearance", key: "" })
assert.deepEqual(Settings.resolve(registry, "display"), { page: "displays", key: "" })
assert.deepEqual(Settings.resolve(registry, "dock.autohide"), { page: "appearance", key: "dock.autohide" })
assert.equal(Settings.resolve(registry, "constructor"), null)

// --- search ------------------------------------------------------------------
const search = query => Settings.search(registry, query, Search.rank, App.fold)
assert.deepEqual(search(" ").map(row => row.page), registry.pages.map(page => page.id), "no query lists the pages")
assert.deepEqual(search("wi-fi")[0], { page: "network", key: "", title: "Network", detail: "", glyph: "wifi" })
assert.ok(search("dark mode").some(row => row.key === "appearance.mode"))
assert.ok(search("natural").filter(row => row.key.endsWith("natural-scroll")).length === 2)
assert.deepEqual(search("zzz"), [])
const actions = Settings.actions(registry)
assert.equal(new Set(actions.map(action => action.id)).size, registry.pages.length)
assert.equal(Search.results("tap to click", [], actions, App.fold, 8)[0].id, "settings.mouse", "settings lead to their page")
const tree = Menu.tree({ styles: [], themes: [], style: "", theme: "", sessionId: "" })
assert.deepEqual(Menu.find(tree, "settings").run, { settings: "" })

// --- page contents -----------------------------------------------------------
const setting = (key, extra) => ({ ...registry.settings.find(s => s.key === key), revision: "r1", file: "/h/.config/tom/f", ...extra })
const data = {
  pages: registry.pages,
  settings: [
    setting("appearance.theme", { value: "mine", source: "config", resettable: true, default: "tom-dark" }),
    setting("appearance.accent", { value: "#000000", source: "config", resettable: true, default: "auto" }),
    setting("keyboard.layout", { value: "us,vn", source: "config", resettable: true, default: null }),
    setting("keyboard.repeat-rate", { value: 25, source: "default", default: 25 }),
    setting("dock.autohide", { value: false, error: "bad", source: "config", resettable: true, default: false })
  ],
  files: [{ path: "/h/.config/tom/f", exists: true, revision: "r1" }, { path: "/usr/t.json", exists: true, read_only: true }]
}
assert.deepEqual(Settings.sections(data, "keyboard"), [
  { title: "Layout", keys: ["keyboard.layout"] }, { title: "Key repeat", keys: ["keyboard.repeat-rate"] }])
const lists = { themes: [{ id: "tom-dark", name: "Tom Dark" }], styles: [] }
let items = Settings.items(data, {}, lists)
assert.deepEqual(items["appearance.theme"].options, [{ value: null, label: "The default theme" }, { value: "tom-dark", label: "Tom Dark" }, { value: "mine", label: "mine" }],
  "the current value is always among the choices")
assert.equal(items["keyboard.layout"].options.at(-1).value, "us,vn")
assert.deepEqual([items["keyboard.repeat-rate"].control, items["keyboard.repeat-rate"].text], ["slider", "25 per second"])
assert.equal(items["dock.autohide"].error, "bad")
items = Settings.items(data, { "keyboard.repeat-rate": 40, "dock.autohide": false }, lists)
assert.deepEqual([items["keyboard.repeat-rate"].value, items["dock.autohide"].value, items["dock.autohide"].error], [40, false, ""],
  "a change shows before it is saved")
assert.equal(Settings.items(registry, {}, lists)["keyboard.layout"].value, null, "the registry alone can be drawn")
const terminalData = { pages: registry.pages, settings: [setting("apps.terminal", { value: "test-term" })], files: [] }
const terminals = [{ id: "foot", name: "Foot" }, { id: "test-term", name: "Test Term" }]
const terminalItems = Settings.items(terminalData, {}, { terminals })
assert.equal(terminalItems["apps.terminal"].control, "picker", "the default terminal is a popup chooser")
assert.deepEqual(terminalItems["apps.terminal"].options, [{ value: "foot", label: "Foot" }, { value: "test-term", label: "Test Term" }],
  "installed terminals are shown by their friendly names")
const customTerminal = Settings.items({ pages: registry.pages, settings: [setting("apps.terminal", { value: "/opt/term" })], files: [] }, {}, { terminals })
assert.deepEqual(customTerminal["apps.terminal"].options, [{ value: "foot", label: "Foot" }, { value: "test-term", label: "Test Term" }, { value: "/opt/term", label: "/opt/term" }],
  "a terminal written by hand stays visible")
const audioItems = Settings.items({ pages: registry.pages, settings: [setting("apps.audio", { value: null })], files: [] }, {},
  { audio: [{ id: "vlc.desktop", name: "VLC" }] })
assert.equal(audioItems["apps.audio"].control, "picker", "file associations are popup choosers")
assert.deepEqual(audioItems["apps.audio"].options,
  [{ value: null, label: "System default" }, { value: "vlc.desktop", label: "VLC" }],
  "a default app chooser can go back to the system default")
const defaultEntries = [
  { id: "firefox", name: "Firefox", categories: ["Network", "WebBrowser"], mimeTypes: ["text/html"] },
  { id: "org.gnome.TextEditor", name: "Text Editor", categories: ["TextEditor"], mimeTypes: ["text/plain"] },
  { id: "org.gnome.Nautilus", name: "Files", categories: ["FileManager"], mimeTypes: ["inode/directory"] },
  { id: "org.gnome.Loupe", name: "Image Viewer", categories: ["Graphics", "Viewer"], mimeTypes: ["image/png"] },
  { id: "org.gnome.Papers", name: "Document Viewer", categories: ["Office"], mimeTypes: ["application/pdf"] },
  { id: "org.gnome.FileRoller", name: "Archive Manager", categories: ["Archiving"], mimeTypes: ["application/zip"] },
  { id: "vlc", name: "VLC", categories: ["AudioVideo", "Player"], mimeTypes: ["audio/mpeg", "video/mp4"] },
  { id: "ghost", name: "Ghost", categories: ["WebBrowser"], mimeTypes: ["text/html"], noDisplay: true }
]
const defaultScan = App.parseScan("firefox\norg.gnome.TextEditor\norg.gnome.Nautilus\norg.gnome.Loupe\norg.gnome.Papers\norg.gnome.FileRoller\nvlc\n")
assert.equal(App.desktopId("firefox"), "firefox.desktop")
assert.equal(App.desktopId("firefox.desktop"), "firefox.desktop")
assert.deepEqual(App.browsers(defaultEntries, defaultScan),
  [{ id: "firefox.desktop", name: "Firefox" }],
  "installed browsers use friendly names and real desktop ids")
assert.deepEqual(App.browsers(defaultEntries, App.parseScan("firefox\n")),
  [{ id: "firefox.desktop", name: "Firefox" }], "only installed browsers are offered")
assert.deepEqual(App.editors(defaultEntries, defaultScan), [{ id: "org.gnome.TextEditor.desktop", name: "Text Editor" }])
assert.deepEqual(App.fileManagers(defaultEntries, defaultScan), [{ id: "org.gnome.Nautilus.desktop", name: "Files" }])
assert.deepEqual(App.images(defaultEntries, defaultScan), [{ id: "org.gnome.Loupe.desktop", name: "Image Viewer" }])
assert.deepEqual(App.documents(defaultEntries, defaultScan), [{ id: "org.gnome.Papers.desktop", name: "Document Viewer" }])
assert.deepEqual(App.archives(defaultEntries, defaultScan), [{ id: "org.gnome.FileRoller.desktop", name: "Archive Manager" }])
assert.deepEqual(App.audio(defaultEntries, defaultScan), [{ id: "vlc.desktop", name: "VLC" }])
assert.deepEqual(App.video(defaultEntries, defaultScan), [{ id: "vlc.desktop", name: "VLC" }])
assert.deepEqual(App.browsers(defaultEntries, null), [], "nothing is offered before the scan ends")
assert.equal(App.browsers(defaultEntries, defaultScan).some(item => item.id === "ghost.desktop"), false,
  "hidden entries are not offered")
assert.deepEqual(Settings.files(data, "keyboard"), [{ path: "/h/.config/tom/f", exists: true }])
assert.equal(Settings.tilde("/h/.config/x", "/h"), "~/.config/x")
assert.equal(Settings.tilde("/home2/x", "/home"), "/home2/x")

// --- sliders -----------------------------------------------------------------
assert.equal(Settings.fraction(0, -1, 1), 0.5)
assert.equal(Settings.fromFraction(0.65, -1, 1, 0.1), 0.3, "no binary noise")
assert.equal(Settings.fromFraction(1, 24, 96, 4), 96)
// The arrow keys move 5 percent, which must always reach another step.
for (const s of registry.settings.filter(s => s.step)) {
  for (let v = s.min; v < s.max; v = Settings.fromFraction(Math.min(Settings.fraction(v, s.min, s.max) + 0.05, 1), s.min, s.max, s.step)) {
    const next = Settings.fromFraction(Math.min(Settings.fraction(v, s.min, s.max) + 0.05, 1), s.min, s.max, s.step)
    assert.ok(next > v, `${s.key} is stuck at ${v}`)
  }
}

// --- changes -----------------------------------------------------------------
let queue = []
for (const change of [{ key: "a", value: 1 }, { key: "b", value: 2 }, { key: "a", value: 3 }, { apply: true }]) queue = Settings.enqueue(queue, change)
assert.deepEqual(queue, [{ key: "b", value: 2 }, { key: "a", value: 3 }, { apply: true }])
assert.deepEqual(Settings.pendingValues(queue), { b: 2, a: 3 })
assert.deepEqual(Settings.command({ key: "keyboard.layout", value: "de" }, data),
  ["settings", "set", "--if-revision", "r1", "keyboard.layout", "de"])
assert.deepEqual(Settings.command({ key: "dock.autohide", value: true }, data).slice(-2), ["dock.autohide", "true"])
assert.deepEqual(Settings.command({ key: "dock.autohide" }, data), ["settings", "reset", "--if-revision", "r1", "dock.autohide"])
assert.deepEqual(Settings.command({ page: "keyboard" }, data), ["settings", "reset", "--yes", "--page", "keyboard"])

const reading = (...files) => ({ files: files.map(([path, revision]) => ({ path, revision })) })
assert.deepEqual(Settings.changedFiles(null, reading(["/a", "1"])), [])
assert.deepEqual(Settings.changedFiles(reading(["/a", "1"], ["/b", "1"]), reading(["/a", "1"], ["/b", "2"], ["/c", "1"])), ["/b"])
assert.equal(Settings.reloadNotice(["/x/shell.json"], false), "shell.json changed on disk \u2014 reloaded.")
assert.match(Settings.reloadNotice([], true), /not saved/)
assert.equal(Settings.needsApply(["/x/shell.json"]), false)
const rendered = (key, value) => ({ settings: [{ ...registry.settings.find(s => s.key === key), value }] })
assert.equal(Settings.renderedChange(rendered("appearance.accent", "auto"), rendered("appearance.accent", "#4a7fc1")), true)
assert.equal(Settings.renderedChange(rendered("appearance.accent", "#4a7fc1"), rendered("appearance.accent", "#4a7fc1")), false)
assert.equal(Settings.renderedChange(rendered("dock.autohide", true), rendered("dock.autohide", false)), false)
assert.equal(Settings.reloadEvent(["/x/shell.json"], false, null, true).canApply, true, "a rendered setting edited by hand needs Apply")
assert.equal(Settings.needsApply(["/x/shell.json", "/x/keyboard.conf"]), true)
assert.equal(Settings.errorText("tom: warning: a\ntom: must be true\n"), "must be true")
assert.notEqual(Settings.errorText(""), "")

// --- reset -------------------------------------------------------------------
assert.deepEqual(Settings.resetQuestion(data, "appearance").rows, [
  { title: "Theme", from: "mine", to: "The default theme" },
  { title: "Accent color", from: "#000000", to: "Automatic" },
  { title: "Hide the dock until needed", from: "not valid", to: "Off" }], "a theme reset covers its colors")
assert.equal(Settings.resetQuestion(data, "keyboard").rows[0].to, "The system's layout")
assert.equal(Settings.resetQuestion(data, "sound"), null)
const restyled = { pages: registry.pages, settings: [
  setting("appearance.style", { value: "sleek", source: "config", resettable: true, default: "classic" }),
  setting("appearance.mode", { value: "dark", source: "config", resettable: true, default: "dark", page_default: "dark" }),
  setting("appearance.menu-bar-background", { value: true, source: "config", resettable: true, default: false, page_default: false })] }
assert.deepEqual(Settings.resetQuestion(restyled, "appearance").rows.slice(1).map(row => row.from + " " + row.to), ["On Off"],
  "the question tells what the default style gives, and only what changes")
restyled.settings.shift()
assert.equal(Settings.resetQuestion(restyled, "appearance").rows.length, 2, "without a style to reset every value of yours is listed")

// --- shell.json --------------------------------------------------------------
assert.deepEqual(['{"dock":{"icon_size":64}}', '{"dock":{"icon_size":"big"}}', '{"dock":{"icon_size":9}}']
  .map(text => State.shellConfig(text).dockIconSize), [64, null, null])
EOL

pass "s0-settings-models"
