#!/bin/bash
# S0 (shell models) — launcher, search, dock, menu, notification and config logic.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

command -v node >/dev/null || { skip "shell models" "node not found"; exit 0; }

TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "shell models"
const assert = require("assert/strict")
const model = name => require(`${process.env.TOM_ROOT}/shell/models/${name}.js`)
const App = model("AppModel"), Search = model("SearchModel"), Dock = model("DockModel")
const Menu = model("MenuModel"), State = model("StateModel"), Surface = model("SurfaceModel")
const Notification = model("NotificationModel"), Status = model("StatusModel")

// --- apps: installed only ----------------------------------------------------
const entry = (id, name, category, extra) => ({ id, name, categories: [category], ...extra })
const entries = [
  entry("web", "Web Browser", "WebBrowser", { keywords: ["Internet"], startupClass: "Navigator" }),
  entry("org.example.Files", "Files", "FileManager"),
  entry("term", "Terminal", "TerminalEmulator"),
  entry("ghost", "Ghost", "WebBrowser"),
  entry("cafe", "Cà phê Đen", "Utility"),
  entry("hidden", "Hidden", "Utility", { noDisplay: true })
]
const scan = App.parseScan("web\norg.example.Files\nterm\ncafe\nhidden\n")
const ids = list => list.map(item => item.id)
const apps = App.installed(entries, scan, [])
assert.deepEqual(App.installed(entries, null, []), [], "nothing is listed before the first scan")
assert.deepEqual(ids(apps), ["cafe", "org.example.Files", "term", "web"])
assert.deepEqual(ids(App.installed(entries, scan, ["term"])), ["cafe", "org.example.Files", "web"])
assert.deepEqual(App.installed([entry("constructor", "Trap", "")], scan, []), [])
const launchScan = App.parseScan("calc\ncal\nclocks\nfiles\nghostty\nchrome\nrustdesk\ntom-settings\nweather\nbtop\nfcitxconf\nroller\nloupe\ntexted\nuuctl\npapers\nnvim\nvlc\ncode\n")
const launchApps = App.installed([
  entry("calc", "Calculator", "Utility", { categories: ["Utility", "Calculator"] }),
  entry("cal", "Calendar", "Office", { categories: ["Office", "Calendar", "Core"] }),
  entry("clocks", "Clocks", "Utility", { categories: ["Utility", "Clock"] }),
  entry("files", "Files", "FileManager", { categories: ["Utility", "Core", "FileManager"] }),
  entry("ghostty", "Ghostty", "TerminalEmulator", { categories: ["System", "TerminalEmulator"] }),
  entry("chrome", "Google Chrome", "WebBrowser", { categories: ["Network", "WebBrowser"] }),
  entry("rustdesk", "RustDesk", "Network", { categories: ["Network", "RemoteAccess", "GTK"] }),
  entry("tom-settings", "Settings", "Settings", { categories: ["Settings", "System"] }),
  entry("weather", "Weather", "Utility", { categories: ["Utility", "Core"] }),
  entry("btop", "btop++", "ConsoleOnly", { runInTerminal: true, categories: ["System", "Monitor", "ConsoleOnly"] }),
  entry("fcitxconf", "Fcitx 5 Configuration", "Settings", { categories: ["Settings"] }),
  entry("roller", "File Roller", "Utility", { categories: ["Utility", "Archiving", "Compression"] }),
  entry("loupe", "Image Viewer", "Graphics", { categories: ["Graphics", "Viewer"] }),
  entry("texted", "Text Editor", "Utility", { categories: ["Utility", "TextEditor"] }),
  entry("uuctl", "uuctl", "Utility", { categories: ["Utility", "Settings"] }),
  entry("papers", "Document Viewer", "Office", { categories: ["Office", "Viewer"] }),
  entry("nvim", "Neovim", "Development", { runInTerminal: true, categories: ["Utility", "TextEditor", "Development", "ConsoleOnly"] }),
  entry("vlc", "VLC", "AudioVideo", { categories: ["AudioVideo", "Player"] }),
  entry("code", "Code", "Development", { categories: ["Development"] })
], launchScan, [])
const installedSettings = launchApps.find(app => app.id === "tom-settings")
assert.deepEqual([installedSettings.categories, installedSettings.runInTerminal], [["Settings", "System"], false], "installed apps keep categories and runInTerminal")
assert.equal(launchApps.find(app => app.id === "nvim").runInTerminal, true)
const launcherIds = App.launcherApps(launchApps).map(app => app.id)
assert.deepEqual(new Set(launcherIds), new Set(["calc", "cal", "clocks", "files", "ghostty", "chrome", "rustdesk", "tom-settings", "weather", "vlc", "code"]),
  "the everyday launcher hides terminal tools, viewers/editors/archivers and settings utilities")
assert.deepEqual(App.launchpadApps(launchApps).map(app => app.id), launcherIds, "the launcher filter is exported for the launcher surface")
assert.equal(launchApps.length, 19, "global search and the dock still get every installed app")
assert.equal(App.forWindow(apps, "Navigator").id, "web")
assert.equal(App.forWindow(apps, "files").id, "org.example.Files")
assert.equal(App.forWindow(apps, "unknown"), null)
assert.equal(App.forWindow(apps, ""), null)
assert.deepEqual(App.launchCommand(["top", "-d", "1"], true, "foot"), ["foot", "top", "-d", "1"])
assert.deepEqual(App.launchCommand([], true, "foot"), [])
const terminalEntries = [
  entry("foot", "Foot", "TerminalEmulator", { command: ["foot"] }),
  entry("test-term", "Test Term", "TerminalEmulator", { command: ["test-term", "--flag"] }),
  entry("files", "Files", "FileManager", { command: ["files"] }),
  entry("hidden-term", "Hidden Terminal", "TerminalEmulator", { noDisplay: true, command: ["hidden"] })
]
const terminalScan = App.parseScan("foot\ntest-term\nfiles\nhidden-term\n")
assert.deepEqual(App.terminals(terminalEntries, terminalScan), [
  { id: "foot", name: "Foot" }, { id: "test-term", name: "Test Term" }
], "installed terminal entries become terminal choices by program and friendly name")
assert.deepEqual(App.terminals(terminalEntries, App.parseScan("foot\nfiles\n")), [{ id: "foot", name: "Foot" }],
  "only installed terminals are offered")
assert.deepEqual(App.terminals(terminalEntries, null), [], "nothing is offered before the scan ends")

// --- search ------------------------------------------------------------------
const actions = [{ id: "session.restart", title: "Restart…", keywords: ["reboot"], glyph: "restart" }]
const found = query => Search.results(query, apps, actions, App.fold, 8)
assert.deepEqual(ids(found("ca phe den")), ["cafe"])
assert.deepEqual(ids(found("internet")), ["web"])
assert.deepEqual(ids(found("wb")), ["web"])
assert.deepEqual(ids(found("ghost")), [])
assert.deepEqual(ids(found("reboot")), ["session.restart"])
assert.deepEqual(ids(found("te")), ["term", "web"], "names rank above keywords")
assert.equal(found("").length, 4, "an empty query lists apps only")
assert.equal(found("2+3*4")[0].title, "14")
for (const [text, value] of [["0.1+0.2", "0.3"], ["-2^2", "-4"], ["2^3^2", "512"], ["(1+2)*3", "9"],
  ["2^-1", "0.5"], ["10 % 4", "2"], ["6 ÷ 4", "1.5"], ["1/0", null], ["(1", null], ["1+", null],
  ["42", null], ["-5", null], ["2+3=", "5"], ["42=", null], ["200*10%", "20"], ["50%", "0.5"], ["(10%)+1", "1.1"], ["10%3", "1"], ["5%%", null], ["=", null], ["alert(1)", null], ["2 apples", null], ["1..2+1", null]]) {
  assert.equal(Search.calculate(text), value, text)
}

// Windows, settings and shortcuts, each in a group of its own.
const more = {
  windows: [{ app: "web", name: "Web", icon: "web", title: "Restart a printer", handle: "w1" }],
  shortcuts: [{ title: "Session", rows: [{ id: "session.restart", title: "Restart", shortcuts: ["Super+R"] }, { id: "x", title: "Restart later", shortcuts: [] }] }]
}
const grouped = Search.results("restart", apps, actions, App.fold, 8, null, more)
assert.deepEqual(grouped.map(row => [row.group, row.kind]), [["Windows", "window"], ["Actions", "action"], ["Keyboard shortcuts", "shortcut"]])
assert.equal(grouped[0].handle, "w1")
assert.equal(grouped[2].subtitle, "Super+R", "a shortcut shows its keys")
assert.equal(Search.results("", apps, actions, App.fold, 8, null, more).length, 4, "nothing typed lists apps only")

const Notes = model("NotificationModel")
assert.equal(Notes.plain("<b>New</b> mail<br/>from <a href=\"https://x\">Tom &amp; Ada</a>"), "New mail\nfrom Tom & Ada", "markup is not shown")
assert.equal(Notes.plain("1 < 2 <3 &amp;lt; <script>"), "1 < 2 <3 &lt; <script>", "other text stays")
assert.equal(Notes.picture("https://example.org/a.png"), "", "nothing is fetched for a notification")
assert.equal(Notes.picture("image://qsimage/1/2"), "image://qsimage/1/2")
assert.deepEqual(Notes.waiting([{ app: "a", item: 1 }, { app: "a", item: 2 }, { app: "", item: 3 }, { app: "b", item: 4 }], [1, 4]), { a: 1 })
assert.equal(App.forNotification(apps, "web.desktop", "Something").id, "web")
assert.equal(App.forNotification(apps, "", apps[0].name.toUpperCase()).id, apps[0].id)
assert.equal(App.forNotification(apps, "", ""), null)
const row = ["launcher", "app:a", "app:b", "line", "app:c"]
assert.deepEqual([-500, 0, 500].map(at => Dock.pinAt(row, 40, 8, at)), [0, 1, 3], "where an app lands among the pins")

// --- status: battery icons and labels ---------------------------------------
assert.deepEqual([0, 20, 50, 80, 100].map(p => Status.batteryGlyph(p / 100, false)),
  ["battery-0", "battery-25", "battery-50", "battery-75", "battery-100"])
assert.equal(Status.batteryGlyph(0.5, true), "battery-charging", "charging has its own glyph")
assert.ok(Status.batteryLabel(0.5, false, 3600, null).includes("50%"), "the accessible label keeps the percent")

// --- windows -----------------------------------------------------------------
const Win = model("WindowModel")
assert.equal(Win.request("close", "a1"), 'hl.dsp.window.close({ window = "address:0xa1" })')
assert.equal(Win.request("minimize", "a1"), 'hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:0xa1" })')
assert.equal(Win.request("workspace", "a1", 3), 'hl.dsp.window.move({ workspace = "3", follow = false, window = "address:0xa1" })')
assert.equal(Win.request("display", "a1", 'D"P'), 'hl.dsp.window.move({ monitor = "D\\"P", window = "address:0xa1" })')
assert.equal(Win.request("workspace", "a1", "3; x"), "", "only numbers of workspaces")
assert.equal(Win.request("close", 'a" })'), "", "only addresses")
assert.equal(Win.request("format", "a1"), "")
assert.equal(Win.request("tile", "a1", "right"), 'hl.dsp.window.move({ direction = "right", window = "address:0xa1" })')
const area = { x: 100, y: 0, width: 1000, height: 800 }
assert.deepEqual(Win.half(area, [0, 30, 0, 70], 10, false), { x: 110, y: 40, width: 485, height: 680 })
assert.equal(Win.half(area, [0, 30, 0, 70], 10, true).x, 605)
assert.equal(Win.fitHeight(800, 1000, [0, 30, 0, 70]), 800)
assert.equal(Win.fitHeight(900, 800, [0, 30, 0, 70]), 692)
assert.equal(Win.menu, undefined)
const owned = App.own([], null)
assert.deepEqual(["Help", "Install Software", "Settings", "?"].map(title => App.ownWindow(owned, title, null).id), ["tom-help", "tom-catalog", "tom-settings", "tom-settings"])
assert.deepEqual(Dock.menu({ name: "Help", own: true, pinned: false }, [{ title: "Help" }], [], null).map(row => row.id), ["window", undefined, "hide", "quit"], "a window of Tom cannot be pinned, and can be hidden")
assert.deepEqual(Win.used(["a", "b", "c"], "b"), ["b", "a", "c"])
const wins = [["a", "one"], ["b", "two"], ["c", "one"], ["d", "three"]].map(([handle, app]) => ({ handle, app, name: app, title: handle, minimized: handle === "b" }))
assert.deepEqual(Win.recent(wins, ["b", "c"]).map(w => w.handle), ["c", "a", "d", "b"], "last used first, minimized last")
assert.deepEqual(Win.entries(wins, "windows").map(e => e.name), ["a", "b", "c", "d"])
assert.deepEqual(Win.entries(wins, "apps").map(e => [e.name, e.windows.length, e.minimized]), [["one", 2, false], ["two", 1, true], ["three", 1, false]])
assert.equal(Win.cycle(3, 4, 1), 0)
assert.equal(Win.cycle(0, 4, -1), 3)
assert.equal(Win.cycle(0, 0, 1), 0)
for (let count = 1; count <= 9; count++) {
  const some = Array.from({ length: count }, (_, i) => ({ x: i * 50, y: (i % 3) * 200, width: 400 + i * 90, height: 700 - i * 40 }))
  const places = Win.arrange(some, 1200, 700, 20)
  assert.equal(places.length, count)
  places.forEach((a, i) => {
    assert.ok(a.x >= -0.01 && a.y >= -0.01 && a.x + a.width <= 1200.01 && a.y + a.height <= 700.01, "inside")
    assert.ok(Math.abs(a.width / a.height - some[i].width / some[i].height) < 0.001, "undistorted")
    assert.ok(a.width <= some[i].width + 0.01, "not enlarged")
    places.forEach((b, j) => assert.ok(i === j || a.x + a.width <= b.x + 0.01 || b.x + b.width <= a.x + 0.01 || a.y + a.height <= b.y + 0.01 || b.y + b.height <= a.y + 0.01, "apart"))
  })
}
assert.deepEqual(Win.arrange([], 100, 100, 5), [])

// --- dock --------------------------------------------------------------------
assert.deepEqual(Dock.effectivePins(null, apps), ["org.example.Files", "term", "web"])
const settings = id => ({ id, categories: ["Settings"] })
assert.deepEqual(Dock.effectivePins(null, [settings("fcitx5-configtool"), settings("tom-settings")]), ["tom-settings"],
  "Tom's Settings comes before the settings of another app")
assert.deepEqual(Dock.effectivePins([], apps), [], "an emptied dock stays empty")
const items = Dock.items(apps, ["web", "ghost", "web"], [
  { app: "cafe", active: false }, { app: "", active: false }, { app: "ghost", active: false }, { app: "web", active: true }])
assert.deepEqual(ids(items), ["web", "cafe"])
assert.deepEqual([items[0].pinned, items[0].running, items[0].active], [true, true, true])
assert.deepEqual([items[1].pinned, items[1].running, items[1].active], [false, true, false])
assert.equal(Dock.clickTarget([]), -1)
assert.equal(Dock.clickTarget([{ active: false }, { active: false }]), 0)
assert.equal(Dock.clickTarget([{ active: false }, { active: true }]), 0)
assert.equal(Dock.clickTarget([{ active: true }, { active: false }]), 1)
assert.equal(Dock.clickTarget([{ active: true }, { minimized: true }]), 1, "the next window can be a minimized one")
assert.equal(Dock.clickTarget([{ minimized: true }, { active: false }]), 1, "a visible window comes before a minimized one")
assert.equal(Dock.clickTarget([{ minimized: true }, { minimized: true }]), 0, "all minimized: bring back the first")
assert.deepEqual(Dock.togglePin(["a", "b"], "a"), ["b"])
assert.deepEqual(Dock.togglePin(["a"], "b"), ["a", "b"])
assert.deepEqual(Dock.keys(items, "start"), ["launcher", "app:web", "app:cafe", "line", "downloads", "trash"])
assert.deepEqual(Dock.keys(items, "end"), ["app:web", "app:cafe", "launcher", "line", "downloads", "trash"])
assert.deepEqual([Dock.keys(items, "off"), Dock.keys(items, "none"), Dock.keys(items, "")],
  [["app:web", "app:cafe", "line", "downloads", "trash"],
    ["app:web", "app:cafe", "line", "downloads", "trash"],
    ["app:web", "app:cafe", "line", "downloads", "trash"]], "disabled launcher and one divider only")
assert.deepEqual([Dock.keys([], "start"), Dock.keys([], "off")], [["launcher", "downloads", "trash"], ["downloads", "trash"]],
  "no divider when there are no apps before the places")
assert.deepEqual(Dock.keys([{ id: "a", pinned: true }, { id: "b", pinned: false }], "none"),
  ["app:a", "app:b", "line", "downloads", "trash"], "no divider between pinned and running apps")
assert.deepEqual([Dock.placeGlyph("downloads", false), Dock.placeGlyph("trash", false), Dock.placeGlyph("trash", true), Dock.placeGlyph("", false)],
  ["folder-download", "trash", "trash-full", "grid"], "Downloads has its own folder and arrow glyph")
const places = Dock.parsePlaces("T\t1\t/home/ada/.local/share/Trash/files\t/home/ada/Downloads\tnew.pdf\told file.txt")
assert.deepEqual(places, {
  trashFull: true, trashPath: "/home/ada/.local/share/Trash/files", downloadsPath: "/home/ada/Downloads",
  recent: [{ name: "new.pdf", path: "/home/ada/Downloads/new.pdf" }, { name: "old file.txt", path: "/home/ada/Downloads/old file.txt" }]
})
assert.equal(Dock.parsePlaces("not a state"), null)
assert.equal(Dock.joinPath("/home/ada/Downloads/", "a b.txt"), "/home/ada/Downloads/a b.txt")
const trashEmpty = Dock.trashMenu(false)
assert.deepEqual(trashEmpty.map(row => row.id), ["trash-open", "trash-empty"])
assert.deepEqual(trashEmpty.map(row => [row.title, row.enabled]), [["Open", undefined], ["Empty the Trash…", false]])
assert.equal(Dock.trashMenu(true)[1].enabled, true, "a full Trash can be emptied")
const downloadsMenu = Dock.downloadsMenu([{ name: "new.pdf", path: "/home/ada/Downloads/new.pdf" }])
assert.deepEqual(downloadsMenu.map(row => row.id || (row.separator ? "-" : "")), ["download-open", "-", "downloads-open"])
assert.deepEqual([downloadsMenu[0].title, downloadsMenu[0].path, downloadsMenu[2].title],
  ["new.pdf", "/home/ada/Downloads/new.pdf", "Open in Files"])

// --- menu --------------------------------------------------------------------
const state = { styles: [{ id: "sleek", name: "Sleek" }], themes: [{ id: "tom-light", name: "Light", mode: "light" }],
  style: "sleek", theme: "tom-dark", sessionId: "3" }
const tree = Menu.tree(state)
assert.deepEqual(Menu.find(tree, "appearance.light").run, { tom: ["settings", "set", "appearance.mode", "light"] })
assert.equal(Menu.find(tree, "appearance.light").checked, false)
assert.equal(Menu.find(tree, "appearance.dark").checked, true)
for (const id of ["session.restart", "session.shutdown", "session.logout"]) assert.ok(Menu.find(tree, id).confirm, id)
assert.equal(Menu.find(Menu.tree({ ...state, sessionId: "" }), "session.logout"), null)
assert.ok(!Menu.tree(state).some(item => item.id === "style" || item.id === "theme"), "no style or theme submenus")
const { GLYPHS } = model("Glyphs")
for (const item of [...tree, ...Menu.leaves(tree)]) assert.ok(GLYPHS[item.glyph], `glyph ${item.glyph}`)

const sheet = tree.findIndex(item => item.id === "shortcuts")
assert.deepEqual(tree[sheet].run, { surface: "shortcuts" }, "the shortcuts are one click away")
assert.equal(tree[sheet + 1].id, "help")
assert.equal(Menu.leaves(tree).filter(item => item.id === "shortcuts").length, 1, "and are offered once")

// --- surfaces ----------------------------------------------------------------
const layout = (launcher, center) => ({ launcher, notifications: { center } })
assert.equal(Surface.resolve("search", layout("grid", "panel")), "search")
assert.equal(Surface.resolve("search", layout("list", "panel")), "launcher")
assert.equal(Surface.resolve("notification-center", layout("list", "action-center")), "action-center")
assert.equal(Surface.resolve("notification-center", layout("list", "panel")), "notification-center")
for (const name of ["menu", "launcher", "action-center", "confirm", "emoji"]) assert.equal(Surface.resolve(name, layout("list", "action-center")), name)
assert.equal(Surface.resolve("constructor", layout("grid", "panel")), "")

// --- emoji -------------------------------------------------------------------
const Emoji = model("EmojiModel")
const emojis = Emoji.parse(require("fs").readFileSync(`${process.env.TOM_ROOT}/shell/emoji/emojis.json`, "utf8"))
assert.ok(emojis.length > 1800, "the list is read")
assert.equal(new Set(emojis.map(item => item.e)).size, emojis.length, "no emoji twice")
assert.deepEqual(Emoji.parse("broken"), [])
assert.equal(Emoji.find(emojis, "  ").length, emojis.length)
assert.equal(Emoji.find(emojis, "Grinning face")[0].e, "\u{1F600}")
assert.ok(Emoji.find(emojis, "flag viet").some(item => item.e === "\u{1F1FB}\u{1F1F3}"))
assert.deepEqual(Emoji.find([{ e: "x", k: "vacation" }], "cat"), [], "words are matched from their start")
assert.equal(Emoji.name({ e: "x", k: "flag: x_y x flag:" }), "flag: x y")
assert.deepEqual([Emoji.move(0, -9, 20), Emoji.move(3, 9, 20), Emoji.move(15, 9, 20), Emoji.move(0, 1, 0)], [0, 12, 19, 0])

// --- screenshot options, clipboard history -----------------------------------------
const captureIds = state => Menu.leaves(Menu.tree({ styles: [], themes: [], capture: state })).map(item => item.id)
  .filter(id => id.startsWith("capture.")).map(id => id.slice(8))
assert.deepEqual(captureIds({ programs: [] }), ["add-recording", "add-text"], "only what the programs can do")
const tools = ["grim", "slurp", "wl-copy", "hyprpicker"]
assert.deepEqual(captureIds({ programs: tools }), ["screen", "region", "copy", "add-recording", "add-text", "color"])
assert.deepEqual(captureIds({ programs: tools.concat("tesseract", "wf-recorder") }),
  ["screen", "region", "copy", "record-screen", "record-region", "text", "color"])
assert.deepEqual(captureIds({ programs: tools.concat("tesseract", "wf-recorder"), recording: true }), ["stop", "screen", "region", "copy", "text", "color"])
assert.ok(Menu.find(Menu.extra(), "trash.empty").confirm, "emptying the Trash asks first")
const Clipboard = model("ClipboardModel")
const copied = Clipboard.parse("12\tHello\tworld\n11\t[[ binary data 12 KiB png 640x480 ]]\nbroken\n\n")
assert.deepEqual(copied, [{ id: "12", text: "Hello\tworld", size: "" }, { id: "11", text: "[[ binary data 12 KiB png 640x480 ]]", size: "640 \u00d7 480" }])
assert.deepEqual(Clipboard.find(copied, " HELLO ").map(row => row.id), ["12"])
assert.equal(Clipboard.find(copied, "").length, 2)
assert.deepEqual([State.shellConfig("").clipboardHistory, State.shellConfig('{"clipboard": {"history": true}}').clipboardHistory], [false, true])

// --- configuration -----------------------------------------------------------
const defaults = State.shellConfig("")
assert.deepEqual([defaults.valid, defaults.pinned, defaults.dockAutohide, defaults.terminal], [true, null, null, "foot"])
const wrong = State.shellConfig('{"dock": 3, "launcher": [], "terminal": 7}')
assert.deepEqual([wrong.valid, wrong.pinned, wrong.hiddenApps, wrong.terminal], [true, null, State.HIDDEN_APPS, "foot"])
assert.ok(["qt6ct", "qv4l2", "qvidcap"].every(id => defaults.hiddenApps.includes(id)), "tools and test programs are no apps")
assert.deepEqual(State.shellConfig('{"launcher": {"hidden": []}}').hiddenApps, [], "a list of one's own replaces the default")
const hiddenRow = require(process.env.TOM_ROOT + "/shell/settings/registry.json").settings.find(row => row.key === "launcher.hidden")
assert.deepEqual(hiddenRow.default, State.HIDDEN_APPS, "Settings and the shell agree about the default")
assert.equal(State.shellConfig("{oops").valid, false)
assert.deepEqual(JSON.parse(State.withPins('{"mine": 1, "dock": {"autohide": true}}', ["a", "a"])),
  { mine: 1, dock: { autohide: true, pinned: ["a"] } })
assert.equal(State.withPins("{oops", ["a"]), null, "a file with a typo is not overwritten")
assert.equal(State.firstManifest(["", "[]", '{"id": "x"}']).id, "x")

// --- notifications and status ------------------------------------------------
assert.deepEqual([[1, false], [1, true], [2, true]].map(row => Notification.showsToast(...row)), [true, false, true])
assert.deepEqual([[2, 5000], [1, 5000], [1, -1], [0, 0], [1, 1], [1, 9e9]].map(row => Notification.toastDuration(...row)),
  [0, 5000, 6000, 4000, 2000, 30000])
const groups = Notification.groups([{ app: "A", n: 1 }, { app: "constructor", n: 2 }, { app: "A", n: 3 }])
assert.deepEqual(groups.map(group => [group.app, group.rows.map(row => row.n)]), [["A", [3, 1]], ["constructor", [2]]])
assert.equal(Status.batteryLabel(0.5, false, 5400), "50%, 1 h 30 min left")
assert.equal(Status.batteryLabel(0.5, true, 0), "50%, charging")
assert.equal(Status.volumeGlyph(0.7, true), "volume-off")
const space = (id, windows, extra) => Object.assign({ id, name: String(id), active: false, focused: false, urgent: false, windows }, extra || {})
const letters = Status.workspaces([space(1, 1, { focused: true }), space(4, 1), space(7, 0)], 5, "letters")
assert.deepEqual(letters.map(item => [item.id, item.name, item.label, item.focused, item.used]),
  [[1, "work", "W", true, true], [2, "entertain", "E", false, false], [3, "random", "R", false, false]],
  "letter mode lists only work, entertain and random on 1-3")
assert.equal(Status.workspaces([space(2, 0, { active: true, urgent: true })], 0, "letters")[1].urgent, true)
assert.deepEqual([Status.workspaceTotal("letters"), Status.workspaceTotal("numbers")], [3, 9])
assert.deepEqual([Status.workspaceLimit("letters", 0), Status.workspaceLimit("numbers", 0),
  Status.workspaceLimit("numbers", 3), Status.workspaceLimit("numbers", 10)], [3, 5, 3, 5])
assert.deepEqual([Status.workspaceWindow(7, 1, 9, 5), Status.workspaceWindow(9, 1, 9, 5),
  Status.workspaceWindow(4, 3, 9, 5), Status.workspaceWindow(2, 5, 9, 5),
  Status.workspaceWindow(1, 5, 9, 5), Status.workspaceWindow(9, 0, 9, 5)],
  [3, 5, 3, 2, 1, 5], "the number window slides by 5 and stays still when the target is inside")
assert.deepEqual(Status.workspaces([space(7, 1, { focused: true })], 5, "numbers").map(item => item.id),
  [3, 4, 5, 6, 7], "active 7 shows 3-7")
assert.deepEqual(Status.workspaces([space(9, 1, { focused: true })], 0, "numbers").map(item => item.id),
  [5, 6, 7, 8, 9], "active 9 shows 5-9")
assert.deepEqual(Status.workspaces([space(4, 1, { focused: true })], 5, "numbers", 3).map(item => item.id),
  [3, 4, 5, 6, 7], "a target inside the window keeps it fixed")
assert.deepEqual(Status.workspaces([space(2, 1, { focused: true })], 5, "numbers", 5).map(item => item.id),
  [2, 3, 4, 5, 6], "jumping left slides likewise")
assert.deepEqual(Status.workspaces([space(1, 1, { focused: true })], 5, "numbers", 5).map(item => item.id),
  [1, 2, 3, 4, 5], "jumping to the first workspace shows 1-5")

// --- menus ---
const List = model("MenuListModel")
const rows = [{ heading: true, title: "Sound" }, { title: "Mute" }, { separator: true }, { title: "More", opens: true }, { title: "Off", enabled: false }, { title: "Max" }]
assert.deepEqual([List.first(rows), List.last(rows), List.step(rows, 1, 1), List.step(rows, 3, 1), List.step(rows, 5, 1), List.step(rows, 1, -1)], [1, 5, 3, 5, 5, 1])
assert.deepEqual([List.typed(rows, 1, "m"), List.typed(rows, 3, "ma"), List.typed(rows, 5, "m"), List.typed(rows, 1, "o"), List.typed(rows, 1, "")], [3, 5, 1, -1, -1])
assert.deepEqual([List.first([]), List.step([], 0, 1), List.keep(rows, 9), List.keep(rows, 4)], [-1, -1, 5, 5])
assert.equal(List.leads(rows[3]), true)
const app = { id: "a", name: "App", pinned: true }
assert.deepEqual(Dock.menu(app, [], []).map(row => row.id), ["new", "pin"])
assert.deepEqual(Dock.menu(app, [{ title: "", active: true }], []).map(row => row.title || "-"), ["App", "-", "New Window", "Remove from Dock", "-", "Hide", "Quit"])
assert.deepEqual(Dock.menu(app, [{ title: "", active: true }], [], (key, values, fallback) => key === "shell.app_menu.hide" ? "Ẩn" : fallback).map(row => row.title || "-"),
  ["App", "-", "New Window", "Remove from Dock", "-", "Ẩn", "Quit"], "dock Hide uses shell.app_menu.hide")
assert.ok(Dock.menu(app, [], []).every(row => row.id !== "hide"), "no Hide without windows")

assert.deepEqual(Dock.menu(app, [], [{ id: "p", name: "Private" }]).map(row => row.id), ["new", "action", "pin"])

// --- dock ---
const dockLayout = { enabled: false, position: "bottom", autohide: true, icon_size: 40, magnification: 100, launcher: "start", indicator: "dot" }
assert.deepEqual(Dock.settings(dockLayout, { dockEnabled: null, dockPosition: null, dockAutohide: null, dockIconSize: null, dockMagnification: null }), dockLayout)
assert.deepEqual(Object.values(Dock.settings(dockLayout, { dockEnabled: true, dockPosition: "left", dockAutohide: false, dockIconSize: 50, dockMagnification: 150 })).slice(0, 5), [true, "left", false, 50, 150])
const autoUser = { dockEnabled: null, dockPosition: null, dockAutohide: null, dockIconSize: null, dockMagnification: null }
assert.equal(Dock.settings(dockLayout, autoUser).autohide, true, "a style can default to auto-hide")
assert.equal(Dock.settings(dockLayout, { ...autoUser, dockAutohide: false }).autohide, false, "and the user can turn it off")
assert.equal(Dock.settings({ ...dockLayout, autohide: false }, { ...autoUser, dockAutohide: true }).autohide, true, "or turn it on")
for (const launcher of ["off", "none", "disabled", "", null, undefined]) {
  assert.equal(Dock.settings({ ...dockLayout, launcher }, autoUser).launcher, "off", `launcher ${String(launcher)}`)
}
assert.equal(Dock.settings({ ...dockLayout, launcher: "end" }, autoUser).launcher, "end", "legacy launcher values still work")
assert.equal(Dock.settings({ ...dockLayout, launcher: "after-first" }, autoUser).launcher, "after-first", "the default launcher position is supported")
const shelf = [{ id: "a", pinned: true }, { id: "b", pinned: true }, { id: "c", pinned: false }]
assert.deepEqual(Dock.keys(shelf, "start"), ["launcher", "app:a", "app:b", "app:c", "line", "downloads", "trash"])
assert.deepEqual(Dock.keys(shelf, "after-first"), ["app:a", "launcher", "app:b", "app:c", "line", "downloads", "trash"],
  "the default launcher sits between the first pinned app and the rest")
assert.deepEqual([Dock.keys(shelf.slice(2), "after-first"), Dock.keys([], "after-first")],
  [["launcher", "app:c", "line", "downloads", "trash"], ["launcher", "downloads", "trash"]],
  "with no pinned app the launcher stays reachable at the start")
assert.deepEqual([Dock.keys(shelf.slice(2), "end"), Dock.keys([], "off")], [["app:c", "launcher", "line", "downloads", "trash"], ["downloads", "trash"]])
assert.deepEqual(Dock.keys([{ id: "a", pinned: true }], "start"), ["launcher", "app:a", "line", "downloads", "trash"])
assert.deepEqual(Dock.places(["launcher", "line", "app:c"], 40, 10), { centers: [20, 55, 90], length: 110 })
assert.deepEqual(Dock.places(["launcher", "app:a", "line", "downloads", "trash"], 40, 10),
  { centers: [20, 70, 105, 140, 190], length: 210 })
assert.equal(Dock.fit(["launcher", "app:a", "line", "downloads", "trash"], 40, 10, 200, 100), 37,
  "the divider takes room when icons are fitted")
assert.equal(Dock.fit(["launcher", "app:a", "downloads", "trash"], 40, 10, 200, 100), 40,
  "without a divider the same room fits at full size")
const rowWithPlaces = Dock.keys(shelf, "start")
assert.deepEqual([-500, 0, 500].map(at => Dock.pinAt(rowWithPlaces, 40, 8, at)), [0, 2, 3],
  "the place divider does not change where an app lands among pins")
const rowAfterFirst = Dock.keys(shelf, "after-first")
assert.deepEqual(Dock.places(rowAfterFirst, 40, 8).centers, [20, 68, 116, 164, 197, 230, 278])
assert.equal(Dock.pinAt(rowAfterFirst, 40, 8, 68 - Dock.places(rowAfterFirst, 40, 8).length / 2), 1,
  "dropping over a launcher between pins keeps the pin index after the first app")
assert.deepEqual([-500, 500].map(at => Dock.pinAt(rowAfterFirst, 40, 8, at)), [0, 3])
assert.deepEqual([Dock.zoom(0, 40, 150), Dock.zoom(100, 40, 150), Dock.zoom(0, 40, 100), Dock.zoom(-100000, 40, 200)], [1.5, 1, 1, 1])
assert.ok(Dock.zoom(20, 40, 150) > Dock.zoom(60, 40, 150))
assert.deepEqual([Dock.reorder(["a", "b", "c"], "c", 0), Dock.reorder(["a", "b"], "x", 1), Dock.reorder(["a", "b"], "a", 9)], [["c", "a", "b"], ["a", "x", "b"], ["b", "a"]])

// --- pages of apps: 7 in pages of 2 columns by 2 rows ---
const Pages = model("GridModel")
assert.deepEqual([Pages.pages(7, 4), Pages.pages(0, 4)], [2, 1])
const go = (index, key) => Pages.move(index, 7, 2, 2, key)
assert.deepEqual([go(0, "right"), go(1, "right"), go(3, "right"), go(6, "right"), go(5, "right")], [1, 4, 6, 6, 6])
assert.deepEqual([go(4, "left"), go(6, "left"), go(0, "left"), go(1, "left"), go(2, "left")], [1, 3, 0, 0, 1])
assert.deepEqual([go(0, "down"), go(2, "down"), go(5, "down"), go(6, "up"), go(0, "up")], [2, 2, 6, 4, 0])
assert.deepEqual([go(1, "next-page"), go(5, "next-page"), go(5, "previous-page"), go(2, "previous-page"), Pages.move(3, 0, 2, 2, "down")], [5, 6, 1, 0, 0])

// --- on-screen display and keyboard layouts ---
const Osd = model("OsdModel"), Layout = model("LayoutModel")
for (const kind of Osd.KINDS) assert.ok(Osd.describe(kind, {}).glyph, kind)
assert.equal(Osd.describe("nothing", {}), null)
const loud = Osd.describe("volume", { volume: 1.2, muted: false })
assert.deepEqual([loud.level, loud.text, loud.over], [1, "120%", true])
assert.deepEqual([Osd.describe("microphone", { inputVolume: 0.5, inputMuted: true }).text, Osd.covered("volume", "action-center"), Osd.covered("media", "action-center")], ["Muted", true, false])
assert.deepEqual(Layout.keyboard('{"keyboards":[{"layout":"fr"},{"main":true,"layout":"us, de","active_layout_index":1,"active_keymap":"German"}]}'), { codes: ["us", "de"], index: 1, name: "German" })
for (const text of ["", "[]", '{"keyboards":[]}']) assert.deepEqual(Layout.keyboard(text).codes, [], text)
assert.equal(Status.networkLabel("wifi", ""), "Wi-Fi")
EOL

pass "s0-shell-models"
