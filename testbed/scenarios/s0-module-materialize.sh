#!/bin/bash
# S0 (module materialization) — fragments, services, hooks, rollback, unmanaged files.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

MODULES="$TMP/modules"
ROOT="$TMP/root"
STATE="$TMP/state"
export TOM_MODULES_DIR="$MODULES"
export TOM_TARGET_ROOT="$ROOT"
export TOM_STATE_DIR="$STATE"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

mkdir -p "$MODULES"/{base,app,failhook,collide}

cat >"$MODULES/base/module.json" <<'EOF'
{
  "id": "base",
  "name": "Base",
  "description": "Base dependency with fragments, services and hooks.",
  "category": "work",
  "packages": ["base-pkg", "shared-pkg"],
  "fragments": ["fragments/env.d/10-base.conf", "fragments/etc/tom/base.conf"],
  "services": { "enable": ["base.service"] },
  "hooks": [
    { "event": "install", "script": "hooks/install.sh" },
    { "event": "remove", "script": "hooks/remove.sh" }
  ]
}
EOF

cat >"$MODULES/app/module.json" <<'EOF'
{
  "id": "app",
  "name": "App",
  "description": "Depends on base and owns its own fragment and services.",
  "category": "work",
  "requires": ["base"],
  "packages": ["app-pkg", "shared-pkg"],
  "fragments": ["fragments/app.d/20-app.conf"],
  "services": { "enable": ["app.service"], "disable": ["legacy.service"] },
  "hooks": [
    { "event": "install", "script": "hooks/install.sh" },
    { "event": "remove", "script": "hooks/remove.sh" }
  ]
}
EOF

cat >"$MODULES/failhook/module.json" <<'EOF'
{
  "id": "failhook",
  "name": "Failing hook",
  "description": "Module used to test transactional rollback and recovery.",
  "category": "work",
  "packages": ["fail-pkg"],
  "fragments": ["fragments/fail.conf"],
  "services": { "enable": ["fail.service"] },
  "hooks": [
    { "event": "install", "script": "hooks/install.sh" },
    { "event": "remove", "script": "hooks/remove.sh" }
  ]
}
EOF

cat >"$MODULES/collide/module.json" <<'EOF'
{
  "id": "collide",
  "name": "Collide",
  "description": "Fragment path collides with an unmanaged file.",
  "category": "work",
  "fragments": ["fragments/collide.conf"]
}
EOF

mkdir -p "$MODULES/base/fragments/env.d" "$MODULES/base/fragments/etc/tom" "$MODULES/base/hooks"
mkdir -p "$MODULES/app/fragments/app.d" "$MODULES/app/hooks"
mkdir -p "$MODULES/failhook/fragments" "$MODULES/failhook/hooks"
mkdir -p "$MODULES/collide/fragments"
printf 'base env fragment\n' >"$MODULES/base/fragments/env.d/10-base.conf"
printf 'base etc fragment\n' >"$MODULES/base/fragments/etc/tom/base.conf"
printf 'app fragment\n' >"$MODULES/app/fragments/app.d/20-app.conf"
printf 'fail fragment\n' >"$MODULES/failhook/fragments/fail.conf"
printf 'collide fragment\n' >"$MODULES/collide/fragments/collide.conf"

for mod in base app; do
  cat >"$MODULES/$mod/hooks/install.sh" <<'EOF'
#!/bin/bash
printf 'install %s\n' "$TOM_MODULE_ID" >>"$TOM_TARGET_ROOT/hooks.log"
EOF
  cat >"$MODULES/$mod/hooks/remove.sh" <<'EOF'
#!/bin/bash
printf 'remove %s\n' "$TOM_MODULE_ID" >>"$TOM_TARGET_ROOT/hooks.log"
EOF
done

cat >"$MODULES/failhook/hooks/install.sh" <<'EOF'
#!/bin/bash
printf 'install-%s\n' "$TOM_MODULE_ID" >>"$TOM_TARGET_ROOT/hooks.log"
if [[ ! -f "$TOM_TARGET_ROOT/hook-marker" ]]; then
  printf 'marker\n' >"$TOM_TARGET_ROOT/hook-marker"
fi
if [[ -f "$TOM_TARGET_ROOT/hook-fail" ]]; then
  exit 1
fi
EOF

cat >"$MODULES/failhook/hooks/remove.sh" <<'EOF'
#!/bin/bash
printf 'remove-%s\n' "$TOM_MODULE_ID" >>"$TOM_TARGET_ROOT/hooks.log"
if [[ -f "$TOM_TARGET_ROOT/remove-fail" ]]; then
  exit 1
fi
EOF

reset_env() {
  rm -rf "$ROOT" "$STATE"
  mkdir -p "$ROOT/etc/tom/fragments" "$ROOT/etc/profile.d"
  printf 'unmanaged config\n' >"$ROOT/etc/unmanaged.conf"
  printf 'unmanaged fragment\n' >"$ROOT/etc/tom/fragments/user.conf"
  printf 'unmanaged profile\n' >"$ROOT/etc/profile.d/user.sh"
}

seed_services() {
  mkdir -p "$STATE"
  printf 'legacy.service\n' >"$STATE/mock-services.txt"
}

assert_symlink_to() {
  local path=$1 expected=$2 label=$3
  [[ -L $path ]] || fail "$label: expected symlink: $path"
  assert_eq "$(readlink "$path")" "$expected" "$label symlink target"
}

assert_absent() {
  local path=$1 label=$2
  if [[ -e $path || -L $path ]]; then
    fail "$label: unexpectedly exists: $path"
  fi
  pass "$label absent"
}

assert_unmanaged_intact() {
  assert_eq "$(cat "$ROOT/etc/unmanaged.conf")" "unmanaged config" "unmanaged config preserved"
  assert_eq "$(cat "$ROOT/etc/tom/fragments/user.conf")" "unmanaged fragment" "unmanaged fragment preserved"
  assert_eq "$(cat "$ROOT/etc/profile.d/user.sh")" "unmanaged profile" "unmanaged profile preserved"
}

# --- plan and dry-run are side-effect free -----------------------------------
reset_env
out=$(tom module plan app)
assert_contains "$out" "modules to add: app base" "plan includes dependency closure"
assert_contains "$out" "fragments to link: etc/tom/fragments/app/app.d/20-app.conf etc/tom/fragments/base/env.d/10-base.conf etc/tom/fragments/base/etc/tom/base.conf" "plan lists fragments in order"
assert_contains "$out" "services to enable: app.service base.service" "plan lists service enablement"
assert_contains "$out" "hooks to install: app base" "plan lists install hooks"
[[ ! -e $STATE ]] || fail "plan must not create state directory"
pass "plan does not create state"
[[ ! -e $ROOT/etc/tom/fragments/base && ! -e $ROOT/etc/tom/fragments/app ]] || fail "plan must not link fragments"
pass "plan does not link fragments"
assert_absent "$ROOT/hooks.log" "plan does not run hooks"

seed_services
before_services=$(cat "$STATE/mock-services.txt")
out=$(tom module add --dry-run app)
assert_contains "$out" "services to disable: legacy.service" "dry-run plans disabling an enabled service"
assert_eq "$(cat "$STATE/mock-services.txt")" "$before_services" "dry-run does not touch service backend"
assert_absent "$STATE/modules.json" "dry-run does not write state"
assert_absent "$STATE/mock-packages.txt" "dry-run does not write packages"
assert_absent "$ROOT/hooks.log" "dry-run does not run hooks"
assert_absent "$ROOT/etc/tom/fragments/base" "dry-run does not create base fragment dir"
assert_absent "$ROOT/etc/tom/fragments/app" "dry-run does not create app fragment dir"
assert_unmanaged_intact

# --- add: fragments, services, hooks -----------------------------------------
out=$(tom module add app)
assert_contains "$out" "fragments to link: etc/tom/fragments/app/app.d/20-app.conf etc/tom/fragments/base/env.d/10-base.conf etc/tom/fragments/base/etc/tom/base.conf" "add plans fragment links"
assert_contains "$out" "services to disable: legacy.service" "add disables enabled legacy service"

assert_symlink_to "$ROOT/etc/tom/fragments/base/env.d/10-base.conf" \
  "$MODULES/base/fragments/env.d/10-base.conf" "base env fragment"
assert_symlink_to "$ROOT/etc/tom/fragments/base/etc/tom/base.conf" \
  "$MODULES/base/fragments/etc/tom/base.conf" "base etc fragment"
assert_symlink_to "$ROOT/etc/tom/fragments/app/app.d/20-app.conf" \
  "$MODULES/app/fragments/app.d/20-app.conf" "app fragment"
assert_eq "$(cat "$ROOT/etc/tom/fragments/base/env.d/10-base.conf")" "base env fragment" "fragment content readable"
assert_eq "$(cat "$ROOT/etc/tom/fragments/app/app.d/20-app.conf")" "app fragment" "app fragment content readable"

assert_eq "$(jq -r '.version' "$STATE/modules.json")" "2" "state version 2"
assert_eq "$(jq -r '.modules[]' "$STATE/modules.json")" "app" "explicit module state"
assert_eq "$(jq -r '.packages[]' "$STATE/modules.json")" $'app-pkg\nbase-pkg\nshared-pkg' "managed packages"
assert_eq "$(jq -r '.fragments[]' "$STATE/modules.json")" \
  $'etc/tom/fragments/app/app.d/20-app.conf\netc/tom/fragments/base/env.d/10-base.conf\netc/tom/fragments/base/etc/tom/base.conf' "state fragments"
assert_eq "$(jq -r '.services.enabled[]' "$STATE/modules.json")" $'app.service\nbase.service' "state enabled services"
assert_eq "$(jq -r '.services.disabled[]' "$STATE/modules.json")" "legacy.service" "state disabled services"

assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" $'app-pkg\nbase-pkg\nshared-pkg' "mock packages"
assert_eq "$(sed '/^$/d' "$STATE/mock-services.txt")" $'app.service\nbase.service' "mock services"
assert_eq "$(cat "$ROOT/hooks.log")" $'install base\ninstall app' "install hooks ordered dependencies first"
assert_unmanaged_intact
leftovers=$(find "$STATE" -name '.modules.json.*')
if [[ -n $leftovers ]]; then
  fail "atomic state write left temporary files: $leftovers"
fi
pass "atomic state write leaves no temporary files"

# --- idempotent re-apply and add ---------------------------------------------
links_before=$(find "$ROOT" -type l | LC_ALL=C sort)
state_before=$(cat "$STATE/modules.json")
packages_before=$(cat "$STATE/mock-packages.txt")
services_before=$(cat "$STATE/mock-services.txt")
hooks_before=$(cat "$ROOT/hooks.log")

out=$(tom module apply)
assert_eq "$out" $'modules to add: none\nmodules to remove: none\npackages to install: none\npackages to remove: none\nfragments to link: none\nfragments to unlink: none\nservices to enable: none\nservices to disable: none\nhooks to install: none\nhooks to remove: none' "idempotent apply plan"
assert_eq "$(find "$ROOT" -type l | LC_ALL=C sort)" "$links_before" "idempotent apply keeps same links"
assert_eq "$(cat "$STATE/modules.json")" "$state_before" "idempotent apply keeps state"
assert_eq "$(cat "$STATE/mock-packages.txt")" "$packages_before" "idempotent apply keeps packages"
assert_eq "$(cat "$STATE/mock-services.txt")" "$services_before" "idempotent apply keeps services"
assert_eq "$(cat "$ROOT/hooks.log")" "$hooks_before" "idempotent apply does not rerun hooks"

out=$(tom module add app)
assert_eq "$out" $'modules to add: none\nmodules to remove: none\npackages to install: none\npackages to remove: none\nfragments to link: none\nfragments to unlink: none\nservices to enable: none\nservices to disable: none\nhooks to install: none\nhooks to remove: none' "re-adding selected module is no-op"
assert_eq "$(find "$ROOT" -type l | LC_ALL=C sort)" "$links_before" "re-add creates no duplicate links"
assert_eq "$(cat "$ROOT/hooks.log")" "$hooks_before" "re-add does not rerun hooks"

snapshot=$(find "$ROOT" -print | LC_ALL=C sort; cat "$STATE/modules.json"; cat "$STATE/mock-packages.txt"; cat "$STATE/mock-services.txt")
out=$(tom module apply --dry-run)
assert_contains "$out" "packages to install: none" "apply --dry-run sees no pending work"
assert_eq "$(find "$ROOT" -print | LC_ALL=C sort; cat "$STATE/modules.json"; cat "$STATE/mock-packages.txt"; cat "$STATE/mock-services.txt")" "$snapshot" "apply --dry-run is side-effect free"

# --- fragment target collision preserves user file ---------------------------
mkdir -p "$ROOT/etc/tom/fragments/collide"
printf 'user owned collide file\n' >"$ROOT/etc/tom/fragments/collide/collide.conf"
if out=$(tom module add collide 2>&1); then
  fail "fragment collision should fail"
fi
assert_contains "$out" "already exists and is not owned by Tom" "fragment collision error"
assert_eq "$(cat "$ROOT/etc/tom/fragments/collide/collide.conf")" "user owned collide file" "collision preserves user file"
assert_eq "$(jq -r '.modules[]' "$STATE/modules.json")" "app" "collision leaves state unchanged"

# --- remove restores prior filesystem and state ------------------------------
out=$(tom module remove app)
assert_contains "$out" "fragments to unlink: etc/tom/fragments/app/app.d/20-app.conf etc/tom/fragments/base/env.d/10-base.conf etc/tom/fragments/base/etc/tom/base.conf" "remove plans fragment unlink"
assert_contains "$out" "services to enable: legacy.service" "remove restores previously disabled service"
assert_contains "$out" "services to disable: app.service base.service" "remove disables module services"

assert_absent "$ROOT/etc/tom/fragments/app/app.d/20-app.conf" "app fragment removed"
assert_absent "$ROOT/etc/tom/fragments/base/env.d/10-base.conf" "base env fragment removed"
assert_absent "$ROOT/etc/tom/fragments/base/etc/tom/base.conf" "base etc fragment removed"
assert_absent "$ROOT/etc/tom/fragments/base" "empty base fragment dir pruned"
assert_absent "$ROOT/etc/tom/fragments/app" "empty app fragment dir pruned"
assert_eq "$(cat "$ROOT/etc/tom/fragments/collide/collide.conf")" "user owned collide file" "unmanaged fragment file preserved"
assert_unmanaged_intact

assert_eq "$(jq -r '.modules | length' "$STATE/modules.json")" "0" "state modules empty after remove"
assert_eq "$(jq -r '.packages | length' "$STATE/modules.json")" "0" "state packages empty after remove"
assert_eq "$(jq -r '.fragments | length' "$STATE/modules.json")" "0" "state fragments empty after remove"
assert_eq "$(jq -r '.services.enabled | length' "$STATE/modules.json")" "0" "state enabled services empty after remove"
assert_eq "$(jq -r '.services.disabled | length' "$STATE/modules.json")" "0" "state disabled services empty after remove"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "" "mock packages cleared"
assert_eq "$(sed '/^$/d' "$STATE/mock-services.txt")" "legacy.service" "mock services restored to prior state"
assert_eq "$(cat "$ROOT/hooks.log")" $'install base\ninstall app\nremove app\nremove base' "remove hooks ordered dependents first"

# --- shared explicit dependency survives partial removal ---------------------
reset_env
seed_services
tom module add base >/dev/null
tom module add app >/dev/null
assert_eq "$(jq -r '.modules[]' "$STATE/modules.json")" $'app\nbase' "both explicit selections stored"

out=$(tom module remove app)
assert_contains "$out" "packages to remove: app-pkg" "only app package removed"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" $'base-pkg\nshared-pkg' "shared package survives when dependency remains"
assert_symlink_to "$ROOT/etc/tom/fragments/base/env.d/10-base.conf" \
  "$MODULES/base/fragments/env.d/10-base.conf" "base fragment remains"
assert_absent "$ROOT/etc/tom/fragments/app/app.d/20-app.conf" "app fragment removed while base remains"
assert_eq "$(jq -r '.modules[]' "$STATE/modules.json")" "base" "base remains explicit"
assert_eq "$(jq -r '.services.enabled[]' "$STATE/modules.json")" "base.service" "base service remains enabled"
assert_eq "$(jq -r '.services.disabled | length' "$STATE/modules.json")" "0" "legacy restore no longer owned by app"
assert_eq "$(sed '/^$/d' "$STATE/mock-services.txt")" $'base.service\nlegacy.service' "legacy service restored when app removed"
assert_eq "$(cat "$ROOT/hooks.log")" $'install base\ninstall app\nremove app' "only removed module hook runs"

tom module remove base >/dev/null
assert_absent "$ROOT/etc/tom/fragments/base" "base fragments removed after final removal"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "" "packages empty after base removal"
assert_eq "$(jq -r '.modules | length' "$STATE/modules.json")" "0" "all modules removed"
assert_eq "$(cat "$ROOT/hooks.log")" $'install base\ninstall app\nremove app\nremove base' "final hook order"
assert_unmanaged_intact

# --- install hook failure rolls back and retry recovers ----------------------
reset_env
mkdir -p "$STATE"
printf 'keep-pkg\n' >"$STATE/mock-packages.txt"
printf 'keep.service\n' >"$STATE/mock-services.txt"
printf '' >"$ROOT/hook-fail"

if out=$(tom module add failhook 2>&1); then
  fail "install hook failure should fail"
fi
assert_contains "$out" "hooks failed" "install failure reported"
assert_absent "$STATE/modules.json" "failed apply does not write state"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "keep-pkg" "failed apply rolls back packages"
assert_eq "$(sed '/^$/d' "$STATE/mock-services.txt")" "keep.service" "failed apply rolls back services"
assert_absent "$ROOT/etc/tom/fragments/failhook/fail.conf" "failed apply rolls back fragment link"
assert_absent "$ROOT/etc/tom/fragments/failhook" "failed apply prunes created fragment dirs"
assert_absent "$ROOT/etc/tom/fragments/failhook/fail.conf" "failed apply leaves no partial link"
[[ -f $ROOT/hook-marker ]] || fail "hook should have run before failing"
pass "failing hook ran and marker side effect exists"
assert_unmanaged_intact
leftovers=$(find "$STATE" -name '.modules.json.*')
if [[ -n $leftovers ]]; then
  fail "failed apply left temporary state file: $leftovers"
fi
pass "failed apply leaves no temporary state file"

rm -f "$ROOT/hook-fail"
tom module add failhook >/dev/null
assert_eq "$(jq -r '.modules[]' "$STATE/modules.json")" "failhook" "retry after hook failure recovers state"
assert_symlink_to "$ROOT/etc/tom/fragments/failhook/fail.conf" \
  "$MODULES/failhook/fragments/fail.conf" "retry links fragment"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" $'fail-pkg\nkeep-pkg' "retry installs package and preserves unmanaged package"
assert_eq "$(sed '/^$/d' "$STATE/mock-services.txt")" $'fail.service\nkeep.service' "retry enables service"
assert_eq "$(wc -l <"$ROOT/hook-marker" | tr -d ' ')" "1" "idempotent hook marker not duplicated"

# --- remove hook failure leaves state untouched, retry succeeds --------------
printf '' >"$ROOT/remove-fail"
state_before=$(cat "$STATE/modules.json")
packages_before=$(cat "$STATE/mock-packages.txt")
services_before=$(cat "$STATE/mock-services.txt")
if out=$(tom module remove failhook 2>&1); then
  fail "remove hook failure should fail"
fi
assert_contains "$out" "remove hooks failed" "remove hook failure reported"
assert_eq "$(cat "$STATE/modules.json")" "$state_before" "remove hook failure keeps state"
assert_eq "$(cat "$STATE/mock-packages.txt")" "$packages_before" "remove hook failure keeps packages"
assert_eq "$(cat "$STATE/mock-services.txt")" "$services_before" "remove hook failure keeps services"
assert_symlink_to "$ROOT/etc/tom/fragments/failhook/fail.conf" \
  "$MODULES/failhook/fragments/fail.conf" "remove hook failure keeps fragment"
assert_unmanaged_intact

rm -f "$ROOT/remove-fail"
tom module remove failhook >/dev/null
assert_eq "$(jq -r '.modules | length' "$STATE/modules.json")" "0" "retry remove clears modules"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "keep-pkg" "retry remove keeps unmanaged package"
assert_eq "$(sed '/^$/d' "$STATE/mock-services.txt")" "keep.service" "retry remove restores service backend"
assert_absent "$ROOT/etc/tom/fragments/failhook" "retry remove deletes module fragment dir"
assert_unmanaged_intact

# --- unsupported service backend fails without touching target root ---------
reset_env
if out=$(env TOM_SERVICE_BACKEND=bogus "$PROJECT_ROOT/bin/tom" module plan app 2>&1); then
  fail "unsupported service backend should fail"
fi
assert_contains "$out" "unsupported service backend" "unsupported service backend error"
assert_absent "$ROOT/etc/tom/fragments/app" "unsupported service backend makes no changes"

echo
echo "Module materialization checks passed."
