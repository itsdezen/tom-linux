#!/bin/bash
# S0 (modules) — `tom modules` with pretended pacman, systemctl and pkexec, the
# words of the window, and, where PySide6 is available, the modules in Install
# Software against stubs. The engine is the real one, in a temporary root.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PC=$TMP/pc MODULES=$TMP/modules FAKE_ROOT=$TMP/root PROJECT_ROOT
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/data" "$TMP/state" "$TMP/catalog" "$FAKE_ROOT/usr/share/applications" "$PC"

COMMANDS=(bin/tom-modules bin/tom-modules-{list,plan,add,remove,apply,transact})
for file in "${COMMANDS[@]}" lib/tom/modules.sh; do bash -n "$file"; done
if command -v shellcheck >/dev/null; then shellcheck --severity=warning -x "${COMMANDS[@]}" lib/tom/modules.sh; fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }

# util-linux is always there on Arch, but not where this may be developed.
if ! command -v flock >/dev/null; then
  if ! command -v perl >/dev/null; then
    skip "modules" "needs flock or perl"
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

# Installs whatever it is asked for, and "libshared" with it.
program pacman <<'EOL'
#!/bin/bash
echo "$*" >>"$PC/calls"
complain() { cat "$PC/problem" >&2; exit 1; }
verb=$1
names=()
while (($#)); do
  case "$1" in --print-format) shift ;; -*) ;; *) names+=("$1") ;; esac
  shift
done
case "$verb" in
  -Qq) cat "$PC/installed" ;;
  -Sp | -Rsp)
    [[ ! -s $PC/problem || -e $PC/later ]] || complain
    printf '%s|1.0-1|1048576|extra\n' "${names[@]}"
    [[ $verb == -Rsp ]] || grep -qx libshared "$PC/installed" || echo 'libshared|2.0-1|2048|core' ;;
  -Si) printf 'Installed Size  : %s\n' '10.00 MiB' ;;
  -S)
    printf 'resolving dependencies...\n\nPackages (%d) %s\n:: Retrieving packages...\n %s downloading...\n' "$((${#names[@]} + 1))" "${names[*]}" "${names[0]}-1.0-1-any"
    while [[ -e $PC/hold ]]; do sleep 0.05; done
    [[ ! -s $PC/problem ]] || complain
    printf 'installing %s...\n' libshared "${names[@]}"
    printf '%s\n' libshared "${names[@]}" >>"$PC/installed"
    echo ":: Running post-transaction hooks..." ;;
  -Rsup) printf '%s\n' "${names[@]}" | if [[ -e $PC/needsgit ]]; then grep -vx git; else cat; fi ;;
  -Qi) printf 'Name            : %s\nRequired By     : lazygit\n' "${names[@]}" ;;
  -Qdq | -Qqo) exit 1 ;;
  -Rnsu)
    [[ ! -s $PC/problem ]] || complain
    printf 'checking dependencies...\n'
    printf 'removing %s...\n' "${names[@]}"
    grep -vxF -f <(printf '%s\n' "${names[@]}") "$PC/installed" >"$PC/next"
    mv "$PC/next" "$PC/installed" ;;
  *) exit 1 ;;
esac
EOL
program systemctl <<'EOL'
#!/bin/bash
[[ $1 == --root=* ]] && shift
verb=$1
[[ $2 == --quiet ]] && shift
case "$verb" in
  is-enabled) grep -qx "$2" "$PC/services" ;;
  enable) [[ ! -e $PC/noservice ]] && echo "$2" >>"$PC/services" ;;
  disable) grep -vx "$2" "$PC/services" >"$PC/next"; mv "$PC/next" "$PC/services" ;;
  *) exit 1 ;;
esac
EOL
# Asks nobody, then does what tom-modules-transact does as root.
program pkexec <<'EOL'
#!/bin/bash
echo "$*" >>"$PC/asked"
while [[ -e $PC/asking ]]; do sleep 0.05; done
case "$(cat "$PC/answer" 2>/dev/null)" in
  no) echo "Error executing command as another user: Request dismissed" >&2; exit 126 ;;
esac
[[ $1 == "$PROJECT_ROOT/bin/tom-modules-transact" ]] || exit 1
TOM_PACKAGE_BACKEND=pacman TOM_SERVICE_BACKEND=systemctl exec "$PROJECT_ROOT/bin/tom-module-$2" "${@:3}"
EOL
program nmcli <<<'#!/bin/bash
echo full'
program uname <<<'#!/bin/bash
echo x86_64'
printf '%s\n' base hyprland >"$PC/installed"
: >"$PC/services"
: >"$PC/calls"

module() { mkdir -p "$MODULES/$1" && jq --arg id "$1" '{id: $id} + .' >"$MODULES/$1/module.json"; }
module core.desktop <<<'{"name": "Desktop", "description": "The desktop itself.", "hidden": true, "provides": ["desktop.core"], "packages": ["hyprland"]}'
module docker <<<'{"name": "Docker", "description": "Runs containers.", "category": "system", "provides": ["containers.engine"],
  "conflicts": ["podman"], "packages": ["docker"], "services": {"enable": ["docker.service"]}, "size": "~100 MB"}'
module podman <<<'{"name": "Podman", "description": "Runs containers without a service.", "category": "system", "provides": ["containers.engine"], "packages": ["podman"], "offline": false}'
module dev <<<'{"name": "Development", "description": "Editors and tools for programming.", "category": "work", "requires": ["core.desktop", "docker"],
  "packages": ["git", "neovim"], "fragments": ["fragments/env.d/10-dev.conf"], "recommended": true,
  "hooks": [{"event": "install", "script": "hooks/run.sh"}, {"event": "remove", "script": "hooks/run.sh"}]}'
module lab <<<'{"name": "Lab", "description": "Experiments in containers.", "requires": ["containers.engine"], "packages": ["lab"]}'
module magic <<<'{"name": "Magic", "description": "Needs what nobody has.", "requires": ["graphics.magic"], "packages": ["magic"]}'
mkdir -p "$MODULES/dev/fragments/env.d" "$MODULES/dev/hooks"
echo "EDITOR=nvim" >"$MODULES/dev/fragments/env.d/10-dev.conf"
# shellcheck disable=SC2016 # for the script
echo '[[ ! -e $PC/badscript ]]; echo "$TOM_MODULE_EVENT" >>"$PC/scripts"; [[ ! -e $PC/badscript ]]' >"$MODULES/dev/hooks/run.sh"
# What tom-repo-catalog-index knows about them.
cp testbed/fixtures/catalog/index.json "$TMP/catalog/index.json"
record() { printf '{"version":2,"modules":[%s],"packages":[],"fragments":[],"services":{"enabled":[],"disabled":[]}}\n' "$1" >"$TMP/state/modules.json"; }
record '"core.desktop"'
jq -n '{version: 1, modules: [
  {id: "docker", package_availability: [{package: "docker", architectures: ["x86_64"], versions: {}}]},
  {id: "dev", package_availability: [{package: "git", architectures: ["x86_64"], versions: {}}, {package: "neovim", architectures: ["aarch64"], versions: {}}]},
  {id: "podman", package_availability: [{package: "podman", architectures: ["x86_64"], versions: {}}]},
  {id: "ghost", name: "Ghost", package_availability: []}]}' >"$TMP/catalog/modules.json"

SYSTEM=(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_PKG_BACKEND -u TOM_PACKAGE_BACKEND -u TOM_SERVICE_BACKEND -u TOM_STATE_FILE "HOME=$TMP/home" "PATH=$TMP/bin:$PATH"
  "TOM_TARGET_ROOT=$FAKE_ROOT" "TOM_STATE_DIR=$TMP/state" "TOM_MODULES_DIR=$MODULES" "TOM_CATALOG_FILE=$TMP/catalog/index.json")
modules() { "${SYSTEM[@]}" bin/tom modules "$@"; }
plan() { modules plan "$@" --json; }
JOB=$TMP/home/.local/state/tom/catalog-job.json
state() { modules list --json | jq -r --arg id "$1" '.modules[] | select(.id == $id) | "\(.state) \(.selected)"'; }
until_job() {
  local _
  for _ in $(seq 100); do
    ! jq -e "$1" "$JOB" >/dev/null 2>&1 || return 0
    sleep 0.1
  done
  fail "the change never got to: $1 ($(cat "$JOB"))"
}
blocked() { # <label> <verb> <id> <kind> <part of the message>
  local answer
  answer=$(plan "$2" "$3")
  assert_eq "$(jq -r .blocked.kind <<<"$answer")" "$4" "$1"
  assert_contains "$(jq -r .blocked.message <<<"$answer")" "$5" "$1"
}

# --- looking changes nothing -----------------------------------------------------
assert_eq "$(modules list --json | jq -c '[.obstacle, .problem, (.modules | map(.id))]')" \
  '[null,null,["core.desktop","dev","docker","lab","magic","podman"]]' "only modules with a manifest exist"
assert_eq "$(modules list --json | jq -c '.modules | map(select(.offline) | .id)')" '["docker"]' "what Tom's own media carry for this kind of computer"
list=$(modules list)
assert_contains "$list" "dev                  available   work           Development" "the list to read"
[[ $list != *core.desktop* ]] || fail "parts of Tom itself are not offered"
assert_eq "$(TOM_MODULES_DIR=$PROJECT_ROOT/modules "${SYSTEM[@]}" TOM_MODULES_DIR="$PROJECT_ROOT/modules" bin/tom modules list --json | jq '.modules | length')" \
  "$(find modules -name module.json | wc -l | tr -d ' ')" "the shipped modules are read"
dev=$(plan add dev)
assert_eq "$(jq -c '[.blocked, .modules, (.packages | map([.name, .change])), .services, .files.add, .scripts]' <<<"$dev")" \
  '[null,{"add":["Docker"],"remove":[]},[["docker","add"],["git","add"],["libshared","add"],["neovim","add"]],{"enable":["docker.service"],"disable":[]},["/etc/tom/fragments/dev/env.d/10-dev.conf"],["Development"]]' "the plan names everything"
assert_eq "$(jq -c '[.download_bytes, .disk_bytes]' <<<"$dev")" '[3147776,10485760]' "and the sizes"
assert_contains "$(modules plan add dev)" "Turns on, from the next start: docker.service" "the plan to read"
blocked "nobody offers it" add magic needs 'Magic needs "graphics.magic", which no module of Tom offers yet.'
blocked "several offer it" add lab needs "Add one of these first: Docker and Podman."
blocked "nothing to remove" remove dev state "Development is not here."
assert_cmd_fails "a module that does not exist" modules plan add nope
assert_cmd_fails "a part of Tom itself" modules plan add core.desktop
assert_cmd_fails "a wrong verb" modules plan install dev
if grep -E '^-(S|Rnsu|D) ' "$PC/calls" || [[ -e $PC/asked || -e $JOB ]] || [[ $(jq -c .modules "$TMP/state/modules.json") != '["core.desktop"]' ]]; then fail "looking must change nothing"; fi
pass "looking changes nothing"

# --- adding and removing ------------------------------------------------------------
out=$(modules add dev </dev/null 2>&1) && fail "without an answer nothing may be added"
assert_contains "$out" "add --yes" "the question"
out=$(modules add --yes dev)
assert_contains "$out" "Development is added." "the outcome"
assert_eq "$(cat "$PC/asked")" "$PROJECT_ROOT/bin/tom-modules-transact add dev" "an administrator was asked"
assert_eq "$(state dev), $(state docker), $(state podman)" "installed true, installed false, available false" "chosen, brought along, and not here"
assert_eq "$(jq -c '[.kind, .verb, .phase, .problem]' "$JOB")" '["module","add","done",null]' "the record of it"
assert_eq "$("${SYSTEM[@]}" bin/tom catalog status)" "add module dev: done" "is the one of the catalog"
assert_eq "$(cat "$PC/services")" "docker.service" "services are on"
blocked "not twice" add dev state "already here"
blocked "what others need stays" remove docker needed "Docker is needed by Development, and so it stays."
blocked "modules that exclude each other" add podman conflict "Remove Docker first."
assert_eq "$(plan apply | jq -r .blocked.message)" "Nothing of your modules is missing." "nothing to repair"
assert_eq "$(plan remove dev | jq -c '[.modules.remove, (.packages | map(.name)), .services.disable, (.files.remove | length), .disk_bytes]')" \
  '[["Docker"],["docker","git","neovim"],["docker.service"],1,3145728]' "removing takes along what only it needed"

touch "$PC/needsgit"
assert_eq "$(plan remove dev | jq -c '[(.packages | map(.name)), .kept]')" '[["docker","neovim"],[{"name":"git","needed_by":["lazygit"]}]]' "what something else needs stays"
assert_contains "$(modules plan remove dev)" "= git stays, needed by lazygit" "and the plan to read says why"
rm "$PC/needsgit"

grep -vx git "$PC/installed" >"$PC/next" && mv "$PC/next" "$PC/installed"
assert_eq "$(state dev), $(state docker)" "incomplete true, installed false" "a module without one of its packages"
assert_eq "$(plan apply | jq -c '[.name, (.packages | map([.name, .change]))]')" '["Your modules",[["git","add"]]]' "what repairing does"
assert_contains "$(modules apply --yes)" "Your modules are repaired." "repairing"
rm "$FAKE_ROOT/etc/tom/fragments/dev/env.d/10-dev.conf"
assert_eq "$(state dev)" "incomplete true" "a module without one of its files"
modules apply --yes >/dev/null
assert_eq "$(state dev)" "installed true" "it is whole again"
assert_contains "$(modules remove --yes dev)" "Development is removed." "removing it"
assert_eq "$(state dev), $(state docker)" "available false, available false" "with what it brought along"
assert_eq "$(cat "$PC/scripts" | tr '\n' ' ')" "install remove " "its scripts ran once each"
grep -qx hyprland "$PC/installed" || fail "Tom itself must stay"
# A computer where nobody wrote down what belongs to Tom.
cp "$TMP/state/modules.json" "$TMP/good"
record ""
modules add --yes dev >/dev/null
blocked "nothing may take Tom itself along" remove dev core "a part of Tom itself would go with it: Desktop."
assert_cmd_fails "not even in a terminal" modules remove --yes dev
"${SYSTEM[@]}" TOM_PACKAGE_BACKEND=pacman TOM_SERVICE_BACKEND=systemctl bin/tom module remove dev >/dev/null
printf '%s\n' hyprland >>"$PC/installed"
cp "$TMP/good" "$TMP/state/modules.json"
rm "$PC/scripts"

# --- one at a time, with apps, too ----------------------------------------------------
out=$(modules add --yes --if-plan 1 dev 2>&1) && fail "a plan nobody agreed to must be refused"
assert_contains "$out" "different by now" "the refusal"
touch "$PC/asking" "$PC/hold"
modules add --yes --background --if-plan "$(plan add docker | jq -r .digest)" docker
until_job '.phase == "waiting"'
out=$("${SYSTEM[@]}" bin/tom catalog install --yes inkscape 2>&1) && fail "two changes at once"
assert_contains "$out" "something else is being installed or removed" "one at a time"
rm "$PC/asking"
until_job '.phase == "downloading" and .step == 1'
rm "$PC/hold"
until_job '.phase == "done"'
modules remove --yes docker >/dev/null

# --- what can go wrong -------------------------------------------------------------------
fails() { # <label> <id> <kind> <part of the message>
  local out
  out=$(modules add --yes "$2" 2>&1) && fail "$1: this must fail"
  assert_eq "$(jq -r '[.phase, .problem.kind] | @json' "$JOB")" "[\"failed\",\"$3\"]" "$1"
  assert_contains "$out" "$4" "$1"
  assert_eq "$(state "$2")" "available false" "$1: nothing is left"
}
echo no >"$PC/answer"
status=0
modules add --yes docker >/dev/null 2>&1 || status=$?
assert_eq "$status $(jq -r .phase "$JOB")" "2 cancelled" "a closed permission dialog"
rm "$PC/answer"
touch "$PC/noservice"
fails "a service that cannot be turned on" docker service "docker.service could not be turned on"
rm "$PC/noservice"
touch "$PC/badscript"
fails "a script that fails" dev script "the changes were undone"
rm "$PC/badscript"
touch "$PC/later"
echo "error: failed retrieving file 'x.pkg.tar.zst' from mirror : Could not resolve host: mirror" >"$PC/problem"
fails "no servers" docker offline "could not be reached"
rm "$PC/later"
echo "error: target not found: docker" >"$PC/problem"
blocked "a package that is not there" add docker lists "not in the package lists of this computer: docker."
: >"$PC/problem"
mkdir -p "$FAKE_ROOT/etc/tom/fragments/dev/env.d"
echo mine >"$FAKE_ROOT/etc/tom/fragments/dev/env.d/10-dev.conf"
blocked "a file of someone else" add dev file "10-dev.conf is in the way"
rm "$FAKE_ROOT/etc/tom/fragments/dev/env.d/10-dev.conf"
cp "$TMP/state/modules.json" "$TMP/good"
jq '.modules = ["old"]' "$TMP/good" >"$TMP/state/modules.json"
assert_eq "$(modules list --json | jq -r .problem)" 'The module "old" was added before, but this version of Tom does not have it.' "a module that Tom no longer has"
blocked "which keeps others from changing" add docker gone '"old" was added before'
echo '{broken' >"$TMP/state/modules.json"
assert_cmd_fails "a damaged record" modules list
cp "$TMP/good" "$TMP/state/modules.json"

# --- the pretended backends, and the part for root ------------------------------------------
mkdir "$TMP/mock" && cp "$TMP/good" "$TMP/mock/modules.json"
MOCK=("${SYSTEM[@]}" TOM_PACKAGE_BACKEND=mock TOM_STATE_DIR="$TMP/mock")
assert_contains "$("${MOCK[@]}" bin/tom modules add --yes dev)" "Development is added." "the pretended package manager"
assert_eq "$(cat "$TMP/mock/mock-services.txt")" "docker.service" "and services"
"${MOCK[@]}" bin/tom modules remove --yes dev >/dev/null
if ((EUID != 0)); then assert_cmd_fails "only root may change the system" bin/tom-modules-transact add dev; fi
grep -q '^exec /usr/bin/env -i ' bin/tom-modules-transact || fail "root must not take over the environment of its caller"
grep -q '/usr/share/tom/bin/tom-modules-transact' shell/polkit/org.tom.catalog.policy || fail "the permission has words of its own"

# --- the window without its shell -----------------------------------------------------------
if command -v node >/dev/null; then
  LIST=$(modules list --json) PLAN=$dev node <<'EOL' || fail "module model"
const assert = require("assert/strict")
const model = name => require(`${process.env.PROJECT_ROOT}/shell/models/${name}.js`)
const Catalog = model("CatalogModel"), Search = model("SearchModel"), App = model("AppModel"), { size } = model("SystemModel"), { GLYPHS } = model("Glyphs")
const schema = require(`${process.env.PROJECT_ROOT}/modules/schema/module.schema.json`)
assert.deepEqual(Catalog.MODULE_CATEGORIES.map(item => item.id).sort(), [...schema.properties.category.enum].sort(), "every category has a name")
for (const item of Catalog.MODULE_CATEGORIES) assert.ok(GLYPHS[item.glyph], item.glyph)

const all = Catalog.modules(JSON.parse(process.env.LIST)), get = id => Catalog.find(all, id)
const as = (id, state, selected) => all.map(item => item.id === id ? { ...item, state, selected } : item)
const list = (modules, place, query) => Catalog.list([], modules, place, query, Search.rank, App.fold).map(item => item.id)
assert.deepEqual(Catalog.modules(null), [])
assert.deepEqual(list(all, "modules", ""), ["dev", "docker", "lab", "magic", "podman"], "hidden ones are left out")
assert.deepEqual(list(as("podman", "installed", true), "modules", "")[0], "podman", "what is here comes first")
assert.deepEqual(list(all, "all", ""), [], "a module is no app")
assert.deepEqual(list(all, "all", "neovim"), ["dev"], "found by what is in it")
assert.deepEqual(Catalog.places([], all, "all").map(row => [row.id, row.count]), [["all", 0], ["modules", 5]])
assert.deepEqual(Catalog.places([], [], "all").map(row => row.id), ["all"], "no modules, no place for them")
assert.deepEqual(Catalog.places([], [], "modules").map(row => row.id), ["all", "modules"], "unless one is sent there")

const facts = (id, modules, plan) => Object.fromEntries(Catalog.moduleFacts(Catalog.find(modules, id), modules, plan, size).map(row => [row.title, row]))
let dev = facts("dev", all, null)
assert.equal(dev.Needs.value, "Docker, which is added with it")
assert.equal(dev.Needs.link, "docker")
assert.equal(dev["Settings files"].value, "/etc/tom/fragments/dev/env.d/10-dev.conf")
assert.equal(facts("lab", all, null).Needs.value, "One of Docker and Podman")
assert.equal(facts("magic", all, null).Needs.value, "graphics.magic, which no module offers yet")
assert.equal(facts("podman", all, null)["Not together with"].link, "docker", "whoever of them says so")
assert.equal(facts("docker", all, null)["Space on the disk"].value, "~100 MB", "an estimate until pacman says")
assert.equal(facts("dev", all, JSON.parse(process.env.PLAN))["Space on the disk"].value, "10 MiB")
assert.ok(!Object.values(dev).some(row => /undefined|null/.test(row.value)))

const both = as("docker", "installed", false).map(item => item.id === "dev" ? { ...item, state: "installed", selected: true } : item)
assert.match(Catalog.moduleNote(Catalog.find(both, "docker"), both), /came with Development/)
assert.equal(Catalog.moduleNote(get("docker"), all), "")
assert.deepEqual(["dev", "docker", "podman"].map(id => Catalog.verb(Catalog.find(both, id))), ["remove", "", "add"])

const plan = JSON.parse(process.env.PLAN), question = Catalog.question(plan, size)
assert.deepEqual([question.title, question.accept, question.danger], ["Add Development?", "Add", false])
const said = question.points.join(" ")
for (const part of ["Also adds Docker", "Installs 4 packages", "Downloads 3 MiB", "turns on docker.service", "scripts of Development"]) assert.ok(said.includes(part), part + ": " + said)
assert.deepEqual([question.packages.length, question.packages[4]], [5, "Add file /etc/tom/fragments/dev/env.d/10-dev.conf"], "the list has everything")
const kept = { ...plan, verb: "remove", kept: [{ name: "fcitx5", needed_by: ["libime", "other"] }] }
assert.ok(Catalog.question(kept, size).points.includes("fcitx5 stays: it is needed by libime and other."), "what stays, and why")
assert.equal(Catalog.question({ ...plan, verb: "apply", id: "", name: "Your modules" }, size).title, "Repair your modules?")
const job = (verb, name, more) => ({ key: "1", kind: "module", verb, name, phase: "done", ended_at: "x", ...more })
assert.equal(Catalog.jobTitle(job("add", "Lab")), "Lab is added")
assert.equal(Catalog.jobTitle(job("apply", "Your modules")), "Your modules are repaired")
assert.equal(Catalog.jobTitle(job("apply", "Your modules", { ended_at: null })), "Repairing your modules")
EOL
  pass "modules, their facts and the question"
else
  skip "modules, their facts and the question" "node not found"
fi

# --- run -----------------------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "Modules against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
rm "$JOB"
rm -f "$PC/services" "$PC/scripts"
printf '%s\n' base hyprland >"$PC/installed"
touch "$PC/services" "$PC/calls"
cp "$TMP/good" "$TMP/state/modules.json"
"${SYSTEM[@]}" USER=ada XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" \
  TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/modules_window.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "Modules against stubs"

pass "s0-modules-ui"
