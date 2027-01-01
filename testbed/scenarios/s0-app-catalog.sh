#!/bin/bash
# S0 (app catalog) — `tom catalog` with pretended package managers, the search
# and words of the window, and, where PySide6 is available, the Install Software
# window and the permission dialog against stubs. Nothing here can reach the
# real package manager: pacman, pkexec and stdbuf are stand-ins in PATH.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/data" "$TMP/root/usr/share/applications" "$TMP/run"

COMMANDS=(bin/tom-catalog bin/tom-catalog-{list,plan,status,install,remove,transact})
for file in "${COMMANDS[@]}" lib/tom/catalog-jobs.sh; do bash -n "$file"; done
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x "${COMMANDS[@]}" lib/tom/catalog-jobs.sh
fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }

# util-linux is always there on Arch, but not where this may be developed.
if ! command -v flock >/dev/null; then
  if ! command -v perl >/dev/null; then
    skip "app catalog" "needs flock or perl"
    exit 0
  fi
  program flock <<'EOL'
#!/usr/bin/perl
use Fcntl ":flock";
my $fd = $ARGV[-1];
open(my $file, ">>&=", $fd) or die;
for (0 .. 10) { exit 0 if flock($file, LOCK_EX | LOCK_NB); select(undef, undef, undef, 0.1) }
exit 1;
EOL
fi

# What pacman 7.1 prints for these, without a terminal. $PC holds its answers.
export PC=$TMP/pc FAKE_ROOT=$TMP/root PROJECT_ROOT
mkdir -p "$PC"
: >"$PC/calls"
program pacman <<'EOL'
#!/bin/bash
echo "$*" >>"$PC/calls"
complain() { cat "$PC/problem" >&2; exit 1; }
case "$1" in
  -Qq) cat "$PC/installed" ;;
  -Sp | -Rsp)
    [[ ! -s $PC/problem || -e $PC/later ]] || complain
    if [[ $1 == -Sp ]]; then
      printf '%s\n' 'libcat|2.0-1|1048576|extra' 'zlib|1.4-1|2048|core' 'inkscape|1.5-1|5242880|extra'
    else
      printf '%s\n' 'inkscape|1.5-1|104857600|' 'libcat|2.0-1|5242880|'
    fi ;;
  -Si) printf 'Installed Size  : %s\n' '100.00 MiB' '512.00 KiB' '5.00 MiB' ;;
  -S)
    echo "resolving dependencies..."
    echo
    echo "Packages (3) libcat-2.0-1  zlib-1.4-1  inkscape-1.5-1"
    echo ":: Retrieving packages..."
    echo " libcat-2.0-1-any downloading..."
    while [[ -e $PC/hold ]]; do sleep 0.05; done
    [[ ! -s $PC/problem ]] || complain
    echo "checking keyring..."
    echo "installing libcat..."
    echo "upgrading zlib..."
    echo "installing inkscape..."
    echo ":: Running post-transaction hooks..."
    printf '%s\n' libcat inkscape >>"$PC/installed"
    [[ -e $PC/noentry ]] ||
      printf '[Desktop Entry]\nType=Application\nName=Inkscape\nExec=inkscape\n' >"$FAKE_ROOT/usr/share/applications/inkscape.desktop" ;;
  -Rns)
    [[ ! -s $PC/problem ]] || complain
    echo "checking dependencies..."
    echo "removing inkscape..."
    echo "removing libcat..."
    grep -vx -e inkscape -e libcat "$PC/installed" >"$PC/next"
    mv "$PC/next" "$PC/installed"
    rm -f "$FAKE_ROOT/usr/share/applications/inkscape.desktop" ;;
  *) exit 1 ;;
esac
EOL
# Asks nobody, then does what tom-catalog-transact does as root.
program pkexec <<'EOL'
#!/bin/bash
echo "$*" >>"$PC/asked"
while [[ -e $PC/asking ]]; do sleep 0.05; done
case "$(cat "$PC/answer" 2>/dev/null)" in
  no) echo "Error executing command as another user: Request dismissed" >&2; exit 126 ;;
  nobody) echo "Error executing command as another user: Not authorized" >&2; exit 127 ;;
esac
[[ $1 == "$PROJECT_ROOT/bin/tom-catalog-transact" ]] || exit 1
TOM_PACKAGE_BACKEND=pacman exec "$PROJECT_ROOT/bin/tom-app-$2" "$3"
EOL
program nmcli <<<'#!/bin/bash
cat "$PC/connectivity" 2>/dev/null || echo full'
printf '%s\n' base zlib >"$PC/installed"

SYSTEM=(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_PKG_BACKEND -u TOM_PACKAGE_BACKEND -u TOM_STATE_DIR "HOME=$TMP/home" "PATH=$TMP/bin:$PATH"
  "TOM_TARGET_ROOT=$FAKE_ROOT" "TOM_CATALOG_FILE=$PROJECT_ROOT/testbed/fixtures/catalog/index.json")
catalog() { "${SYSTEM[@]}" bin/tom catalog "$@"; }
JOB=$TMP/home/.local/state/tom/catalog-job.json
job() { jq -r "$1" "$JOB"; }
state() { catalog list --json | jq -r --arg id "$1" '.apps[] | select(.id == $id) | .state'; }
until_job() {
  local _
  for _ in $(seq 100); do
    ! jq -e "$1" "$JOB" >/dev/null 2>&1 || return 0
    sleep 0.1
  done
  fail "the change never got to: $1 ($(cat "$JOB"))"
}

# --- looking changes nothing -----------------------------------------------------
assert_eq "$(catalog list --json | jq -c '[.backend, .obstacle, (.apps | map([.id, .state, .category]))]')" \
  '["pacman",null,[["inkscape","available","graphics"],["thunderbird","available","network"]]]' "the list"
assert_contains "$(catalog list)" "inkscape             available" "the list to read"
assert_eq "$(catalog status)" "No app has been installed or removed here yet." "no change so far"
assert_eq "$("${SYSTEM[@]}" TOM_CATALOG_FILE="$PROJECT_ROOT/catalog/index.json" bin/tom catalog list --json | jq -c '.apps | map(.id)')" \
  "$(jq -c '.apps | map(.id)' catalog/index.json)" "the shipped catalog is read"
plan=$(catalog plan install inkscape --json)
assert_eq "$(jq -c '[.blocked, .download_bytes, .disk_bytes, (.packages | map([.name, .change]))]' <<<"$plan")" \
  '[null,6293504,110624768,[["inkscape","add"],["libcat","add"],["zlib","update"]]]' "the plan"
assert_contains "$(catalog plan install inkscape)" "Download: 6 MiB" "the plan to read"
assert_eq "$(catalog plan remove inkscape --json | jq -r .blocked.message)" "Inkscape is not installed." "nothing to remove"
assert_cmd_fails "an app that is not in the catalog" catalog plan install nope
assert_cmd_fails "a wrong verb" catalog plan update inkscape
if grep -E '^-(S|Rns) ' "$PC/calls" || [[ -e $PC/asked || -e $TMP/home/.local ]]; then fail "looking must change nothing"; fi
pass "looking changes nothing"

# --- one change ------------------------------------------------------------------
out=$(catalog install inkscape </dev/null 2>&1) && fail "without an answer nothing may be installed"
assert_contains "$out" "add --yes" "the question"
assert_eq "$(state inkscape)" "available" "still not installed"
out=$(catalog install --yes inkscape)
assert_contains "$out" "+ libcat 2.0-1" "what changes"
assert_contains "$out" "Inkscape is installed." "the outcome"
assert_eq "$(cat "$PC/asked")" "$PROJECT_ROOT/bin/tom-catalog-transact install inkscape" "an administrator was asked"
assert_eq "$(state inkscape)" "installed" "the app is there"
assert_eq "$(job '[.phase, .step, .steps, .problem] | @json')" '["done",3,3,null]' "the record of it"
assert_eq "$(catalog plan install inkscape --json | jq -r .blocked.message)" "Inkscape is already installed." "it is not installed twice"
assert_eq "$(catalog plan remove inkscape --json | jq -c '[.disk_bytes, (.packages | map(.change))]')" '[110100480,["remove","remove"]]' "what removing it would do"
assert_contains "$(catalog remove --yes inkscape)" "Inkscape is removed." "removing it"
assert_eq "$(state inkscape)" "available" "it can be installed again"

# --- in the background, one at a time ----------------------------------------------
digest=$(jq -r .digest <<<"$plan")
out=$(catalog install --yes --if-plan 1 inkscape 2>&1) && fail "a plan nobody agreed to must be refused"
assert_contains "$out" "different by now" "the refusal"
touch "$PC/asking" "$PC/hold"
catalog install --yes --background --if-plan "$digest" inkscape
until_job '.phase == "waiting"'
out=$(catalog remove --yes thunderbird 2>&1) && fail "two changes at once"
assert_contains "$out" "something else is being installed or removed" "one at a time"
rm "$PC/asking"
until_job '.phase == "downloading" and .step == 1 and .steps == 3'
assert_eq "$(catalog status)" "install inkscape: downloading (1 of 3)" "how far it is"
rm "$PC/hold"
until_job '.phase == "done"'
pass "a change in the background reports its progress"
catalog remove --yes inkscape >/dev/null

# One that nobody works on any more.
jq -c '. + {phase: "installing", ended_at: null}' "$JOB" >"$TMP/cut" && cp "$TMP/cut" "$JOB"
assert_eq "$(catalog status --json | jq -c '[.phase, .problem.kind]')" '["failed","interrupted"]' "an interrupted change ends"
echo '{broken' >"$JOB"
assert_eq "$(catalog status --json)" "null" "a damaged record"

# --- what can go wrong ---------------------------------------------------------------
echo no >"$PC/answer"
status=0
out=$(catalog install --yes inkscape 2>&1) || status=$?
assert_eq "$status $(job .phase)" "2 cancelled" "a closed permission dialog"
fails() { # <label> <kind> <part of the message>
  local out
  out=$(catalog install --yes inkscape 2>&1) && fail "$1: this must fail"
  assert_eq "$(job '[.phase, .problem.kind] | @json')" "[\"failed\",\"$2\"]" "$1"
  assert_contains "$out" "$3" "$1"
}
echo nobody >"$PC/answer"
fails "nobody to ask for permission" permission "which was not given"
rm "$PC/answer"
touch "$PC/later"
echo "error: failed retrieving file 'x.pkg.tar.zst' from mirror : Could not resolve host: mirror" >"$PC/problem"
fails "no servers" offline "could not be reached"
echo none >"$PC/connectivity"
fails "no connection" offline "This computer is offline"
echo "error: failed retrieving file 'x.pkg.tar.zst' from mirror : The requested URL returned error: 404" >"$PC/problem"
fails "old package lists" lists "Install the updates first"
echo "error: failed to init transaction (unable to lock database)" >"$PC/problem"
fails "another package manager" busy "has finished"
echo "error: Partition / too full: 9 blocks needed, 1 blocks free
error: not enough free disk space" >"$PC/problem"
fails "a full disk" space "free space"
assert_contains "$(job .problem.output)" "Partition / too full" "the details keep what pacman said"
echo "error: something new" >"$PC/problem"
fails "anything else" failed "Inkscape could not be installed."
rm "$PC/later"
echo "error: target not found: inkscape" >"$PC/problem"
assert_eq "$(catalog plan install inkscape --json | jq -c '[.blocked.kind, .packages]')" '["lists",[]]' "a package that is not there"
: >"$PC/problem"
touch "$PC/noentry"
fails "a package without an app" entry "removed again"
rm "$PC/noentry"
assert_eq "$(state inkscape)" "available" "after which nothing is left"
catalog install --yes inkscape >/dev/null
printf '%s\n' "error: failed to prepare transaction (could not satisfy dependencies)" \
  ":: removing inkscape breaks dependency 'inkscape' required by tom-draw" >"$PC/problem"
assert_eq "$(catalog plan remove inkscape --json | jq -r .blocked.message)" "Inkscape is needed by tom-draw, and so it stays." "an app that others need"
: >"$PC/problem"
rm "$FAKE_ROOT/usr/share/applications/inkscape.desktop"
assert_eq "$(state inkscape)" "incomplete" "a package whose app is missing"
catalog remove --yes inkscape >/dev/null

# --- without pacman, and the pretended one of tom app -----------------------------------
mkdir -p "$TMP/less"
for name in bash env dirname jq sed cat sort find grep mktemp cut cksum rm head tr awk; do ln -s "$(command -v "$name")" "$TMP/less/$name"; done
out=$("${SYSTEM[@]}" PATH="$TMP/less" bash bin/tom-catalog-list --json)
assert_eq "$(jq -r .backend <<<"$out")" "none" "no package manager is not a pretended one"
assert_contains "$out" "has no pacman" "why nothing can be installed"
MOCK=("${SYSTEM[@]}" TOM_PACKAGE_BACKEND=mock TOM_STATE_DIR="$TMP/mock" TOM_MOCK_PAYLOADS_DIR="$PROJECT_ROOT/testbed/fixtures/catalog/payloads")
assert_contains "$("${MOCK[@]}" bin/tom catalog install --yes thunderbird)" "Thunderbird is installed." "the pretended package manager"
"${MOCK[@]}" bin/tom catalog remove --yes thunderbird >/dev/null

# --- the part for root --------------------------------------------------------------------
if ((EUID != 0)); then assert_cmd_fails "only root may change the system" bin/tom-catalog-transact install inkscape; fi
grep -q '^exec /usr/bin/env -i ' bin/tom-catalog-transact || fail "root must not take over the environment of its caller"
pass "the environment is not handed to root"

# --- the window without its shell -----------------------------------------------------------
if grep -nE 'Process|execDetached|FileView|setText' shell/catalog/*.qml; then fail "the window only draws; programs belong to services"; fi
if command -v node >/dev/null; then
  node <<'EOL' || fail "catalog model"
const assert = require("assert/strict")
const model = name => require(`${process.env.PROJECT_ROOT}/shell/models/${name}.js`)
const Catalog = model("CatalogModel"), Search = model("SearchModel"), App = model("AppModel"), { size } = model("SystemModel")
const Permission = model("PermissionModel"), { GLYPHS } = model("Glyphs")
const schema = require(`${process.env.PROJECT_ROOT}/catalog/schema/catalog.schema.json`)
assert.deepEqual(Catalog.CATEGORIES.map(item => item.id).sort(), [...schema.properties.apps.items.properties.category.enum].sort(), "every category has a name")
for (const item of Catalog.CATEGORIES) assert.ok(GLYPHS[item.glyph], item.glyph)

const app = (id, category, state, more) => ({ id, name: id[0].toUpperCase() + id.slice(1), description: "", package: id, desktop: `org.x.${id}.desktop`, category, state, size: null, source: null, offline: false, recommended: false, ...more })
const apps = [app("zebra", "graphics", "available", { recommended: true }), app("ant", "graphics", "installed"), app("bee", "nonsense", "incomplete")]
assert.deepEqual(Catalog.places(apps).map(row => [row.id, row.count]), [["all", 3], ["installed", 2], ["graphics", 2], ["other", 1]])
assert.deepEqual(Catalog.places([]).map(row => row.id), ["all"])
const list = (place, query) => Catalog.list(apps, [], place, query, Search.rank, App.fold).map(item => item.id)
assert.deepEqual(list("all", ""), ["zebra", "ant", "bee"], "recommended first")
assert.deepEqual(list("installed", " "), ["ant", "bee"])
assert.deepEqual(list("graphics", "BE"), ["bee"], "a search looks everywhere")
assert.deepEqual(list("all", "drawing"), ["zebra", "ant"], "by what it is for")
assert.equal(Catalog.entryId(apps[0]), "org.x.zebra")

const plan = { verb: "install", id: "ant", name: "Ant", package: "ant", blocked: null, download_bytes: 0, disk_bytes: 2048,
  packages: [{ name: "ant", version: "1", change: "add" }, { name: "lib", version: "2", change: "update" }] }
assert.equal(Catalog.alongside(plan), "Also updates 1 package.")
const question = Catalog.question(plan, size)
assert.deepEqual([question.title, question.danger, question.packages], ["Install Ant?", false, ["Install ant 1", "Update lib 2"]])
assert.ok(!question.points.some(point => /undefined|null|Downloads/.test(point)), question.points.join())
assert.ok(Catalog.question({ ...plan, verb: "remove" }, size).danger)
assert.ok(!question.points.some(point => /AUR/.test(point)), "nothing is built")
assert.ok(Catalog.question({ ...plan, built: ["ant", "lib"] }, size).points.some(point => /^Builds ant and lib on this computer from the AUR/.test(point)), "what is built is said before")
assert.deepEqual(Catalog.facts(app("ant", "graphics", "available", { size: "~5 MB" }), null, size).map(row => row.value), ["Graphics", "~5 MB"], "an estimate until pacman says")

assert.equal(Catalog.job("{}"), null)
const job = (phase, more) => ({ key: "1", verb: "install", id: "ant", name: "Ant", phase, step: 2, steps: 4, ended_at: null, problem: null, ...more })
assert.equal(Catalog.jobDetail(job("installing")), "Installing package 2 of 4")
assert.equal(Catalog.jobDetail(job("downloading", { step: 5 })), "Downloading", "nothing like 5 of 4")
assert.equal(Catalog.jobDetail(job("building")), "Building package 2 of 4")
assert.equal(Catalog.fraction(job("building")), -1, "nobody knows how long a build takes")
assert.equal(Catalog.jobDetail(job("something new")), "Working")
const parts = [["downloading", 1], ["downloading", 4], ["checking", 0], ["installing", 1], ["installing", 4], ["finishing", 4]].map(([phase, step]) => Catalog.fraction(job(phase, { step })))
assert.deepEqual(parts, [...parts].sort((a, b) => a - b), "progress never goes back")
assert.ok(parts.every(part => part >= 0 && part < 1) && Catalog.fraction(job("waiting")) === -1)
assert.equal(Catalog.jobTitle(job("failed", { ended_at: "x", verb: "remove" })), "Ant could not be removed")

const root = { string: "root", isGroup: false }, ada = { string: "ada", isGroup: false }
assert.equal(Permission.person([root, { string: "ada", isGroup: true }, ada], "ada"), ada)
assert.equal(Permission.person([root], "ada"), root)
assert.equal(Permission.person([], "ada"), null)
assert.equal(Permission.placeholder("Password: ", "Ada"), "Password of Ada")
assert.equal(Permission.placeholder("One-time code:", "Ada"), "One-time code")
assert.equal(Permission.hint({ failed: true, supplementaryMessage: "" }, true).problem, false)
EOL
  pass "categories, search and words"
else
  skip "categories, search and words" "node not found"
fi

# --- run -----------------------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "Install Software against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
rm "$JOB"
# The mock backend tidies up empty directories.
mkdir -p "$FAKE_ROOT/usr/share/applications"
printf '%s\n' base zlib >"$PC/installed"
: >"$PC/problem"
: >"$PC/calls"
cp testbed/fixtures/catalog/index.json "$TMP/index.json"
"${SYSTEM[@]}" USER=ada TOM_CATALOG_FILE="$TMP/index.json" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" \
  TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/catalog_window.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "Install Software against stubs"

pass "s0-app-catalog"
