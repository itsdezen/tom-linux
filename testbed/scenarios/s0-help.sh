#!/bin/bash
# S0 (help) — the bundled topics and their search, the user manual, the diagnostics on a made-up
# computer, and, where PySide6 is available, the Help window against stubs.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/data/applications"

for file in bin/tom-help-show bin/tom-help-diagnostics lib/tom/help.sh; do bash -n "$file"; done
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x bin/tom-help-show bin/tom-help-diagnostics lib/tom/help.sh
fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }

# --- topics --------------------------------------------------------------------
TOPICS=shell/help/topics.json
# Commands shown to people must exist, and so must Tom's own.
while IFS= read -r command; do
  read -r -a words <<<"${command#sudo }"
  case "${words[0]}" in
    tom) bin/tom help "${words[@]:1:2}" >/dev/null || fail "Help names a command that does not exist: $command" ;;
    pacman | pkill | systemctl | ls | quickshell) ;;
    *) fail "Help names an unexpected program: $command" ;;
  esac
done < <(jq -r '.. | .command? // empty' "$TOPICS")
if grep -niE 'spotlight|launchpad|mission control|san francisco|sf pro' "$TOPICS"; then fail "third-party product names"; fi

if command -v node >/dev/null; then
  bin/tom keyboard cheatsheet --json --preset modern >"$TMP/sheet.json"
  TOM_ROOT="$PROJECT_ROOT" SHEET="$TMP/sheet.json" node <<'EOL' || fail "help topics and search"
const assert = require("assert/strict")
const { readFileSync } = require("fs")
const model = name => require(`${process.env.TOM_ROOT}/shell/models/${name}.js`)
const Help = model("HelpModel"), Search = model("SearchModel"), App = model("AppModel"), Settings = model("SettingsModel")
const Surface = model("SurfaceModel"), { GLYPHS } = model("Glyphs")
const text = readFileSync(`${process.env.TOM_ROOT}/shell/help/topics.json`, "utf8")
const data = Help.parse(text, "topics")
const registry = Settings.parse(readFileSync(`${process.env.TOM_ROOT}/shell/settings/registry.json`, "utf8"))
const keys = Help.keys(JSON.parse(readFileSync(process.env.SHEET, "utf8")).groups)

// --- every topic ---
for (const id of ["shortcuts", "apps", "updates", "privacy", "trouble"]) assert.ok(Help.byId(data, id), id)
assert.equal(new Set(data.topics.map(topic => topic.id)).size, data.topics.length)
const kinds = ["steps", "points", "keys", "compare", "command", "go"]
const reachable = go => go.settings !== undefined ? Settings.resolve(registry, go.settings)
  : go.surface ? Surface.resolve(go.surface, { launcher: "list", notifications: { center: "action-center" } }) : go.help ? Help.resolve(data, go.help) : go.welcome || go.catalog !== undefined || go.modules !== undefined
for (const topic of data.topics) {
  assert.ok(GLYPHS[topic.glyph], topic.glyph)
  assert.ok(topic.summary && topic.keywords.length, topic.id)
  assert.equal(new Set(topic.sections.map(section => section.id)).size, topic.sections.length, topic.id)
  for (const section of topic.sections) for (const block of section.blocks) {
    if (typeof block === "string") continue
    const kind = kinds.filter(kind => block[kind])
    assert.equal(kind.length, 1, JSON.stringify(block))
    if (block.go) assert.ok(block.label && reachable(block.go), JSON.stringify(block))
    for (const id of (block.keys || []).concat((block.compare || []).map(row => row.action))) assert.ok(Help.key(keys, id), id)
  }
}
assert.ok(!Help.fill(text, keys).includes("(no shortcut set)"), "every shortcut in the text exists")

// --- shortcuts in the text ---
assert.equal(Help.fill("Press {shell.search}.", keys), "Press Super+Space.")
assert.equal(Help.fill("{constructor.name} {plain}", keys), "(no shortcut set) {plain}")
assert.equal(Help.key(Help.keys([{ rows: [{ id: "files.later", title: "Later", shortcuts: ["Super+F12"], planned: true }] }]), "files.later"), "", "what does not exist yet is not promised")

// --- links and search ---
assert.deepEqual(Help.resolve(data, "apps.remove"), { topic: "apps", section: "remove" })
assert.deepEqual(Help.resolve(data, ""), { topic: "start", section: "" })
for (const wrong of ["constructor", "apps.nope", "apps.remove.x"]) assert.equal(Help.resolve(data, wrong), null, wrong)
const search = query => Help.search(data, query, keys, Search.rank, App.fold)
assert.deepEqual(search(" ").map(row => row.topic), data.topics.map(topic => topic.id), "no query lists the topics")
const finds = (query, topic, section) => assert.ok(search(query).slice(0, 4).some(row => row.topic === topic && row.section === section), `${query}: ${JSON.stringify(search(query))}`)
finds("uninstall", "apps", "remove")
finds("no sound", "devices", "sound")
finds("telemetry", "privacy", "")
finds("frozen", "trouble", "app")
finds("bad update", "updates", "back")
finds("wifi password", "devices", "wifi")
assert.ok(search("lock the screen").some(row => row.detail === "Super+Ctrl+Q"), "shortcuts are found by name")
assert.deepEqual(search("zzz"), [])
assert.equal(Help.actions(data).length, data.topics.length)
assert.deepEqual(Help.actions(data)[0].run, { help: "start" })

// --- the report in words ---
const report = { system: null, hardware: null, updates: null, connection: null, log: null }
assert.deepEqual(Help.summary(report).map(row => row.good), [false, false, false, null], "missing parts are said to be missing")
const change = (name, at) => ({ at, what: "upgraded", name, versions: "1 -> 2" })
const days = { available: true, changes: [change("b", "2026-12-27T09:00:00+0700"), change("a", "2026-12-27T08:00:00+0700"), change("old", "2026-12-20T08:00:00+0700")] }
assert.equal(Help.summary({ ...report, log: days }).pop().detail, "2 on 2026-12-27: b, a")
EOL
  pass "help topics and search"

  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "the user manual"
const assert = require("assert/strict")
const { readFileSync } = require("fs")
const root = process.env.TOM_ROOT, model = name => require(`${root}/shell/models/${name}.js`)
const Manual = model("ManualModel"), Help = model("HelpModel"), Menu = model("MenuModel"), State = model("UiStateModel")
const text = readFileSync(`${root}/docs/manual.md`, "utf8")
const manual = Manual.parse(text)

// --- the real file, without anything left over ---
assert.equal(manual.title, "Tom user manual")
const outside = text.replace(/^```[^]*?^```/gm, "")
assert.deepEqual(manual.chapters.map(chapter => chapter.title), [...outside.matchAll(/^## (.+)$/gm)].map(match => match[1]))
const ids = manual.chapters.flatMap(chapter => [chapter.id, ...chapter.blocks.filter(block => block.kind === "heading").map(block => block.id)])
assert.equal(new Set(ids).size, ids.length, "anchors are unique")
const all = manual.intro.concat(...manual.chapters.map(chapter => chapter.blocks))
assert.equal(all.filter(block => block.kind === "code").length, text.match(/^```/gm).length / 2)
for (const block of all) {
  if (block.kind === "table") for (const row of block.rows) assert.equal(row.length, block.head.length, row.join())
  if (block.kind === "code") continue
  for (const words of [block.text, ...(block.rows || []).flat(), ...(block.head || [])].filter(Boolean)) {
    for (const piece of Manual.pieces(words)) {
      if (piece.kind !== "code") assert.ok(!/`|\*\*|\]\(|^#/.test(piece.text) && !(piece.kind === "text" && /<\w/.test(piece.text)), `unknown Markdown: ${piece.text}`)
      if (piece.kind === "link") assert.ok(ids.includes(piece.target), `dead link: ${piece.target}`)
    }
  }
}

// --- anchors, tables, lists and what must not get through ---
assert.equal(manual.chapters[Manual.chapterOf(manual, "themes-and-cursor")].id, "shell-styles-and-themes")
for (const wrong of ["", "nope", "constructor"]) assert.equal(Manual.chapterOf(manual, wrong), -1)
const small = Manual.parse("# T\n\n## A `b`\n\n- one\n  more\n  - two\n1. x\n\n| a | b |\n|---|---|\n| `p\\|q` | r |\n\n```\n## not a chapter\n```\n> q\n> r\n")
assert.equal(small.chapters.length, 1)
assert.equal(small.chapters[0].id, "a-b")
assert.deepEqual(small.chapters[0].blocks, [
  { kind: "item", marker: "\u2022", depth: 0, text: "one more" }, { kind: "item", marker: "\u2022", depth: 1, text: "two" },
  { kind: "item", marker: "1.", depth: 0, text: "x" }, { kind: "table", head: ["a", "b"], rows: [["`p|q`", "r"]] },
  { kind: "code", text: "## not a chapter" }, { kind: "quote", text: "q r" }])
const look = { mono: "Mono", link: "#123456" }
assert.equal(Manual.rich("<img src='http://x'> ![p](http://x/p.png) [w](https://x) [d](shell.md#a)", look),
  "&lt;img src='http://x'&gt;  w d", "no pictures, HTML or links that lead out")
assert.equal(Manual.rich("**b** `<c>` [l](#l)", look),
  "<b>b</b> <span style=\"font-family:'Mono'\">&lt;c&gt;</span> <a href=\"#l\" style=\"color:#123456\">l</a>")
for (const none of ["", null, "just text", "# only a title\n"]) assert.equal(Manual.parse(none), null)

// --- where it is offered, and the missing file ---
const tree = Menu.tree({ styles: [], themes: [], sessionId: "" })
assert.deepEqual(Menu.find(tree, "manual").run, { help: "manual" })
assert.ok(tree.find(item => item.id === "help").children.some(item => item.id === "manual"))
assert.deepEqual(Help.resolve({ topics: [] }, "manual"), { topic: "manual", section: "" })
assert.ok(!Help.byId(JSON.parse(readFileSync(`${root}/shell/help/topics.json`, "utf8")), "manual"), "no topic hides it")
assert.equal(State.helpManual(manual, "/x").show, false)
const missing = State.helpManual(null, "/x/manual.md")
assert.ok(missing.alert && missing.show && missing.text.includes("/x/manual.md"))
EOL
  pass "the user manual: every chapter, no leftover Markdown, nothing that loads or leads out"
else
  skip "help topics and search" "node not found"
fi

# --- tom-help-show -------------------------------------------------------------
program quickshell <<<'#!/bin/bash
[[ $1 == ipc ]] || exit 1
echo "$*" >>"$(dirname "$0")/../ipc"
echo "${*: -1}"'
show() { env HOME="$TMP/home" PATH="$TMP/bin:$PATH" bin/tom-help-show "$@"; }
assert_eq "$(show updates)" "help: updates" "a topic opens"
assert_eq "$(show diagnostics)" "help: diagnostics" "and the diagnostics"
assert_eq "$(show manual)" "help: manual" "and the user manual"
out=$(show nope 2>&1) && fail "an unknown topic must fail"
assert_contains "$out" "choose from: start" "the message"
assert_contains "$out" "manual, diagnostics" "the message"
mkdir -p "$TMP/off"
printf '#!/bin/bash\nexit 1\n' >"$TMP/off/quickshell"
chmod +x "$TMP/off/quickshell"
out=$(PATH="$TMP/off:$PATH" bin/tom-help-show manual 2>&1) && fail "without the shell it must fail"
assert_contains "$out" "/docs/manual.md" "without the shell, where to read the manual"

# --- diagnostics ---------------------------------------------------------------
if ((EUID == 0)); then
  skip "diagnostics of a made-up computer" "root ignores fixture roots"
  exit 0
fi
PC=$TMP/pc
mkdir -p "$PC/proc/sys/kernel" "$PC/sys/class/dmi/id" "$PC/sys/bus/pci/devices/0000:00:02.0" \
  "$PC/sys/class/net/enxa0b1c2d3e4f5" "$PC/sys/class/power_supply/hid-00:11:22:33:44:55-battery"
echo 7.4.0-test >"$PC/proc/sys/kernel/osrelease"
printf 'processor\t: 0\nmodel name\t: Cat Core 3000\n' >"$PC/proc/cpuinfo"
echo 'MemTotal:       16777216 kB' >"$PC/proc/meminfo"
echo Purr >"$PC/sys/class/dmi/id/sys_vendor"
echo "Nap Book 9" >"$PC/sys/class/dmi/id/product_name"
echo SERIAL123 >"$PC/sys/class/dmi/id/product_serial"
echo 1 >"$PC/sys/class/net/enxa0b1c2d3e4f5/type"
echo Battery >"$PC/sys/class/power_supply/hid-00:11:22:33:44:55-battery/type"
echo 0x030000 >"$PC/sys/bus/pci/devices/0000:00:02.0/class"
echo 0x8086 >"$PC/sys/bus/pci/devices/0000:00:02.0/vendor"
echo 0x1234 >"$PC/sys/bus/pci/devices/0000:00:02.0/device"
echo 'PRETTY_NAME="Test Arch"' >"$PC/os-release"
cat >"$PC/pacman.log" <<'EOF2'
[2026-12-20T10:00:00+0700] [ALPM] installed foot (1.0-1)
[2026-12-27T18:57:00+0700] [PACMAN] Running 'pacman -U /home/ada-secret/cat.pkg.tar.zst'
[2026-12-27T18:57:02+0700] [ALPM] transaction started
[2026-12-27T18:57:03+0700] [ALPM] upgraded mesa (26.1-1 -> 26.2-1)
[2026-12-27T18:57:04+0700] [ALPM] upgraded linux (7.4-1 -> 7.5-1)
[2026-12-27T18:57:05+0700] [ALPM-SCRIPTLET] building for ada-secret
EOF2
program nmcli <<EOF2
#!/bin/bash
echo "nmcli \$*" >>"$TMP/calls"
echo none
EOF2
for name in curl wget ping checkupdates; do
  program "$name" <<EOF2
#!/bin/bash
echo "$name \$*" >>"$TMP/calls"
EOF2
done
SYSTEM=(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT -u TOM_IMAGE_ROOT "HOME=$TMP/home" "PATH=$TMP/bin:$PATH"
  "TOM_PROC_ROOT=$PC/proc" "TOM_SYS_ROOT=$PC/sys" "TOM_OS_RELEASE=$PC/os-release")
diagnose() { "${SYSTEM[@]}" "TOM_PACMAN_LOG=${LOG:-$PC/pacman.log}" bin/tom-help-diagnostics "$@"; }

diagnose --json >"$TMP/report.json"
assert_eq "$(jq -c '[.system.hardware.model, .connection, .updates.checked_at, (.log.changes | map(.name))]' "$TMP/report.json")" \
  '["Purr Nap Book 9","none",null,["linux","mesa","foot"]]' "the report"
out=$(diagnose)
assert_eq "$out" "$(jq -r .text "$TMP/report.json")" "the text of both forms"
for part in "## System" "Kernel: 7.4.0-test" "## Hardware" "Processor: Cat Core 3000" "Note: GPU detected without a bound driver" \
  "## Updates" "Last check: never" "Connection: none" "2026-12-27T18:57:04+0700 upgraded linux (7.4-1 -> 7.5-1)"; do
  [[ $out == *"$part"* ]] || fail "the report lacks: $part"
done
for secret in SERIAL123 ada-secret a0b1c2d3e4f5 00:11:22:33:44:55 "$(id -un)" "$(uname -n)" "$TMP"; do
  # The report names Tom's own product version; skip identities that are just
  # the product name (default Tom host/user names).
  [[ ${secret,,} == tom ]] && continue
  [[ $(cat "$TMP/report.json") != *"$secret"* ]] || fail "the report gives away: $secret"
done
pass "facts without names, serial numbers or addresses"
if grep -vx 'nmcli networking connectivity' "$TMP/calls"; then fail "the report must not use the network"; fi
assert_contains "$(LOG=$TMP/nowhere diagnose)" "$(printf '## Recent package changes\nnot available')" "a missing log"
assert_cmd_fails "unknown arguments are refused" diagnose --send

# A broken part must not cost the rest.
mkdir -p "$TMP/tree"
cp -R bin lib install VERSION "$TMP/tree/"
printf '#!/bin/bash\nexit 1\n' >"$TMP/tree/bin/tom-rollcall"
out=$("${SYSTEM[@]}" "TOM_PACMAN_LOG=$PC/pacman.log" "$TMP/tree/bin/tom-help-diagnostics")
[[ $out == *"Kernel: 7.4.0-test"* && $out == *"not available"* && $out == *"upgraded linux"* ]] || fail "one missing part: $out"
pass "a part that fails is named, and the others stay"

# --- run -----------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "Help against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
"${SYSTEM[@]}" "TOM_PACMAN_LOG=$PC/pacman.log" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" \
  TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/help_window.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "Help against stubs"

pass "s0-help"
