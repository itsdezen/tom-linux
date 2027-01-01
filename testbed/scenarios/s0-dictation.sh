#!/bin/bash
# S0 (dictation) — backend selection and dispatcher, Voxtype adapter, online-only
# installer path and default config copy. Hermetic: temp HOME/PATH stubs only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for f in bin/tom-dictation bin/tom-dictation-voxtype default/voxtype/config.toml \
  modules/dictation/module.json modules/dictation/fragments/env.d/60-dictation.conf; do
  assert_file "$PROJECT_ROOT/$f"
done
bash -n "$PROJECT_ROOT/bin/tom-dictation" "$PROJECT_ROOT/bin/tom-dictation-voxtype" ||
  fail "dictation scripts parse"
[[ -x $PROJECT_ROOT/bin/tom-dictation && -x $PROJECT_ROOT/bin/tom-dictation-voxtype ]] ||
  fail "dictation scripts are executable"
python3 - "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
manifest = json.loads((root / "modules/dictation/module.json").read_text())
assert manifest["offline"] is False, "dictation module must stay online-only"
assert "voxtype-bin" in manifest["packages"]
for path in (root / "modules/dictation").rglob("*.desktop"):
    raise AssertionError(f"dictation must not ship ghost desktop entries: {path}")
print("ok - dictation module stays online-only with no desktop entries")
PY
pass "dictation commands, default config and online-only module are present"

export HOME="$TMP/home"
export XDG_CONFIG_HOME="$TMP/config"
export TOM_TEST_DICTATION_LOG="$TMP/calls"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$TMP/bin" "$TMP/voxtype-bin" "$TMP/late-bin"
export PATH="$TMP/bin:$PROJECT_ROOT/bin:/usr/bin:/bin"
config="$XDG_CONFIG_HOME/tom/dictation"

cat >"$TMP/bin/voxtype-template" <<'SH'
#!/bin/bash
printf 'voxtype %s\n' "$*" >>"$TOM_TEST_DICTATION_LOG"
if [[ $1 == "status" ]]; then
  printf '%s\n' "${VOXTYPE_STATUS:-idle}"
  exit 0
fi
if [[ -n ${FAIL_SETUP_STEP:-} && $* == "$FAIL_SETUP_STEP" ]]; then
  exit 7
fi
exit "${VOXTYPE_EXIT:-0}"
SH
chmod +x "$TMP/bin/voxtype-template"
cp "$TMP/bin/voxtype-template" "$TMP/voxtype-bin/voxtype"

cat >"$TMP/bin/tom" <<SH
#!/bin/bash
printf 'tom %s\\n' "\$*" >>"\$TOM_TEST_DICTATION_LOG"
if [[ \$* == "modules add --yes dictation" && -z \${MODULE_ADD_FAILS:-} ]]; then
  cp "$TMP/bin/voxtype-template" "$TMP/late-bin/voxtype"
  chmod +x "$TMP/late-bin/voxtype"
  exit 0
fi
if [[ -n \${MODULE_ADD_FAILS:-} ]]; then exit 7; fi
exit 0
SH

cat >"$TMP/bin/systemctl" <<'SH'
#!/bin/bash
printf 'systemctl %s\n' "$*" >>"$TOM_TEST_DICTATION_LOG"
exit "${SERVICE_EXIT:-0}"
SH

cat >"$TMP/bin/tom-hw-vulkan" <<'SH'
#!/bin/bash
exit 1
SH
chmod +x "$TMP/bin/"*

# --- dispatch requires an explicit configured backend ------------------------
if "$PROJECT_ROOT/bin/tom-dictation" start 2>"$TMP/error"; then
  fail "unset backend must fail"
fi
assert_contains "$(cat "$TMP/error")" "No dictation backend configured" "unset backend error"
[[ ! -e $TOM_TEST_DICTATION_LOG ]] || fail "unset backend must not run a provider"
if "$PROJECT_ROOT/bin/tom-dictation" use '../invalid' 2>/dev/null; then
  fail "invalid backend name must be rejected"
fi
pass "dictation requires an explicit configured backend"

# --- Voxtype adapter dispatches start/stop/toggle ----------------------------
printf 'voxtype\n' >"$config"
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" backend >"$TMP/backend"
assert_eq "$(cat "$TMP/backend")" voxtype "configured backend prints"
: >"$TOM_TEST_DICTATION_LOG"
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" start
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" stop
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" toggle
assert_eq "$(cat "$TOM_TEST_DICTATION_LOG")" $'voxtype record start\nvoxtype status\nvoxtype record stop\nvoxtype record toggle' \
  "Voxtype adapter implements start, stop and toggle"
: >"$TOM_TEST_DICTATION_LOG"
VOXTYPE_STATUS=stopped PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" stop
assert_eq "$(cat "$TOM_TEST_DICTATION_LOG")" "voxtype status" "stopped Voxtype needs no stop command"
: >"$TOM_TEST_DICTATION_LOG"
PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" "$PROJECT_ROOT/bin/tom-dictation-voxtype" stop
[[ ! -s $TOM_TEST_DICTATION_LOG ]] || fail "missing voxtype stops quietly"
pass "Voxtype adapter dispatches start, stop and toggle"

# --- switching stops the previous backend and preserves it on failure --------
cat >"$TMP/bin/tom-dictation-future" <<'SH'
#!/bin/bash
printf 'future %s\n' "$*" >>"$TOM_TEST_DICTATION_LOG"
exit "${FUTURE_EXIT:-0}"
SH
chmod +x "$TMP/bin/tom-dictation-future"
: >"$TOM_TEST_DICTATION_LOG"
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" use future
[[ $(cat "$config") == future ]] || fail "use saves a new backend"
assert_eq "$(cat "$TOM_TEST_DICTATION_LOG")" $'voxtype status\nvoxtype record stop' \
  "switching stops the previous backend"
: >"$TOM_TEST_DICTATION_LOG"
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" use future
[[ ! -s $TOM_TEST_DICTATION_LOG ]] || fail "reselecting the same backend does not interrupt it"

printf 'voxtype\n' >"$config"
cat >"$TMP/voxtype-bin/voxtype" <<'SH'
#!/bin/bash
printf 'voxtype %s\n' "$*" >>"$TOM_TEST_DICTATION_LOG"
if [[ $1 == "status" ]]; then echo idle; exit 0; fi
if [[ -n ${FAIL_SETUP_STEP:-} && $* == "$FAIL_SETUP_STEP" ]]; then exit 7; fi
exit "${VOXTYPE_EXIT:-0}"
SH
chmod +x "$TMP/voxtype-bin/voxtype"
if VOXTYPE_EXIT=7 PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" use future 2>"$TMP/error"; then
  fail "failed stop must prevent switching"
fi
[[ $(cat "$config") == voxtype ]] || fail "failed stop preserves the existing backend"
printf 'future\n' >"$config"
if ! FUTURE_EXIT=7 PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" start 2>/dev/null; then
  :
else
  fail "backend failures must propagate"
fi
pass "switching stops recordings, preserves failed stops and propagates errors"

# --- online-only Voxtype installer ------------------------------------------
rm -f "$config" "$TMP/late-bin/voxtype" "$XDG_CONFIG_HOME/voxtype/config.toml"
if MODULE_ADD_FAILS=1 PATH="$TMP/late-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" install voxtype \
  >"$TMP/out" 2>"$TMP/error"; then
  fail "failed module add must fail the installer"
fi
[[ ! -e $config ]] || fail "failed module add must not select a backend"
: >"$TOM_TEST_DICTATION_LOG"
PATH="$TMP/late-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" install voxtype >"$TMP/out"
assert_contains "$(cat "$TOM_TEST_DICTATION_LOG")" "tom modules add --yes dictation" \
  "installer uses the normal online module path"
assert_contains "$(cat "$TOM_TEST_DICTATION_LOG")" "voxtype setup --download --no-post-install" \
  "installer runs Voxtype model setup"
assert_contains "$(cat "$TOM_TEST_DICTATION_LOG")" "voxtype setup systemd" "installer installs Voxtype systemd user unit"
assert_contains "$(cat "$TOM_TEST_DICTATION_LOG")" "systemctl --user enable --now voxtype.service" \
  "installer enables Voxtype user service"
assert_eq "$(cat "$config")" voxtype "installer selects Voxtype after success"
cmp -s "$XDG_CONFIG_HOME/voxtype/config.toml" "$PROJECT_ROOT/default/voxtype/config.toml" ||
  fail "installer copies the shipped Voxtype default config"
assert_contains "$(cat "$TMP/out")" "Voxtype dictation is ready." "installer reports ready"

# Existing custom config is preserved, and an installed Voxtype skips package install.
printf '%s\n' 'custom model configuration' >"$XDG_CONFIG_HOME/voxtype/config.toml"
: >"$TOM_TEST_DICTATION_LOG"
: >"$TOM_TEST_DICTATION_LOG"
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" install voxtype >/dev/null
assert_eq "$(cat "$XDG_CONFIG_HOME/voxtype/config.toml")" 'custom model configuration' \
  "retry preserves custom Voxtype configuration"
! grep -q "tom modules add" "$TOM_TEST_DICTATION_LOG" || fail "installed Voxtype skips module add"

# Failed setup preserves the previous backend and does not overwrite custom config.
printf 'future\n' >"$config"
if FAIL_SETUP_STEP='setup --download --no-post-install' PATH="$TMP/voxtype-bin:$PATH" \
  "$PROJECT_ROOT/bin/tom-dictation" install voxtype >"$TMP/out" 2>"$TMP/error"; then
  fail "failed Voxtype setup must fail"
fi
assert_eq "$(cat "$config")" future "failed setup preserves the previous backend selection"
if SERVICE_EXIT=1 PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" install voxtype \
  >"$TMP/out" 2>"$TMP/error"; then
  fail "failed user service enable must fail"
fi
assert_eq "$(cat "$config")" future "failed user service enable preserves selection"
if PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" install unknown 2>/dev/null; then
  fail "unknown installer backend must fail"
fi
PATH="$TMP/voxtype-bin:$PATH" "$PROJECT_ROOT/bin/tom-dictation" install voxtype >/dev/null
assert_eq "$(cat "$config")" voxtype "successful retry selects Voxtype"
pass "online-only installer copies defaults, runs Voxtype setup and preserves selection on failure"

# Router metadata and no ghost launcher.
out=$("$PROJECT_ROOT/bin/tom" help dictation)
assert_contains "$out" "tom dictation" "tom help dictation routes"
[[ -z $(find "$PROJECT_ROOT" -name '*.desktop' -path '*dictation*' -print -quit) ]] ||
  fail "dictation must not add a desktop launcher"

echo
echo "S0 dictation checks passed."
