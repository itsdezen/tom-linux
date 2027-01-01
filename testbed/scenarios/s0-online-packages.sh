#!/bin/bash
# S0 (online packages) — building from the AUR, `tom pkg aur-add`, and modules and
# apps that need the internet, against a pacman that knows dependencies and
# stand-ins for the AUR, git, makepkg, gpg and NetworkManager. Nothing here can
# reach the network or the real package manager.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

if ((EUID == 0)); then
  skip "online packages" "root builds as tom-build and ignores the test directory"
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "${TMP:?}"' EXIT

# The parts have nothing in common but the stand-ins, so they run side by side.
part=${1:-}
if [[ -z $part ]]; then
  failed=0
  for part in build trouble modules apps; do
    bash "$PROJECT_ROOT/testbed/scenarios/s0-online-packages.sh" "$part" >"$TMP/$part" 2>&1 &
    echo "$!" >"$TMP/$part.pid"
  done
  for part in build trouble modules apps; do
    wait "$(cat "$TMP/$part.pid")" || failed=1
    cat "$TMP/$part"
  done
  ((!failed)) || fail "online packages"
  pass "s0-online-packages"
  exit 0
fi

export PC=$TMP/pc PROJECT_ROOT
mkdir -p "$TMP/bin" "$PC" "$TMP/home" "$TMP/root/usr/share/applications" "$TMP/state"

for file in lib/tom/online.sh bin/tom-pkg-aur-add; do bash -n "$file"; done
if command -v shellcheck >/dev/null; then shellcheck --severity=warning -x lib/tom/online.sh bin/tom-pkg-aur-add; fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
{
  echo "#!$(command -v python3)"
  cat <<'EOF_PACMAN'
import json, os, re, sys
from pathlib import Path

pc = Path(os.environ["PC"])
lists = {"base": [], "base-devel": [], "git": [], "libone": [], "libcore": [], "cmake": ["libcmake"], "libcmake": [], "plain": [],
         "provider": []}
provides = {"virtual": "provider"}
aur = {"app": ["libone", "part", "virtual"], "part": [], "tool": [], "pair-a": ["pair-b"], "pair-b": [], "lone": []}
if (pc / "carried").exists():
    lists["app"] = []
needs = {**aur, **lists}
db = json.loads((pc / "db").read_text())
args = sys.argv[1:]
with open(pc / "calls", "a") as log:
    log.write("pacman " + " ".join(args) + "\n")
verb, names, skip = args[0], [], False
for arg in args[1:]:
    if skip or arg == "--print-format":
        skip = not skip
    elif not arg.startswith("-"):
        names.append(arg)
bare = lambda name: re.split("[<>=]", name)[0]
there = lambda name: bare(name) in db or provides.get(bare(name)) in db
entry = Path(os.environ["TOM_TARGET_ROOT"]) / "usr/share/applications/app.desktop"


def fail(text):
    print("error: " + text, file=sys.stderr)
    sys.exit(1)


def install(name, reason):
    name = provides.get(name, name)
    for need in needs[name]:
        if not there(need):
            install(need, "dependency")
    if name not in db:
        print(f"installing {name}...")
        db[name] = reason


def needing(name, gone=()):
    return [other for other in db if other not in gone
            and any(provides.get(need, need) == name for need in needs[other])]


reason = "dependency" if "--asdeps" in args else "explicit"
if verb == "-Qq":
    print("\n".join(sorted(db)))
elif verb == "-Slq":
    print("\n".join(sorted(lists)))
elif verb == "-T":
    missing = [name for name in names if not there(name) or name == "libcore>=2"]
    print("\n".join(missing))
    sys.exit(127 if missing else 0)
elif verb == "-Sp":
    lost = [name for name in names if provides.get(name, name) not in lists]
    for name in lost:
        print("error: target not found: " + name, file=sys.stderr)
    if lost:
        sys.exit(1)
    for name in names:
        print(f"{provides.get(name, name)}|1-1|1024|extra")
elif verb == "-Si":
    print("Installed Size  : 1.00 MiB")
elif verb == "-S":
    if (pc / "full").exists():
        fail("not enough free disk space")
    for name in names:
        if provides.get(name, name) not in lists:
            fail("target not found: " + name)
        install(name, reason)
elif verb == "-Qqp":
    print(Path(names[0]).read_text().strip())
elif verb == "-U":
    for path in names:
        name = Path(path).read_text().strip()
        if "/ready/" not in path:
            fail("not a copy that only root can change: " + path)
        for need in needs[name]:
            if not there(need) and need not in [Path(other).read_text().strip() for other in names]:
                fail("unable to satisfy dependency " + need)
        db.setdefault(name, reason)
        if name == "app" and not (pc / "noentry").exists():
            entry.parent.mkdir(parents=True, exist_ok=True)
            entry.write_text("[Desktop Entry]\nExec=app\n")
elif verb == "-D":
    for name in names:
        db[name] = "explicit" if args[1] == "--asexplicit" else "dependency"
elif verb in ("-Qdttq", "-Qdq"):
    found = sorted(name for name in db if db[name] == "dependency" and (verb == "-Qdq" or not needing(name)))
    print("\n".join(found))
    sys.exit(not found)
elif verb in ("-Rn", "-Rns", "-Rnsu", "-Rsup", "-Rsp"):
    gone = set(names)
    while "s" in verb:
        more = {need for name in gone for need in map(lambda n: provides.get(n, n), needs[name])
                if db.get(need) == "dependency" and need not in gone and not needing(need, gone)}
        if not more:
            break
        gone |= more
    if "p" in verb:
        print("\n".join(name if "%n" in args else name + "|1-1|1024|" for name in sorted(gone)))
    else:
        for name in gone:
            del db[name]
            if name == "app":
                entry.unlink(missing_ok=True)
elif verb == "-Qi":
    print("Required By     : None")
else:
    fail("unexpected: " + " ".join(args))
(pc / "db").write_text(json.dumps(db))
EOF_PACMAN
} | program pacman

# The AUR: what it answers, and what it has to clone.
jq -n 'def p(n; b; d; m): {Name: n, PackageBase: b, Version: "1.0-1", Depends: d, MakeDepends: m};
  [p("app"; "app"; ["libone>=1", "part", "virtual"]; ["cmake", "tool", "libcore"]), p("part"; "part"; []; ["tool"]), p("tool"; "tool"; []; []),
   p("pair-a"; "pair"; ["pair-b=1.0"]; []), p("pair-b"; "pair"; []; []), p("lone"; "lone"; []; []),
   p("wants-ghost"; "wants-ghost"; ["ghost"]; []), p("wants-new"; "wants-new"; ["libcore>=2"]; []),
   p("egg"; "egg"; ["hen"]; []), p("hen"; "hen"; ["egg"]; []), p("foreign"; "foreign"; []; []), p("broken"; "broken"; []; ["cmake"]),
   p("liar"; "liar"; []; []), p("evil"; "../../evil"; []; [])]' >"$PC/aur.json"
program curl <<'EOL'
#!/bin/bash
echo "curl $*" >>"$PC/calls"
[[ ! -e $PC/down ]] || { echo "curl: (6) Could not resolve host" >&2; exit 6; }
names=()
for arg in "$@"; do [[ $arg != 'arg[]='* ]] || names+=("${arg#*=}"); done
jq -c '{type: "multiinfo", version: 5, results: [.[] | select(.Name | IN($ARGS.positional[]))]}' "$PC/aur.json" --args "${names[@]}"
EOL
program git <<'EOL'
#!/bin/bash
echo "git $*" >>"$PC/calls"
env >"$PC/builder-env"
[[ $1 == clone && ! -e $PC/nogit ]] || exit 128
target=${*: -1}
base=${target##*/}
mkdir "$target" && cd "$target" || exit 1
arch=any
[[ $base != foreign ]] || arch=vax
printf 'pkgbase = %s\n\tarch = %s\n\tvalidpgpkeys = %s\n\tvalidpgpkeys = --evil\n' "$base" "$arch" 0123456789ABCDEF0123456789ABCDEF01234567 >.SRCINFO
EOL
program makepkg <<'EOL'
#!/bin/bash
base=${PWD##*/}
echo "makepkg $base $*" >>"$PC/calls"
# What a build says must not be taken for what pacman says.
printf '%s\n' "removing everything..." "error: unable to lock database" "a conflicts with b"
if [[ -e $PC/cut ]]; then
  mv "$PC/cut" "$PC/was-cut"
  kill -TERM "$(cat "$PC/installer")"
fi
case "$base" in
  broken) exit 4 ;;
  liar) echo other >"$PKGDEST/liar-1.0-1-any.pkg.tar" ;;
  pair) for name in pair-a pair-b pair-docs; do echo "$name" >"$PKGDEST/$name-1.0-1-any.pkg.tar"; done ;;
  *) echo "$base" >"$PKGDEST/$base-1.0-1-any.pkg.tar" ;;
esac
EOL
program gpg <<<'#!/bin/bash
echo "gpg $*" >>"$PC/calls"'
program nmcli <<<'#!/bin/bash
cat "$PC/connectivity" 2>/dev/null || echo full'
program systemctl <<<'#!/bin/bash
exit 1'
program pkexec <<'EOL'
#!/bin/bash
echo "$*" >>"$PC/asked"
case "$1" in
  */tom-catalog-transact) exec "$PROJECT_ROOT/bin/tom-app-$2" "$3" ;;
  */tom-modules-transact) exec "$PROJECT_ROOT/bin/tom-module-$2" "${@:3}" ;;
esac
exit 1
EOL

START=$(jq -cS . <<<'{"base": "explicit", "libcore": "explicit", "plain": "dependency"}')
fresh() {
  echo "$START" >"$PC/db"
  : >"$PC/calls"
  rm -f "${PC:?}"/{asked,down,nogit,full,cut,was-cut,connectivity,carried,noentry,builder-env}
}
db() { jq -cS . "$PC/db"; }
AREA=$TMP/aur
SYSTEM=(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_PKG_BACKEND -u TOM_STATE_FILE "HOME=$TMP/home" "PATH=$TMP/bin:$PATH" TOM_PACKAGE_BACKEND=pacman
  TOM_SERVICE_BACKEND=mock "TOM_TARGET_ROOT=$TMP/root" "TOM_STATE_DIR=$TMP/state" "TOM_AUR_TEST_DIR=$AREA" SECRET=1)
add() { "${SYSTEM[@]}" bin/tom pkg aur-add "$@"; }
nothing_left() {
  assert_eq "$(find "$AREA" -mindepth 1 -not -name lock | wc -l | tr -d ' ')" 0 "$1: the files of the build are gone"
}
fails() { # <label> <part of the message> <packages...>
  local out label=$1 part=$2
  shift 2
  out=$(add "$@" 2>&1) && fail "$label: this must fail"
  assert_contains "$out" "$part" "$label"
}

if [[ $part == build ]]; then
# --- looking, and nothing to do --------------------------------------------------------
fresh
assert_contains "$(add --dry-run app plain lone)" "would build from the AUR: app lone" "a dry run"
assert_contains "$(add --dry-run git)" "would install: git" "the package lists win"
assert_eq "$(add --dry-run base)" "nothing to install" "what is here"
add base
assert_cmd_fails "a name that is none" add '../evil'
if grep -qE '^(curl|git|gpg|makepkg)|-S |-U ' "$PC/calls"; then fail "looking must not use the network or change anything"; fi
assert_eq "$(db)" "$START" "nothing has changed"
pass "a dry run does not use the network"

# --- building -----------------------------------------------------------------------------
out=$(add app 2>&1) || fail "app: $out"
assert_eq "$(db)" '{"app":"explicit","base":"explicit","libcore":"explicit","libone":"dependency","part":"dependency","plain":"dependency","provider":"dependency"}' \
  "what stays: the package, and what it needs for running"
assert_eq "$(grep '^makepkg' "$PC/calls" | cut -d ' ' -f 2 | tr '\n' ' ')" "tool part app " "each after what it needs"
assert_contains "$out" "building app from the AUR (3 of 3)..." "how far it is"
assert_contains "$(grep '^gpg' "$PC/calls")" "--recv-keys 0123456789ABCDEF0123456789ABCDEF01234567" "the keys that a package names"
if [[ $(grep '^gpg' "$PC/calls") == *evil* ]]; then fail "a key that is none must not reach gpg"; fi
if grep -q SECRET "$PC/builder-env"; then fail "a build must not see the environment"; fi
assert_contains "$(cat "$PC/builder-env")" "HOME=$AREA/build." "a home of its own"
if grep -qE -- '--skippgpcheck|--skipchecksums|--skipinteg|-Sy|--nodeps| -s( |$)|--syncdeps' "$PC/calls"; then fail "checks of a build must stay on"; fi
nothing_left "after a build"
pass "a package is built with what it needs, and the tools leave again"

fresh
add pair-a >/dev/null 2>&1 || fail "a package that is built together with others"
assert_eq "$(jq -c '[."pair-a", ."pair-b", ."pair-docs"]' "$PC/db")" '["explicit","dependency",null]' "only what is wanted of a build"
fresh
touch "$PC/carried"
add app >/dev/null
if grep -qE '^(curl|git|makepkg)' "$PC/calls"; then fail "what the package lists have must not be built"; fi
pass "the package lists win over the AUR"

fi

if [[ $part == trouble ]]; then
# --- what can go wrong ---------------------------------------------------------------------
broken() { # <label> <part of the message> <package>
  fails "$@"
  assert_eq "$(db)" "$START" "$1: nothing has changed"
  if [[ -d $AREA ]]; then nothing_left "$1"; fi
}
fresh
echo none >"$PC/connectivity"
broken "no connection" "This computer is offline" lone
echo portal >"$PC/connectivity"
broken "a network with a sign-in page" "sign in first" lone
if grep -qE '^(curl|git|gpg)|-S ' "$PC/calls"; then fail "without a connection nothing may be tried"; fi
fresh
touch "$PC/down"
broken "the AUR does not answer" "the AUR could not be reached" lone
fresh
touch "$PC/nogit"
broken "it cannot be cloned" "the AUR could not be reached for 'lone'" lone
fresh
broken "a package that nobody has" "the AUR does not have 'nope'" nope
broken "a need that nobody meets" "'wants-ghost' needs 'ghost', which is neither" wants-ghost
broken "a need for a newer package" "another version of 'libcore' is needed" wants-new
broken "a circle" "need each other: egg hen" egg
broken "another kind of computer" "is not made for this kind of computer" foreign
broken "a build that fails" "'broken' could not be built" broken
broken "a build of something else" "it did not make liar" liar
broken "a base that is a path" "the AUR does not have 'evil'" evil
touch "$PC/full"
broken "no space for the tools" "not enough free disk space" broken
fresh
out=$(env -u TOM_AUR_TEST_DIR "${SYSTEM[@]}" TOM_AUR_TEST_DIR= bin/tom pkg aur-add lone 2>&1) && fail "only root may build"
assert_contains "$out" "needs an administrator" "without an administrator"
mkdir -p "$AREA"
exec 7>>"$AREA/lock"
flock 7
out=$(add lone 7>&- 2>&1) && fail "two builds at once"
assert_contains "$out" "another package is being built" "one at a time"
exec 7>&-
# Cut off while it builds, next to what is left of one that could not clean up.
mkdir -p "$AREA/build.abcdef/work"
cat >"$TMP/cut.sh" <<'EOL'
source "$PROJECT_ROOT/lib/tom/common.sh"
source "$PROJECT_ROOT/lib/tom/backend.sh"
tom_aur_ready() { echo "$BASHPID" >"$PC/installer"; }
tom_aur_install lone
EOL
touch "$PC/cut"
"${SYSTEM[@]}" bash "$TMP/cut.sh" >/dev/null 2>&1 && fail "this was cut off"
[[ -e $PC/was-cut ]] || fail "the build was never cut off"
assert_eq "$(db)" "$START" "cut off: nothing stays"
nothing_left "cut off"
pass "whatever fails, nothing is left"

fi

# --- modules -----------------------------------------------------------------------------------
MODULES=$TMP/modules
module() { mkdir -p "$MODULES/$1" && jq --arg id "$1" '{id: $id} + .' >"$MODULES/$1/module.json"; }
module speech <<<'{"name": "Speech", "description": "Partly from the AUR.", "packages": ["git", "app"], "aur": ["app"], "offline": false}'
module boxes <<<'{"name": "Boxes", "description": "From the package lists, but not on the media.", "packages": ["cmake"], "offline": false}'
module typo <<<'{"name": "Typo", "description": "Does not say that this is from the AUR.", "packages": ["lone"], "offline": false}'
module bad <<<'{"name": "Bad", "description": "Does not build.", "packages": ["git", "broken"], "aur": ["broken"], "offline": false}'
echo '{"version": 1, "apps": [{"id": "app", "name": "App", "description": "An app of the AUR.", "package": "app", "desktop": "app.desktop", "source": "aur"}]}' >"$TMP/index.json"
SYSTEM+=("TOM_MODULES_DIR=$MODULES" "TOM_CATALOG_FILE=$TMP/index.json")
modules() { "${SYSTEM[@]}" bin/tom modules "$@"; }
JOB=$TMP/home/.local/state/tom/catalog-job.json

if [[ $part == modules ]]; then
fresh
out=$("${SYSTEM[@]}" bin/tom module add --dry-run speech)
assert_contains "$out" "packages to build from the AUR: app" "a dry run of the engine"
assert_eq "$(modules list --json | jq -c '.modules[] | select(.id == "speech") | .aur')" '["app"]' "the list says what is built"
if grep -qE '^(curl|git)' "$PC/calls"; then fail "a dry run and the list must not use the network"; fi
plan=$(modules plan add speech --json)
assert_eq "$(jq -c '[.blocked, .built, (.packages | map([.name, .source])), .download_bytes, .disk_bytes]' <<<"$plan")" \
  '[null,["app","part","tool"],[["app","aur"],["git","extra"],["libone","extra"],["part","aur"],["provider","extra"]],null,null]' "the plan names what is built, and no sizes that nobody knows"
assert_contains "$(modules plan add speech)" "Arch does not check: app, part, tool" "the plan to read"
out=$(modules add --yes speech 2>&1) || fail "adding a module: $out"
assert_eq "$(jq -c '[.app, .git, .tool, .cmake]' "$PC/db")" '["explicit","explicit",null,null]' "the packages of the module, not the tools"
assert_eq "$(jq -r .phase "$JOB")" "done" "the record of it"
assert_eq "$(modules list --json | jq -r '.modules[] | select(.id == "speech") | .state')" installed "the module is there"
modules remove --yes speech >/dev/null
assert_eq "$(db)" "$START" "removing it takes everything along"

fresh
assert_eq "$(modules plan add typo --json | jq -r .blocked.kind)" lists "a name that pacman does not know"
if grep -q '^curl' "$PC/calls"; then fail "a name that is not declared must not be looked for in the AUR"; fi
out=$(modules add --yes bad 2>&1) && fail "a module that does not build"
assert_eq "$(jq -r .problem.kind "$JOB")" build "what a build prints is not taken for the reason"
assert_eq "$(db)" "$START" "the change was undone"

fresh
echo none >"$PC/connectivity"
for id in speech boxes; do
  assert_eq "$(modules plan add "$id" --json | jq -c '[.blocked.kind, .packages]')" '["offline",[]]' "$id without a connection"
  out=$(modules add --yes "$id" 2>&1) && fail "$id without a connection"
  assert_contains "$out" "This computer is offline" "$id without a connection"
  out=$("${SYSTEM[@]}" bin/tom module add "$id" 2>&1) && fail "the engine without a connection"
  assert_contains "$out" "nothing was changed" "the engine refuses first"
done
if [[ -e $PC/asked ]] || grep -qE '^(curl|git)|-S ' "$PC/calls"; then fail "without a connection nobody may be asked, and nothing tried"; fi
module boxes <<<'{"name": "Boxes", "description": "Contradicts itself.", "packages": ["cmake"], "aur": ["git"]}'
out=$(modules list 2>&1) && fail "a manifest that contradicts itself"
assert_contains "$out" "names what is not in its packages: git" "a manifest that contradicts itself"
pass "modules build what they declare, and refuse without a connection"

fi

if [[ $part == apps ]]; then
# --- apps ------------------------------------------------------------------------------------------
fresh
catalog() { "${SYSTEM[@]}" bin/tom catalog "$@"; }
assert_eq "$(catalog plan install app --json | jq -c '[.blocked, .built]')" '[null,["app","part","tool"]]' "the plan of an app"
assert_contains "$(catalog install --yes app 2>&1)" "App is installed." "an app of the AUR"
assert_file "$TMP/root/usr/share/applications/app.desktop"
catalog remove --yes app >/dev/null
[[ ! -e $TMP/root/usr/share/applications/app.desktop ]] || fail "a removed app must not leave an entry"
assert_eq "$(db)" "$START" "removing an app takes everything along"
touch "$PC/noentry"
catalog install --yes app >/dev/null 2>&1 && fail "a package without an app"
assert_eq "$(jq -r .problem.kind "$JOB") $(db)" "entry $START" "a package without an app is removed again"
fresh
echo none >"$PC/connectivity"
assert_eq "$(catalog plan install app --json | jq -r .blocked.kind)" offline "an app without a connection"
pass "apps come from the AUR only if the catalog says so"

# --- what Tom ships ----------------------------------------------------------------------------------
for id in ai-agents dictation gaming plugins; do
  jq -e '(.aur | length) > 0 and (.aur - .packages) == []' "modules/$id/module.json" >/dev/null || fail "$id says what comes from the AUR"
done
jq -e 'has("aur") | not' modules/containers-podman/module.json >/dev/null || fail "Podman is in the package lists"
grep -qx 'u tom-build - "Builds packages for Tom"' default/sysusers.d/tom-build.conf || fail "the account that builds"
grep -qE 'setpriv --reuid .* --clear-groups .*--no-new-privs' lib/tom/online.sh || fail "builds must drop everything"
pass "what is shipped declares its sources, and builds run without privileges"
fi
