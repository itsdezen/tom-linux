#!/bin/bash
# S0 (package helpers) — mock package backend add/present/missing/drop helpers.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export TOM_TARGET_ROOT="$TMP/root"
export TOM_STATE_DIR="$TMP/state"
export TOM_PKG_BACKEND=mock

pkgs="$TOM_STATE_DIR/mock-packages.txt"
installed_list() {
  if [[ -f $pkgs ]]; then
    sed '/^$/d' "$pkgs" | LC_ALL=C sort
  fi
}

assert_cmd_fails "pkg add unknown backend fails" env TOM_PKG_BACKEND=bogus "$PROJECT_ROOT/bin/tom-pkg-add" zlib
assert_cmd_fails "invalid package name rejected" "$PROJECT_ROOT/bin/tom-pkg-add" 'BadName'
assert_cmd_fails "path package name rejected" "$PROJECT_ROOT/bin/tom-pkg-add" '../evil'
pass "package helper rejects invalid backends and package names"

out=$("$PROJECT_ROOT/bin/tom-pkg-add" --dry-run zlib foo)
assert_contains "$out" "would install: zlib foo" "pkg add --dry-run output"
[[ ! -e $pkgs ]] || fail "dry-run add must not create package state"
pass "pkg add --dry-run reports planned installs without state"

"$PROJECT_ROOT/bin/tom-pkg-add" zlib foo bar >/dev/null
assert_eq "$(installed_list)" "$(printf 'bar\nfoo\nzlib')" "mock package state"
assert_cmd_fails "pkg present fails for a missing package" "$PROJECT_ROOT/bin/tom-pkg-present" zlib nope
"$PROJECT_ROOT/bin/tom-pkg-present" zlib foo || fail "all named packages present"
"$PROJECT_ROOT/bin/tom-pkg-present" || fail "present with no arguments is vacuously true"
if "$PROJECT_ROOT/bin/tom-pkg-missing" zlib; then
  fail "missing returns false when all present"
fi
"$PROJECT_ROOT/bin/tom-pkg-missing" zlib nope || fail "missing returns true when any is missing"
assert_cmd_fails "missing returns false for no arguments" "$PROJECT_ROOT/bin/tom-pkg-missing"
pass "pkg present and missing follow all/any semantics"

# Adding the same package again is idempotent and never duplicates state.
"$PROJECT_ROOT/bin/tom-pkg-add" zlib >/dev/null
assert_eq "$(installed_list | uniq -d)" "" "no duplicate package entries after re-add"
assert_eq "$(installed_list | wc -l | tr -d ' ')" "3" "re-add keeps three packages"
"$PROJECT_ROOT/bin/tom-pkg-add" --dry-run zlib
pass "pkg add is idempotent and reports nothing to install when present"

out=$("$PROJECT_ROOT/bin/tom-pkg-drop" --dry-run zlib absent)
assert_contains "$out" "would remove: zlib" "pkg drop --dry-run output"
"$PROJECT_ROOT/bin/tom-pkg-present" zlib || fail "pkg drop --dry-run must not remove packages"
"$PROJECT_ROOT/bin/tom-pkg-drop" zlib absent >/dev/null
assert_cmd_fails "zlib removed by pkg drop" "$PROJECT_ROOT/bin/tom-pkg-present" zlib
"$PROJECT_ROOT/bin/tom-pkg-present" foo bar || fail "pkg drop keeps unnamed packages"
assert_eq "$(installed_list)" "$(printf 'bar\nfoo')" "state after drop"
out=$("$PROJECT_ROOT/bin/tom-pkg-drop" absent)
assert_contains "$out" "no installed packages to remove" "pkg drop ignores absent packages"
"$PROJECT_ROOT/bin/tom-pkg-add" zlib >/dev/null
"$PROJECT_ROOT/bin/tom-pkg-present" zlib || fail "package can be re-added after drop"
pass "pkg drop removes only installed named packages and works off/on again"

# Deferred queue seam.
queue="$TMP/queue"
rm -f "$queue"
TOM_PKG_DEFER=1 TOM_PKG_QUEUE_FILE="$queue" "$PROJECT_ROOT/bin/tom-pkg-add" one two
TOM_PKG_DEFER=1 TOM_PKG_QUEUE_FILE="$queue" "$PROJECT_ROOT/bin/tom-pkg-add" --dry-run three
assert_eq "$(sed '/^$/d' "$queue")" "$(printf 'one\ntwo')" "deferred package queue"
pass "pkg add supports deferred queueing and dry-run queueing"

# The mock backend also stands in for the AUR; s0-online-packages has the real way.
out=$("$PROJECT_ROOT/bin/tom-pkg-aur-add" --dry-run aur-pkg)
assert_contains "$out" "would install: aur-pkg" "AUR mock output"
"$PROJECT_ROOT/bin/tom-pkg-aur-add" aur-pkg >/dev/null
"$PROJECT_ROOT/bin/tom-pkg-present" aur-pkg || fail "pkg aur-add records the package in the mock backend"
"$PROJECT_ROOT/bin/tom-pkg-drop" aur-pkg >/dev/null
assert_cmd_fails "AUR helper rejects unknown backends" env TOM_PKG_BACKEND=bogus "$PROJECT_ROOT/bin/tom-pkg-aur-add" aur-pkg
assert_cmd_fails "AUR helper rejects invalid names" "$PROJECT_ROOT/bin/tom-pkg-aur-add" '../evil'
pass "pkg aur-add works in mock mode and rejects invalid backends and names"

# Root-prefix safe default state when only TOM_TARGET_ROOT is set.
root2="$TMP/root2"
env -u TOM_STATE_DIR -u TOM_STATE_FILE -u TOM_MOCK_PACKAGES_FILE -u TOM_PKG_STATE_FILE \
  TOM_TARGET_ROOT="$root2" TOM_PKG_BACKEND=mock "$PROJECT_ROOT/bin/tom-pkg-add" alpha >/dev/null
[[ -f $root2/etc/tom/mock-packages.txt ]] || fail "mock package state is root-prefixed under TOM_TARGET_ROOT"
[[ ! -e /etc/tom/mock-packages.txt ]] || fail "test must not touch host /etc/tom state"
env -u TOM_STATE_DIR -u TOM_STATE_FILE -u TOM_MOCK_PACKAGES_FILE -u TOM_PKG_STATE_FILE \
  TOM_TARGET_ROOT="$root2" "$PROJECT_ROOT/bin/tom-pkg-present" alpha || fail "root-prefixed present works"
pass "package helpers keep mock state under TOM_TARGET_ROOT"

# Router integration.
out=$("$PROJECT_ROOT/bin/tom" pkg add --dry-run routed-pkg)
assert_contains "$out" "would install: routed-pkg" "tom pkg add route"
"$PROJECT_ROOT/bin/tom" pkg present zlib foo || fail "tom pkg present routes to the helper"
pass "package helpers are routable through bin/tom"

echo
echo "S0 package helper checks passed."
