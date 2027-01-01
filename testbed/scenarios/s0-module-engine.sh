#!/bin/bash
# S0 (module engine) — manifest validation, resolver, state model and mock backend.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

MODULES="$TMP/modules"
STATE="$TMP/state"
export TOM_MODULES_DIR="$MODULES"
export TOM_STATE_DIR="$STATE"
export TOM_TARGET_ROOT="$TMP/target-root"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

# --- CLI metadata and help for module commands -------------------------------
tom_script=$(grep -m1 '^# tom:summary=' "$PROJECT_ROOT/bin/tom-module-list")
assert_eq "$tom_script" "# tom:summary=List available or installed modules" "module list metadata header"

out=$(tom help)
assert_contains "$out" "module list" "root help lists module list"
assert_contains "$out" "List available or installed modules" "root help includes module metadata summary"

out=$(tom help module)
assert_contains "$out" "Usage:" "module group help"
assert_contains "$out" "module apply" "module group help lists apply"
assert_contains "$out" "module plan" "module group help lists plan"

out=$(tom module)
assert_contains "$out" "module list" "tom module shows group help"

out=$(tom module list --help)
assert_contains "$out" "Usage:" "module command --help shows usage"
assert_contains "$out" "tom module list [--installed|--available]" "module command --help includes metadata args"

mkdir -p "$MODULES"/{core.desktop,dev,gpu-a,gpu-b,gaming,office,badconf,conflictor,cyc-a,cyc-b,needy,full}

cat >"$MODULES/core.desktop/module.json" <<'EOF'
{
  "id": "core.desktop",
  "name": "Core desktop",
  "description": "Core desktop environment.",
  "category": "desktop",
  "provides": ["desktop.core"],
  "packages": ["hyprland"],
  "hidden": true
}
EOF

cat >"$MODULES/dev/module.json" <<'EOF'
{
  "id": "dev",
  "name": "Development",
  "description": "Basic toolchain.",
  "category": "work",
  "requires": ["core.desktop"],
  "packages": ["git", "neovim", "shared-lib", "ripgrep", "fd"],
  "fragments": ["fragments/env.d/10-dev.conf"],
  "services": { "enable": ["tom-dev.service"], "disable": ["tom-dev-old.service"] },
  "hooks": [{ "event": "install", "script": "hooks/install.sh" }],
  "offline": true,
  "size": "~200 MB"
}
EOF

cat >"$MODULES/gpu-a/module.json" <<'EOF'
{
  "id": "gpu-a",
  "name": "GPU A",
  "description": "First Vulkan provider.",
  "category": "hardware",
  "provides": ["graphics.vulkan"],
  "packages": ["mesa", "shared-lib"]
}
EOF

cat >"$MODULES/gpu-b/module.json" <<'EOF'
{
  "id": "gpu-b",
  "name": "GPU B",
  "description": "Second Vulkan provider.",
  "category": "hardware",
  "provides": ["graphics.vulkan"],
  "packages": ["vulkan-alt"]
}
EOF

cat >"$MODULES/gaming/module.json" <<'EOF'
{
  "id": "gaming",
  "name": "Gaming",
  "description": "Gaming tools.",
  "category": "gaming",
  "requires": ["graphics.vulkan"],
  "packages": ["steam", "gamemode", "shared-lib"]
}
EOF

cat >"$MODULES/office/module.json" <<'EOF'
{
  "id": "office",
  "name": "Office",
  "description": "Office suite.",
  "category": "work",
  "requires": ["dev"],
  "packages": ["libreoffice"]
}
EOF

cat >"$MODULES/badconf/module.json" <<'EOF'
{
  "id": "badconf",
  "name": "Conflict by capability",
  "description": "Conflicts with a graphics capability.",
  "category": "other",
  "conflicts": ["graphics.vulkan"],
  "packages": ["badpkg"]
}
EOF

cat >"$MODULES/conflictor/module.json" <<'EOF'
{
  "id": "conflictor",
  "name": "Conflict by id",
  "description": "Conflicts with a module id.",
  "category": "other",
  "conflicts": ["gpu-a"],
  "packages": ["confpkg"]
}
EOF

cat >"$MODULES/cyc-a/module.json" <<'EOF'
{"id": "cyc-a", "name": "Cycle A", "description": "Cycle node A.", "requires": ["cyc-b"]}
EOF

cat >"$MODULES/cyc-b/module.json" <<'EOF'
{"id": "cyc-b", "name": "Cycle B", "description": "Cycle node B.", "requires": ["cyc-a"]}
EOF

cat >"$MODULES/needy/module.json" <<'EOF'
{"id": "needy", "name": "Needy", "description": "Needs a missing module.", "requires": ["missing.module"]}
EOF

cat >"$MODULES/full/module.json" <<'EOF'
{
  "id": "full",
  "name": "Full manifest",
  "description": "Uses every optional manifest field.",
  "category": "development",
  "requires": [],
  "conflicts": ["cap.unused"],
  "provides": ["cap.full"],
  "packages": ["full-pkg"],
  "choices": {
    "variant": {
      "description": "Pick one",
      "options": [{ "id": "default", "label": "Default", "packages": ["full-pkg"] }]
    }
  },
  "fragments": ["fragments/drop.conf"],
  "services": { "enable": ["tom-full.service"] },
  "hooks": [{ "event": "remove", "script": "hooks/remove.sh" }],
  "offline": false,
  "size": "12 MB",
  "recommended": true
}
EOF

mkdir -p "$MODULES/dev/fragments/env.d" "$MODULES/dev/hooks" "$MODULES/full/fragments" "$MODULES/full/hooks"
printf '# dev fragment\n' >"$MODULES/dev/fragments/env.d/10-dev.conf"
printf '#!/bin/bash\nexit 0\n' >"$MODULES/dev/hooks/install.sh"
printf '# full fragment\n' >"$MODULES/full/fragments/drop.conf"
printf '#!/bin/bash\nexit 0\n' >"$MODULES/full/hooks/remove.sh"

reset_state() {
  rm -rf "$STATE"
}

state_modules() {
  jq -r '.modules[]' "$STATE/modules.json"
}

state_packages() {
  jq -r '.packages[]' "$STATE/modules.json"
}

mock_packages() {
  sed '/^$/d' "$STATE/mock-packages.txt"
}

run_fail_contains() {
  local label=$1 needle=$2
  shift 2
  local out
  if out=$("$@" 2>&1); then
    fail "$label (command unexpectedly succeeded)"
  fi
  assert_contains "$out" "$needle" "$label error"
}

reset_state

# --- catalog and manifest validation ----------------------------------------
out=$(tom module list)
assert_contains "$out" "dev" "module list"
assert_contains "$out" "full" "module list includes full manifest"
assert_not_contains "$out" "core.desktop" "module list hides hidden modules"
[[ ! -e $STATE ]] || fail "module list must not create state"
pass "module list is read-only without state"

out=$(tom module show dev)
assert_contains "$out" "installed: no" "show dev before install"
assert_contains "$out" "requires: core.desktop" "show dev requires"
assert_contains "$out" "fragments: fragments/env.d/10-dev.conf" "show dev fragments"
assert_contains "$out" "services.enable: tom-dev.service" "show dev service enable"
assert_contains "$out" "services.disable: tom-dev-old.service" "show dev service disable"
assert_contains "$out" "packages: git neovim shared-lib ripgrep fd" "show dev packages"

out=$(tom module show core.desktop)
assert_contains "$out" "hidden: true" "show hidden module"

out=$(tom module show full)
assert_contains "$out" "offline: false" "show full offline"
assert_contains "$out" "recommended: true" "show full recommended"
assert_contains "$out" "provides: cap.full" "show full provides"
assert_contains "$out" "conflicts: cap.unused" "show full conflicts"
assert_contains "$out" "fragments: fragments/drop.conf" "show full fragments"
assert_contains "$out" "services.enable: tom-full.service" "show full services"

# --- invalid manifests are rejected by schema validation --------------------
mkdir -p "$TMP/bad"
bad_manifest() {
  local label=$1 name=$2 json=$3 expected=$4
  local dir="$TMP/bad/$label/modules/$name"
  mkdir -p "$dir"
  printf '%s\n' "$json" >"$dir/module.json"
  if out=$(TOM_MODULES_DIR="$TMP/bad/$label/modules" TOM_STATE_DIR="$TMP/bad/$label/state" \
    "$PROJECT_ROOT/bin/tom" module list 2>&1); then
    fail "invalid manifest '$label' unexpectedly loaded"
  fi
  assert_contains "$out" "$expected" "invalid manifest '$label'"
}

bad_manifest unknown-property bad \
  '{"id":"bad","name":"Bad","description":"x","bogus":true}' "unknown property bogus"
bad_manifest invalid-id bad_id \
  '{"id":"bad_id","name":"Bad","description":"x"}' "invalid module id"
bad_manifest id-mismatch bad \
  '{"id":"other","name":"Bad","description":"x"}' "does not match directory name"
bad_manifest bad-fragment bad \
  '{"id":"bad","name":"Bad","description":"x","fragments":["fragments/../evil"]}' "does not match pattern"
bad_manifest duplicate-packages bad \
  '{"id":"bad","name":"Bad","description":"x","packages":["git","git"]}' "items must be unique"
bad_manifest empty-choices bad \
  '{"id":"bad","name":"Bad","description":"x","choices":{"a":{"description":"d","options":[]}}}' "fewer than 1 items"
bad_manifest bad-service bad \
  '{"id":"bad","name":"Bad","description":"x","services":{"enable":"nope"}}' "expected type array"
bad_manifest bad-category bad \
  '{"id":"bad","name":"Bad","description":"x","category":"nope"}' "must be one of"
bad_manifest bad-size bad \
  '{"id":"bad","name":"Bad","description":"x","size":"huge"}' "does not match pattern"

mkdir -p "$TMP/bad/invalid-json/modules/bad"
printf '{not json\n' >"$TMP/bad/invalid-json/modules/bad/module.json"
if out=$(TOM_MODULES_DIR="$TMP/bad/invalid-json/modules" TOM_STATE_DIR="$TMP/bad/invalid-json/state" \
  "$PROJECT_ROOT/bin/tom" module list 2>&1); then
  fail "invalid manifest JSON unexpectedly loaded"
fi
assert_contains "$out" "invalid JSON" "invalid manifest JSON"

# --- a match is found however long the list is -----------------------------------
(
  # shellcheck source=../../lib/tom/common.sh
  source "$PROJECT_ROOT/lib/tom/common.sh"
  many=$(seq 20000)
  for _ in $(seq 40); do
    tom_lines_contains "$many" 1 || fail "the first of many lines was not found"
  done
  ! tom_lines_contains "$many" 0 || fail "a line that is not there was found"
)
pass "a match at the start of a long list is always found"

# --- planning and dry-run do not mutate state --------------------------------
expected_plan=$'modules to add: core.desktop dev\nmodules to remove: none\npackages to install: fd git hyprland neovim ripgrep shared-lib\npackages to remove: none\nfragments to link: etc/tom/fragments/dev/env.d/10-dev.conf\nfragments to unlink: none\nservices to enable: tom-dev.service\nservices to disable: none\nhooks to install: dev\nhooks to remove: none'
out=$(tom module plan dev)
assert_eq "$out" "$expected_plan" "module plan dev"
[[ ! -e $STATE ]] || fail "module plan must not create state"
pass "module plan is read-only"

out=$(tom module add --dry-run dev)
assert_eq "$out" "$expected_plan" "module add --dry-run dev"
[[ ! -e $STATE ]] || fail "module add --dry-run must not create state"
pass "module add --dry-run is read-only"

out=$(tom module apply --dry-run)
assert_contains "$out" "modules to add: none" "apply --dry-run empty adds nothing"
assert_contains "$out" "packages to install: none" "apply --dry-run empty installs nothing"
[[ ! -e $STATE ]] || fail "module apply --dry-run must not create state"
pass "module apply --dry-run is read-only"

# --- add, state model and mock backend ---------------------------------------
out=$(tom module add dev)
assert_eq "$out" "$expected_plan" "module add dev"

assert_eq "$(state_modules)" $'dev' "state stores explicit module selection"
assert_eq "$(state_packages)" $'fd\ngit\nhyprland\nneovim\nripgrep\nshared-lib' "state stores active packages"
assert_eq "$(mock_packages)" $'fd\ngit\nhyprland\nneovim\nripgrep\nshared-lib' "mock backend installed packages"

out=$(tom module list --installed)
assert_contains "$out" "dev" "installed list includes dev"
assert_not_contains "$out" "gaming" "installed list excludes gaming"
out=$(tom module list --available)
assert_not_contains "$out" "dev" "available list excludes installed dev"
assert_contains "$out" "gaming" "available list includes gaming"

out=$(tom module show dev)
assert_contains "$out" "installed: yes" "show dev after install"

out=$(tom module add dev)
assert_contains "$out" "modules to add: none" "re-adding dev is idempotent"
assert_contains "$out" "packages to install: none" "re-adding dev installs nothing"
out=$(tom module apply --dry-run)
assert_contains "$out" "packages to install: none" "apply --dry-run after add is clean"
out=$(tom module apply)
assert_contains "$out" "packages to install: none" "apply is idempotent"
assert_eq "$(state_packages)" $'fd\ngit\nhyprland\nneovim\nripgrep\nshared-lib' "apply keeps package state"

# --- capability resolution, ambiguity, shared packages -----------------------
reset_state
run_fail_contains "ambiguous capability" "multiple modules provide it" tom module plan gaming
[[ ! -e $STATE ]] || fail "failed plan must not create state"
pass "failed plan leaves state untouched"

out=$(tom module add gpu-a)
assert_contains "$out" "packages to install: mesa shared-lib" "add gpu-a installs provider packages"

out=$(tom module add gaming)
assert_eq "$out" $'modules to add: gaming\nmodules to remove: none\npackages to install: gamemode steam\npackages to remove: none\nfragments to link: none\nfragments to unlink: none\nservices to enable: none\nservices to disable: none\nhooks to install: none\nhooks to remove: none' "capability satisfied by selected provider"
assert_eq "$(state_modules)" $'gaming\ngpu-a' "explicit modules include both selections"
assert_eq "$(state_packages)" $'gamemode\nmesa\nshared-lib\nsteam' "shared package installed once"

out=$(tom module remove gaming)
assert_eq "$out" $'modules to add: none\nmodules to remove: gaming\npackages to install: none\npackages to remove: gamemode steam\nfragments to link: none\nfragments to unlink: none\nservices to enable: none\nservices to disable: none\nhooks to install: none\nhooks to remove: none' "removing module keeps shared packages"
assert_eq "$(state_modules)" $'gpu-a' "state keeps explicit provider"
assert_eq "$(state_packages)" $'mesa\nshared-lib' "state keeps packages still needed"
assert_eq "$(mock_packages)" $'mesa\nshared-lib' "backend keeps packages still needed"

out=$(tom module remove gpu-a)
assert_contains "$out" "packages to remove: mesa shared-lib" "removing last module removes remaining packages"
assert_eq "$(state_modules)" "" "state modules empty after final remove"
assert_eq "$(state_packages)" "" "state packages empty after final remove"
assert_eq "$(mock_packages)" "" "mock backend empty after final remove"

# --- conflicts, cycles, missing requirements, hidden modules -----------------
reset_state
tom module add gpu-a >/dev/null
run_fail_contains "capability conflict" "conflicts with 'gpu-a'" tom module add badconf
run_fail_contains "module id conflict" "conflicts with 'gpu-a'" tom module add conflictor
assert_eq "$(state_modules)" $'gpu-a' "failed add leaves state unchanged"
tom module remove gpu-a >/dev/null

state_before=$(cat "$STATE/modules.json")
run_fail_contains "dependency cycle" "dependency cycle" tom module add cyc-a
run_fail_contains "missing requirement" "requires 'missing.module'" tom module add needy
run_fail_contains "hidden module direct add" "hidden" tom module add core.desktop
run_fail_contains "unknown module" "does not exist" tom module add nope
assert_eq "$(cat "$STATE/modules.json")" "$state_before" "failed operations leave state unchanged"
assert_eq "$(mock_packages)" "" "failed operations leave backend unchanged"

# --- dependency removal, auto-dependency cleanup, dry-run remove -------------
reset_state
tom module add dev >/dev/null
out=$(tom module add office)
assert_contains "$out" "modules to add: office" "adding office reuses dev dependency"
assert_contains "$out" "packages to install: libreoffice" "adding office installs only new packages"
assert_eq "$(state_modules)" $'dev\noffice' "office add stores explicit selections"

run_fail_contains "remove still-required module" "still required" tom module remove dev
out=$(tom module remove --dry-run dev office)
assert_contains "$out" "modules to remove: core.desktop dev office" "dry-run remove plans closure removal"
assert_eq "$(state_modules)" $'dev\noffice' "dry-run remove leaves state untouched"

out=$(tom module remove dev office)
assert_contains "$out" "modules to remove: core.desktop dev office" "remove explicit modules and auto dependencies"
assert_eq "$(state_modules)" "" "remove clears explicit state"
assert_eq "$(state_packages)" "" "remove clears package state"
assert_eq "$(mock_packages)" "" "remove clears mock backend"

reset_state
tom module add dev >/dev/null
out=$(tom module remove dev)
assert_contains "$out" "modules to remove: core.desktop dev" "removing dev also drops auto-selected hidden dependency"
assert_eq "$(mock_packages)" "" "auto-dependency packages removed"

# --- hidden module already in state cannot be removed ------------------------
reset_state
mkdir -p "$STATE"
printf '{"version":1,"modules":["core.desktop"],"packages":["hyprland"]}\n' >"$STATE/modules.json"
printf 'hyprland\n' >"$STATE/mock-packages.txt"
run_fail_contains "hidden module remove" "hidden" tom module remove core.desktop

# --- state validation --------------------------------------------------------
reset_state
mkdir -p "$STATE"
printf '{"version":1,"modules":"dev","packages":[]}\n' >"$STATE/modules.json"
run_fail_contains "invalid state shape" "invalid state file" tom module list
printf '{"version":1,"modules":["dev"],"packages":[],"extra":true}\n' >"$STATE/modules.json"
run_fail_contains "invalid state keys" "invalid state file" tom module list
printf 'not json\n' >"$STATE/modules.json"
run_fail_contains "invalid state JSON" "invalid state file" tom module list

# --- preseeded state apply and unmanaged packages ----------------------------
reset_state
mkdir -p "$STATE"
printf '{"version":1,"modules":["dev"],"packages":[]}\n' >"$STATE/modules.json"
out=$(tom module apply --dry-run)
assert_contains "$out" "modules to add: none" "apply --dry-run resolves preseeded selection"
assert_contains "$out" "packages to install: fd git hyprland neovim ripgrep shared-lib" "apply --dry-run plans missing packages"
assert_eq "$(cat "$STATE/modules.json")" '{"version":1,"modules":["dev"],"packages":[]}' "apply --dry-run does not rewrite state"
out=$(tom module apply)
assert_contains "$out" "packages to install: fd git hyprland neovim ripgrep shared-lib" "apply reconciles preseeded state"
assert_eq "$(state_packages)" $'fd\ngit\nhyprland\nneovim\nripgrep\nshared-lib' "apply records desired packages"
assert_eq "$(mock_packages)" $'fd\ngit\nhyprland\nneovim\nripgrep\nshared-lib' "apply installs missing packages"

reset_state
mkdir -p "$STATE"
printf 'unmanaged\ngit\n' >"$STATE/mock-packages.txt"
out=$(tom module plan dev)
assert_contains "$out" "packages to install: fd hyprland neovim ripgrep shared-lib" "already-installed package is not reinstalled"
tom module add dev >/dev/null
assert_contains "$(mock_packages)" "unmanaged" "add preserves unmanaged packages"
assert_contains "$(mock_packages)" "git" "add keeps preinstalled module package"
tom module remove dev >/dev/null
assert_eq "$(mock_packages)" "unmanaged" "remove keeps unmanaged packages and clears module packages"

reset_state
if out=$(env TOM_PACKAGE_BACKEND=bogus "$PROJECT_ROOT/bin/tom" module plan dev 2>&1); then
  fail "unsupported backend unexpectedly worked"
fi
assert_contains "$out" "unsupported package backend" "unsupported backend error"

# --- the computer itself: real backends, never a pretended change ------------
reset_state
mkdir -p "$TMP/real"
cat >"$TMP/real/pacman" <<EOF
#!/bin/bash
echo "\$*" >>"$TMP/real/calls"
[[ \$1 != -Qq ]] || printf 'git\nneovim\n'
EOF
printf '#!/bin/bash\necho "systemctl $*" >>"%s"\nexit 1\n' "$TMP/real/calls" >"$TMP/real/systemctl"
chmod +x "$TMP/real/pacman" "$TMP/real/systemctl"
own() {
  env -u TOM_STATE_DIR -u TOM_STATE_FILE -u TOM_TARGET_ROOT -u TOM_PACKAGE_BACKEND -u TOM_PKG_BACKEND \
    -u TOM_SERVICE_BACKEND PATH="$TMP/real:$PATH" "$PROJECT_ROOT/bin/tom" "$@"
}
if [[ ! -e /etc/tom/modules.json ]]; then
  assert_contains "$(own module plan dev)" "packages to install: fd hyprland ripgrep shared-lib" "plan asks pacman"
  assert_contains "$(own module add --dry-run dev)" "packages to install: fd hyprland ripgrep shared-lib" "dry run asks pacman"
  if ((EUID != 0)); then
    : >"$TMP/real/calls"
    for change in "add dev" "remove dev" "apply"; do
      # shellcheck disable=SC2086
      if out=$(own module $change 2>&1); then fail "module $change without root must fail"; fi
      assert_contains "$out" "this needs an administrator" "module $change says what is missing"
    done
    assert_eq "$(cat "$TMP/real/calls")" "" "a refused change runs nothing"
    if ! command -v pacman >/dev/null 2>&1; then
      rm "$TMP/real/pacman"
      if out=$(own module add dev 2>&1); then fail "a change without pacman must fail"; fi
      assert_contains "$out" "this computer has no pacman" "a change is not pretended without pacman"
    fi
  fi
  [[ ! -e /etc/tom/modules.json ]] || fail "nothing may be recorded"
fi
assert_eq "$(mock_packages)" "" "nothing was pretended"

echo
echo "Module engine checks passed."
