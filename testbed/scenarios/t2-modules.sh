#!/bin/bash
# T2 (module lifecycle) — offline Custom/Full module resolution through the
# root builder, ISO manifest and installer plan; package/fragment/service
# apply/remove in a booted Arch VM stays a skipped skeleton step.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_write_modules "$TMP/modules"

TOM_MODULES_DIR="$TMP/modules" tom_fixture_root "$TMP/root-custom" "$TMP/mirror" \
  --user alice --profile custom --module demo >/dev/null
python3 - "$TMP/root-custom/etc/tom/install-profile.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["profile"] == "custom"
assert p["modules"] == ["demo", "dep-helper"], p["modules"]
assert p["module_packages"] == ["dep-pkg", "git", "mesa"], p["module_packages"]
print("ok - Custom root image records the resolved module closure and packages")
PY
TOM_MODULES_DIR="$TMP/modules" tom_fixture_root "$TMP/root-full" "$TMP/mirror" \
  --user bob --profile full >/dev/null
python3 - "$TMP/root-full/etc/tom/install-profile.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["profile"] == "full"
assert p["modules"] == ["demo", "dep-helper"], p["modules"]
assert "hidden" not in p["modules"] and "online" not in p["modules"]
assert p["module_packages"] == ["dep-pkg", "git", "mesa"]
print("ok - Full root image preselects only standard offline modules")
PY
pass "Custom and Full installer profiles resolve offline modules in root images"

"$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root-custom" --mirror "$TMP/mirror" \
  --output "$TMP/iso-out" --fixture >/dev/null
python3 - "$TMP/iso-out/iso/tom/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
root_profile = m["root"]["installer_profile"]
assert root_profile["profile"] == "custom"
assert root_profile["modules"] == ["demo", "dep-helper"]
assert m["profiles"]["ids"] == ["custom", "full", "recommended"]
print("ok - ISO manifest embeds the Custom profile and exposes all profiles")
PY
TOM_MODULES_DIR="$TMP/modules" "$PROJECT_ROOT/bin/tom-installer" --plan --platform aarch64 \
  --profile custom --module demo --no-encrypt --disk /dev/vda --mountpoint "$TMP/mnt" \
  --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice \
  >"$TMP/plan.json" 2>/dev/null
python3 - "$TMP/plan.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["installer_profile"]["modules"] == ["demo", "dep-helper"]
args = p["root_build"]["args"]
assert args[args.index("--profile") + 1] == "custom"
assert args[args.index("--module") + 1] == "demo"
print("ok - installer plan passes Custom modules and requirements to tom-root-build")
PY
pass "Custom module selection flows through ISO manifest and installer plan"

if out=$(TOM_MODULES_DIR="$TMP/modules" "$PROJECT_ROOT/bin/tom-installer" --plan \
  --platform aarch64 --profile custom --module hidden --no-encrypt --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture --packages-mode fixture \
  --user alice 2>&1); then
  fail "hidden module must be rejected offline"
fi
assert_contains "$out" "hidden" "hidden module error"
if out=$(TOM_MODULES_DIR="$TMP/modules" "$PROJECT_ROOT/bin/tom-installer" --plan \
  --platform aarch64 --profile custom --module online --no-encrypt --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture --packages-mode fixture \
  --user alice 2>&1); then
  fail "online-only module must be rejected offline"
fi
assert_contains "$out" "not available offline" "online module error"
pass "hidden and online-only modules are rejected by the offline installer"

skip "T2 VM module apply/remove package/fragment/service cleanup" \
  "needs a real Arch VM with installed module packages and systemd; unit coverage lives in s0-module-materialize/ s0-module-engine"

echo
echo "T2 module lifecycle artifact checks passed (VM lifecycle pending)."
