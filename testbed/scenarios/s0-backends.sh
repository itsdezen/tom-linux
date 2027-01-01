#!/bin/bash
# S0 (real backends) — pacman and systemctl backend seams driven by PATH stubs.
# Never invokes real pacman or systemctl; all host-like state lives under temp.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"
PACMAN_DB="$TMP/pacman-db"
PACMAN_LOG="$TMP/pacman.log"
SVC_STATE="$TMP/services.state"
SVC_LOG="$TMP/systemctl.log"

cat >"$STUB_BIN/pacman" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$PACMAN_LOG"
if [[ -e "$TMP/pacman-fail-query" && \$1 == -Qq ]]; then
  echo "error: database locked" >&2
  exit 1
fi
if [[ -e "$TMP/pacman-fail-install" && \$1 == -S ]]; then
  echo "error: failed to commit transaction" >&2
  exit 1
fi
if [[ -e "$TMP/pacman-fail-remove" && \$1 == -Rns ]]; then
  echo "error: failed to remove" >&2
  exit 1
fi
case "\$1" in
  -Qq)
    if [[ -f "$PACMAN_DB" ]]; then sed '/^\$/d' "$PACMAN_DB"; fi
    ;;
  -S)
    shift
    for arg in "\$@"; do
      [[ \$arg == -* ]] && continue
      printf '%s\n' "\$arg" >>"$PACMAN_DB"
    done
    sed '/^\$/d' "$PACMAN_DB" | LC_ALL=C sort -u >"$PACMAN_DB.tmp"
    mv "$PACMAN_DB.tmp" "$PACMAN_DB"
    ;;
  -Rns)
    shift
    touch "$PACMAN_DB.tmp"
    while IFS= read -r line; do
      [[ -n \$line ]] || continue
      remove=0
      for arg in "\$@"; do
        [[ \$arg == -* ]] && continue
        [[ \$line == "\$arg" ]] && remove=1
      done
      (( remove )) || printf '%s\n' "\$line" >>"$PACMAN_DB.tmp"
    done <"$PACMAN_DB"
    mv "$PACMAN_DB.tmp" "$PACMAN_DB"
    ;;
  -Rsup) printf '%s\n' "\${@:4}" ;;
  -Rnsu) "\$0" -Rns "\${@:2}" ;;
  -Qdq) exit 1 ;;
  -Qqo) exit 1 ;;
  *)
    echo "unexpected pacman invocation: \$*" >&2
    exit 1
    ;;
esac
SH
cat >"$STUB_BIN/systemctl" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$SVC_LOG"
root_arg=\$1
[[ \$root_arg == --root=* ]] || { echo "systemctl stub: missing --root" >&2; exit 1; }
shift
action=\$1
shift
case "\$action" in
  is-enabled)
    shift
    service=\$1
    [[ -f "$SVC_STATE" ]] && grep -qxF "\$service" "$SVC_STATE"
    ;;
  enable)
    service=\$1
    [[ -e "$TMP/systemctl-fail-enable-\$service" ]] && { echo "Failed to enable unit" >&2; exit 1; }
    printf '%s\n' "\$service" >>"$SVC_STATE"
    sed '/^\$/d' "$SVC_STATE" | LC_ALL=C sort -u >"$SVC_STATE.tmp"
    mv "$SVC_STATE.tmp" "$SVC_STATE"
    ;;
  disable)
    [[ -e "$TMP/systemctl-fail-disable" ]] && { echo "Failed to disable unit" >&2; exit 1; }
    service=\$1
    [[ -f "$SVC_STATE" ]] || exit 0
    grep -vxF "\$service" "$SVC_STATE" >"$SVC_STATE.tmp" || true
    mv "$SVC_STATE.tmp" "$SVC_STATE"
    ;;
  *)
    echo "unexpected systemctl invocation: \$action" >&2
    exit 1
    ;;
esac
SH
chmod +x "$STUB_BIN/pacman" "$STUB_BIN/systemctl"

runtime_path="$STUB_BIN:$PROJECT_ROOT/bin:/usr/bin:/bin"
run_pkg() {
  env PATH="$runtime_path" HOME="$TMP/home" LC_ALL=C \
    TOM_PKG_BACKEND=pacman TOM_PACKAGE_BACKEND=pacman \
    TOM_STATE_DIR="$TMP/state" TOM_TARGET_ROOT="$TMP/root" "$@"
}

# --- pacman backend ----------------------------------------------------------
out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-add" --dry-run zlib foo)
assert_contains "$out" "would install: zlib foo" "pacman dry-run plan"
[[ ! -e $PACMAN_DB ]] || fail "pacman dry-run must not change the package database"
if grep -q '^-S' "$PACMAN_LOG"; then
  fail "pacman dry-run must not invoke pacman -S"
fi
pass "pacman backend dry-run reports the plan without installing"

out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-add" zlib foo)
[[ -z $out ]] || fail "pacman add should stay quiet on success: $out"
assert_eq "$(sed '/^$/d' "$PACMAN_DB" | LC_ALL=C sort)" "$(printf 'foo\nzlib')" "pacman database after install"
assert_contains "$(cat "$PACMAN_LOG")" "-S --needed --noconfirm zlib foo" "pacman install command"
run_pkg "$PROJECT_ROOT/bin/tom-pkg-present" zlib foo || fail "pacman present finds installed packages"
if run_pkg "$PROJECT_ROOT/bin/tom-pkg-present" zlib absent; then
  fail "pacman present must fail for a missing package"
fi
run_pkg "$PROJECT_ROOT/bin/tom-pkg-missing" zlib absent || fail "pacman missing detects absent package"
if run_pkg "$PROJECT_ROOT/bin/tom-pkg-missing" zlib foo; then
  fail "pacman missing must be false when all packages are installed"
fi
pass "pacman backend queries installed packages and installs missing ones"

before=$(grep -c '^-S' "$PACMAN_LOG" || true)
run_pkg "$PROJECT_ROOT/bin/tom-pkg-add" zlib foo
after=$(grep -c '^-S' "$PACMAN_LOG" || true)
assert_eq "$after" "$before" "pacman add rerun invokes no install"
run_pkg "$PROJECT_ROOT/bin/tom-pkg-add" --dry-run zlib foo >/dev/null
assert_eq "$(grep -c '^-S' "$PACMAN_LOG" || true)" "$before" "pacman dry-run when current invokes no install"
pass "pacman backend add is idempotent"

out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-drop" --dry-run zlib absent)
assert_contains "$out" "would remove: zlib" "pacman drop dry-run"
if grep -q '^-Rns' "$PACMAN_LOG"; then
  fail "pacman drop dry-run must not invoke pacman -Rns"
fi
out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-drop" zlib absent)
[[ -z $out ]] || fail "pacman drop should stay quiet on success: $out"
assert_eq "$(sed '/^$/d' "$PACMAN_DB")" "foo" "pacman database after drop"
assert_contains "$(cat "$PACMAN_LOG")" "-Rns --noconfirm zlib" "pacman remove command"
out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-drop" absent)
assert_contains "$out" "no installed packages to remove" "pacman drop ignores absent package"
pass "pacman backend drops only installed named packages"

touch "$TMP/pacman-fail-install"
out=""
if out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-add" newpkg 2>&1); then
  fail "pacman install failure must fail the helper"
fi
assert_contains "$out" "pacman failed to install: newpkg" "pacman install failure message"
assert_eq "$(sed '/^$/d' "$PACMAN_DB")" "foo" "pacman failed install leaves database unchanged"
rm -f "$TMP/pacman-fail-install"

touch "$TMP/pacman-fail-remove"
if out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-drop" foo 2>&1); then
  fail "pacman remove failure must fail the helper"
fi
assert_contains "$out" "pacman failed to remove: foo" "pacman remove failure message"
assert_eq "$(sed '/^$/d' "$PACMAN_DB")" "foo" "pacman failed remove leaves database unchanged"
rm -f "$TMP/pacman-fail-remove"

touch "$TMP/pacman-fail-query"
if out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-present" foo 2>&1); then
  fail "pacman query failure must fail the helper"
fi
assert_contains "$out" "pacman failed to list installed packages" "pacman query failure message"
rm -f "$TMP/pacman-fail-query"
pass "pacman backend reports failures clearly without mutating state"

# Invalid names and missing pacman fail clearly before any install.
if out=$(run_pkg "$PROJECT_ROOT/bin/tom-pkg-add" 'BadName' 2>&1); then
  fail "invalid package name must be rejected"
fi
assert_contains "$out" "invalid package name" "invalid name error"
if PATH="/usr/bin:/bin" command -v pacman >/dev/null 2>&1; then
  skip "missing pacman error" "host /usr/bin has pacman"
else
  if out=$(env -i PATH="/usr/bin:/bin" HOME="$TMP/home" \
    TOM_PKG_BACKEND=pacman TOM_STATE_DIR="$TMP/state" \
    "$PROJECT_ROOT/bin/tom-pkg-add" zlib 2>&1); then
    fail "missing pacman must fail clearly"
  fi
  assert_contains "$out" "pacman was not found in PATH" "missing pacman error"
  pass "pacman backend reports a missing pacman"
fi
pass "pacman backend rejects bad names"

# --- systemctl backend through module materialization ------------------------
mods="$TMP/modules"
mkdir -p "$mods/demo"
cat >"$mods/demo/module.json" <<'JSON'
{
  "id": "demo",
  "name": "Demo",
  "description": "Backend seam test module.",
  "packages": ["demo-pkg"],
  "services": { "enable": ["demo.service"], "disable": ["old.service"] }
}
JSON
run_mod() {
  env PATH="$runtime_path" HOME="$TMP/home" LC_ALL=C \
    TOM_TARGET_ROOT="$TMP/root" TOM_STATE_DIR="$TMP/state" \
    TOM_MODULES_DIR="$mods" TOM_PACKAGE_BACKEND=pacman TOM_SERVICE_BACKEND=systemctl \
    "$PROJECT_ROOT/bin/tom" "$@"
}
printf 'old.service\n' >"$SVC_STATE"

out=$(env PATH="$runtime_path" HOME="$TMP/home" LC_ALL=C \
  TOM_TARGET_ROOT="$TMP/root" TOM_STATE_DIR="$TMP/state" \
  TOM_MODULES_DIR="$mods" TOM_PKG_BACKEND=pacman TOM_SERVICE_BACKEND=systemctl \
  "$PROJECT_ROOT/bin/tom" module plan demo)
assert_contains "$out" "packages to install: demo-pkg" "TOM_PKG_BACKEND alias reaches module plan"
out=$(run_mod module add --dry-run demo)
assert_contains "$out" "packages to install: demo-pkg" "module plan uses pacman backend"
assert_contains "$out" "services to enable: demo.service" "module plan uses systemctl backend"
assert_contains "$out" "services to disable: old.service" "module plan sees disabled service"
if grep -q '^root.* enable demo.service' "$SVC_LOG" 2>/dev/null; then
  fail "dry-run must not enable services"
fi
grep -q -- "--root=$TMP/root is-enabled --quiet demo.service" "$SVC_LOG" ||
  fail "systemctl is-enabled must use the target root: $(cat "$SVC_LOG")"
pass "systemctl backend plans from is-enabled with root prefix"

out=$(run_mod module add demo)
assert_contains "$out" "modules to add: demo" "module add materializes with real backend seams"
assert_eq "$(sed '/^$/d' "$PACMAN_DB" | LC_ALL=C sort)" "$(printf 'demo-pkg\nfoo')" "module add installed through pacman"
assert_eq "$(sed '/^$/d' "$SVC_STATE" | LC_ALL=C sort)" "demo.service" "module add enabled through systemctl"
grep -q -- "--root=$TMP/root enable demo.service" "$SVC_LOG" || fail "systemctl enable command uses root prefix"
grep -q -- "--root=$TMP/root disable old.service" "$SVC_LOG" || fail "systemctl disable command uses root prefix"
pass "systemctl backend enables and disables services with root prefix"

run_mod module remove demo >/dev/null
assert_eq "$(sed '/^$/d' "$PACMAN_DB")" "foo" "module remove removed package through pacman"
assert_eq "$(sed '/^$/d' "$SVC_STATE")" "old.service" "module remove restores disabled service through systemctl"
pass "systemctl backend reverses module services on remove"

touch "$TMP/systemctl-fail-enable-demo.service"
if out=$(run_mod module add demo 2>&1); then
  fail "systemctl enable failure must fail module apply"
fi
assert_contains "$out" "systemctl failed to enable demo.service" "systemctl enable failure message"
rm -f "$TMP/systemctl-fail-enable-demo.service"
[[ $(grep -cxF "old.service" "$SVC_STATE") == "1" ]] || fail "failed apply restores service state"
pass "systemctl backend failures are reported clearly and rolled back"

# Missing systemctl is a clear error, not a silent success.
if PATH="/usr/bin:/bin" command -v systemctl >/dev/null 2>&1; then
  skip "missing systemctl error" "host /usr/bin has systemctl"
else
  mv "$STUB_BIN/systemctl" "$TMP/systemctl.saved"
  if out=$(env PATH="$runtime_path" HOME="$TMP/home" TOM_TARGET_ROOT="$TMP/root" \
    TOM_STATE_DIR="$TMP/state" TOM_MODULES_DIR="$mods" TOM_PACKAGE_BACKEND=pacman \
    TOM_SERVICE_BACKEND=systemctl "$PROJECT_ROOT/bin/tom" module plan demo 2>&1); then
    mv "$TMP/systemctl.saved" "$STUB_BIN/systemctl"
    fail "missing systemctl must fail clearly"
  fi
  mv "$TMP/systemctl.saved" "$STUB_BIN/systemctl"
  assert_contains "$out" "systemctl was not found in PATH" "missing systemctl error"
fi
pass "systemctl backend reports a missing systemctl"

echo
echo "S0 backend checks passed."
