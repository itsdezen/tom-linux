#!/bin/bash
# S0 (module transactions) — the module engine against a pacman that knows
# dependencies and a systemctl that knows only units of installed packages, both
# pretended: the order of the steps, removal next to packages of others, and what
# is left when any step fails.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PC=$TMP/pc
mkdir -p "$TMP/bin" "$PC" "$TMP/home"

cat >"$TMP/bin/pacman" <<EOF
#!$(command -v python3)
EOF
cat >>"$TMP/bin/pacman" <<'EOF'
import json, os, signal, sys
from pathlib import Path

pc = Path(os.environ["PC"])
repo = {  # name: (needs, units)
    "base": ([], []), "libcups": ([], []), "libtoy": ([], []),
    "cups": (["libcups"], ["cups.service"]), "cups-pdf": (["cups"], []),
    "fcitx5": ([], []), "fcitx5-gtk": (["fcitx5"], []), "fcitx5-configtool": (["fcitx5", "fcitx5-qt"], []),
    "fcitx5-qt": (["fcitx5"], []), "libime": (["fcitx5"], []), "fcitx5-chinese-addons": (["libime", "fcitx5"], []),
    "toy": (["libtoy"], ["toy.service"]), "printer-app": (["cups"], []),
}
db = json.loads((pc / "db").read_text())  # name: "explicit" or "dependency"
args = sys.argv[1:]
with open(pc / "calls", "a") as log:
    log.write("pacman " + " ".join(args) + "\n")
verb, names, skip = args[0], [], False
for arg in args[1:]:
    if skip or arg == "--print-format":
        skip = not skip
    elif not arg.startswith("-"):
        names.append(arg)


def save():
    (pc / "db").write_text(json.dumps(db))


def fail(text):
    print("error: " + text, file=sys.stderr)
    sys.exit(1)


def needing(name, gone=()):
    return sorted(other for other in db if other not in gone and name in repo[other][0])


def leaving(unneeded):
    gone = set(names)
    while True:  # -s: dependencies that only they needed
        more = {need for name in gone for need in repo[name][0]
                if db.get(need) == "dependency" and need not in gone and not needing(need, gone)}
        if not more:
            break
        gone |= more
    while True:  # -u: keep what others need
        held = {name for name in gone if needing(name, gone)}
        if not held:
            return gone
        if not unneeded:
            print("error: failed to prepare transaction (could not satisfy dependencies)", file=sys.stderr)
            for name in sorted(held):
                print(f":: removing {name} breaks dependency '{name}' required by {needing(name, gone)[0]}", file=sys.stderr)
            sys.exit(1)
        gone -= held


if (pc / ("fail" + verb)).exists() and not (pc / "partly").exists():
    fail("something is wrong")
if verb == "-Qq":
    print("\n".join(sorted(db)))
elif verb == "-Qdq":
    found = sorted(name for name in db if db[name] == "dependency")
    print("\n".join(found))
    sys.exit(not found)
elif verb == "-Qqo":
    owner = [name for name in db if args[1].rsplit("/", 1)[1] in repo[name][1]]
    if not owner:
        fail("No package owns " + args[1])
    print(owner[0])
elif verb == "-Qi":
    print(f"Name            : {names[0]}\nDepends On      : zlib\nRequired By     : {'  '.join(needing(names[0])) or 'None'}\n"
          "Optional For    : other")
elif verb == "-D":
    for name in names:
        if name not in db:
            fail(f"could not set install reason for package {name}")
        db[name] = "dependency" if args[1] == "--asdeps" else "explicit"
        print(f"{name}: install reason has been set")
    save()
elif verb == "-S":
    def install(name, reason):
        for need in repo[name][0]:
            if need not in db:
                install(need, "dependency")
        db.setdefault(name, reason)
    for name in names:
        if name not in repo:
            fail("target not found: " + name)
        install(name, "explicit")
        if (pc / "partly").exists():
            save()
            fail("could not commit transaction")
    save()
    if (pc / "interrupt").exists():
        (pc / "interrupt").unlink()
        os.kill(os.getppid(), signal.SIGTERM)
elif verb in ("-Rsp", "-Rsup", "-Rnsu", "-Rns"):
    gone = leaving("u" in verb)
    if "p" in verb:
        print("\n".join(name if "%n" == args[2] else name + "|1-1|1048576|" for name in sorted(gone)) or " there is nothing to do")
    else:
        for name in gone:
            del db[name]
        save()
else:
    fail("unexpected: " + " ".join(args))
EOF
cat >"$TMP/bin/systemctl" <<'EOF'
#!/bin/bash
[[ $1 == --root=* ]] || { echo "without --root" >&2; exit 1; }
shift
verb=$1
[[ $2 == --quiet ]] && shift
[[ $verb == is-enabled ]] || echo "systemctl $verb $2" >>"$PC/calls"
if ! pacman -Qqo "/usr/lib/systemd/system/$2" >/dev/null 2>&1; then
  echo "Failed to $verb unit: Unit $2 does not exist" >&2
  exit 1
fi
[[ ! -e $PC/fail-$verb ]] || exit 1
case "$verb" in
  is-enabled) grep -qx "$2" "$PC/services" ;;
  enable) echo "$2" >>"$PC/services" ;;
  disable) grep -vx "$2" "$PC/services" >"$PC/next"; mv "$PC/next" "$PC/services" ;;
esac
EOF
chmod +x "$TMP/bin/"*

M=$TMP/modules
module() { mkdir -p "$M/$1" && jq --arg id "$1" '{id: $id, name: $id, description: "x"} + .' >"$M/$1/module.json"; }
module printing <<<'{"packages": ["cups", "cups-pdf"], "services": {"enable": ["cups.service"]}, "fragments": ["fragments/cups.conf"]}'
module input <<<'{"packages": ["fcitx5", "fcitx5-gtk", "fcitx5-qt", "fcitx5-configtool", "fcitx5-chinese-addons"], "fragments": ["fragments/input.conf"]}'
module toys <<<'{"packages": ["toy"], "services": {"enable": ["toy.service"]}, "hooks": [{"event": "install", "script": "hooks/install.sh"}]}'
mkdir -p "$M/printing/fragments" "$M/input/fragments" "$M/toys/hooks"
echo x >"$M/printing/fragments/cups.conf"
echo x >"$M/input/fragments/input.conf"
# shellcheck disable=SC2016 # for the script
echo '[[ ! -e $PC/fail-script ]]' >"$M/toys/hooks/install.sh"

ENGINE=(env -u TOM_PKG_BACKEND -u TOM_STATE_FILE "HOME=$TMP/home" "PATH=$TMP/bin:$PATH" "TOM_TARGET_ROOT=$TMP/root" "TOM_STATE_DIR=$TMP/state"
  "TOM_MODULES_DIR=$M" TOM_PACKAGE_BACKEND=pacman TOM_SERVICE_BACKEND=systemctl)
engine() { "${ENGINE[@]}" "$PROJECT_ROOT/bin/tom" module "$@"; }
reset() { # <package database>
  rm -rf "$TMP/state" "${TMP:?}/root" "$PC"
  mkdir -p "$PC" "$TMP/root" "$TMP/state"
  echo "$1" >"$PC/db"
  : >"$PC/services"
  : >"$PC/calls"
}
db() { jq -Sc . "$PC/db"; }
record() { jq -c '[.modules, .packages, .services.enabled]' "$TMP/state/modules.json"; }
links() { find "$TMP/root" -type l | wc -l | tr -d ' '; }
everything() { db; sort "$PC/services"; find "$TMP/root" -type l | sort; cat "$TMP/state/modules.json" 2>/dev/null || true; }
steps() { grep -E '^(systemctl|pacman -(S|Rnsu|D))( |$)' "$PC/calls" | sed 's/ --noconfirm//; s/ --needed//'; }

# --- the order -------------------------------------------------------------------
reset '{"base": "explicit"}'
engine add printing >/dev/null
assert_eq "$(steps)" $'pacman -S cups cups-pdf\nsystemctl enable cups.service' "a service is turned on after its package came"
assert_eq "$(cat "$PC/services") $(links) $(record)" 'cups.service 1 [["printing"],["cups","cups-pdf"],["cups.service"]]' "printing is there"
: >"$PC/calls"
engine remove printing >/dev/null
assert_eq "$(steps)" $'systemctl disable cups.service\npacman -Rnsu cups cups-pdf' "and off before its package goes"
assert_eq "$(db) $(cat "$PC/services") $(links) $(record)" '{"base":"explicit"}  0 [[],[],[]]' "nothing is left of printing"

# --- a failure at any step undoes the others ----------------------------------------
undone() { # <label> <words> <verb> <module>
  local before out
  before=$(everything)
  if out=$(engine "$3" "$4" 2>&1); then fail "$1: this must fail"; fi
  assert_contains "$out" "$2" "$1"
  assert_not_contains "$out" "could be undone" "$1: all of it is undone"
  rm -f "$PC"/fail* "$PC/partly"
  assert_eq "$(everything)" "$before" "$1: nothing is left"
}
reset '{"base": "explicit"}'
touch "$PC/fail-S"
undone "packages that cannot be installed" "failed to install packages" add printing
assert_not_contains "$(cat "$PC/calls")" "systemctl" "no service is touched without its package"
touch "$PC/partly"
undone "packages that are installed only partly" "failed to install packages" add printing
touch "$PC/fail-enable"
undone "a service that cannot be turned on" "failed to enable service: cups.service" add printing
touch "$PC/fail-script"
undone "a script that fails" "install hooks failed" add toys
touch "$PC/interrupt"
undone "an interruption" "interrupted" add printing
engine add printing >/dev/null
touch "$PC/fail-Rnsu"
undone "packages that cannot be removed" "failed to remove packages" remove printing
touch "$PC/fail-disable"
undone "a service that cannot be turned off" "failed to disable service: cups.service" remove printing
touch "$PC/fail-Rsup"
undone "a question to pacman that fails" "cannot find out which packages can be removed" remove printing
# What cannot be undone is said.
touch "$PC/fail-disable" "$PC/fail-script"
out=$(engine add toys 2>&1) && fail "this must fail"
assert_contains "$out" "not everything could be undone (run: tom module apply)" "a change that cannot be undone completely"

# --- removal next to packages of others ------------------------------------------------
# An image where every package counts as chosen, as Tom built them before.
reset '{"base": "explicit"}'
engine add input >/dev/null
assert_eq "$(jq -r .libime "$PC/db")" "dependency" "libime came with another package"
engine remove input >/dev/null
assert_eq "$(db)" '{"base":"explicit"}' "and goes with it"
engine add input >/dev/null
jq '.libime = "explicit"' "$PC/db" >"$PC/next" && mv "$PC/next" "$PC/db"
before=$(everything)
out=$(engine remove --dry-run input)
assert_contains "$out" "packages to remove: fcitx5-chinese-addons fcitx5-configtool fcitx5-gtk fcitx5-qt" "what goes"
assert_contains "$out" "packages to keep: fcitx5 (needed by libime)" "what stays, and why"
assert_eq "$(everything)" "$before" "looking changes nothing"
touch "$PC/fail-D"
out=$(engine remove input 2>&1)
assert_contains "$out" "stay marked as chosen" "a note that cannot be made is no reason to stop"
assert_eq "$(db)" '{"base":"explicit","fcitx5":"explicit","libime":"explicit"}' "the module is gone all the same"
rm "$PC/fail-D"
engine add input >/dev/null
engine remove input >/dev/null
assert_eq "$(db)" '{"base":"explicit","fcitx5":"dependency","libime":"explicit"}' "a chosen package keeps what it needs, which then goes with it"
assert_eq "$(links) $(record)" '0 [[],[],[]]' "the module is gone"
engine add input >/dev/null
assert_eq "$(jq -r .fcitx5 "$PC/db")" "explicit" "a module holds packages that were there for others"
engine remove input >/dev/null
assert_eq "$(jq -r .fcitx5 "$PC/db")" "dependency" "and lets go of them again"

# Everything of a module is needed by something else: its service goes off all the same.
reset '{"base": "explicit"}'
engine add printing >/dev/null
PATH=$TMP/bin:$PATH pacman -S printer-app
out=$(engine remove printing)
assert_contains "$out" "packages to keep: cups (needed by printer-app)" "a package that an app needs"
assert_eq "$(db) [$(cat "$PC/services")]" '{"base":"explicit","cups":"dependency","libcups":"dependency","printer-app":"explicit"} []' "stays with its service off"

# --- services that were on before -------------------------------------------------------
reset '{"base": "explicit", "libcups": "dependency", "cups": "explicit"}'
echo cups.service >"$PC/services"
engine add printing >/dev/null
assert_eq "$(record)" '[["printing"],["cups","cups-pdf"],[]]' "a service that was on is not in the record"
out=$(engine remove printing)
assert_contains "$out" "services to disable: cups.service" "it goes off with its package"
assert_eq "[$(cat "$PC/services")]" "[]" "nothing points to a unit that is gone"
reset '{"base": "explicit", "libcups": "dependency", "cups": "explicit", "printer-app": "explicit"}'
echo cups.service >"$PC/services"
engine add printing >/dev/null
engine remove printing >/dev/null
assert_eq "$(cat "$PC/services")" "cups.service" "it stays on where its package stays"

echo
echo "Module transaction checks passed."
