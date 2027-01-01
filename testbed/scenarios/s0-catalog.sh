#!/bin/bash
# S0 (catalog) — catalog index/schema, app search/install/remove, no ghost apps.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ROOT="$TMP/root"
STATE="$TMP/state"
export TOM_TARGET_ROOT="$ROOT"
export TOM_STATE_DIR="$STATE"
export TOM_CATALOG_FILE="$PROJECT_ROOT/testbed/fixtures/catalog/index.json"
export TOM_CATALOG_SCHEMA="$PROJECT_ROOT/catalog/schema/catalog.schema.json"
export TOM_MOCK_PAYLOADS_DIR="$PROJECT_ROOT/testbed/fixtures/catalog/payloads"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

mkdir -p "$ROOT/usr/share/applications" "$ROOT/usr/local/share/applications" \
  "$ROOT/home/alice/.local/share/applications"

list_desktops() {
  find "$ROOT" -name '*.desktop' -type f | LC_ALL=C sort
}

# --- metadata, help and catalog validation -----------------------------------
out=$(tom help)
assert_contains "$out" "app search" "root help lists app search"
assert_contains "$out" "Search the app catalog" "root help includes app metadata summary"

out=$(tom help app)
assert_contains "$out" "app install" "app group help lists install"
assert_contains "$out" "app remove" "app group help lists remove"

out=$(tom app search --help)
assert_contains "$out" "tom app search <term>" "app search --help uses metadata args"
assert_not_contains "$out" "No apps matching" "app search --help does not execute command"

assert_cmd_fails "app search requires a term" tom app search
assert_cmd_fails "app install requires an id" tom app install
assert_cmd_fails "app remove requires an id" tom app remove

out=$(env TOM_CATALOG_FILE="$PROJECT_ROOT/catalog/index.json" "$PROJECT_ROOT/bin/tom" app search anything)
assert_contains "$out" "No apps matching" "shipped empty catalog validates and searches cleanly"
assert_eq "$(tom app search missing-term)" "No apps matching 'missing-term'." "search with no matches"

mkdir -p "$TMP/bad"
printf '{not json\n' >"$TMP/bad/invalid.json"
if out=$(env TOM_CATALOG_FILE="$TMP/bad/invalid.json" "$PROJECT_ROOT/bin/tom" app search x 2>&1); then
  fail "invalid catalog JSON should fail"
fi
assert_contains "$out" "invalid catalog JSON" "invalid catalog JSON error"

cat >"$TMP/bad/schema.json" <<'EOF'
{"version":1,"apps":[{"id":"Bad_ID","name":"Bad","description":"x","package":"bad","desktop":"bad.desktop"}]}
EOF
if out=$(env TOM_CATALOG_FILE="$TMP/bad/schema.json" "$PROJECT_ROOT/bin/tom" app search x 2>&1); then
  fail "invalid catalog schema should fail"
fi
assert_contains "$out" "does not match pattern" "catalog schema validation error"

if out=$(env TOM_CATALOG_FILE="$TMP/bad/missing.json" "$PROJECT_ROOT/bin/tom" app search x 2>&1); then
  fail "missing catalog file should fail"
fi
assert_contains "$out" "catalog index not found" "missing catalog error"

assert_cmd_fails "unknown app install fails" tom app install not-an-app
assert_cmd_fails "unknown app remove fails" tom app remove not-an-app
assert_cmd_fails "removing uninstalled app fails" tom app remove inkscape

# --- no ghost apps before install --------------------------------------------
out=$(tom app search vector)
assert_contains "$out" "inkscape" "search by description finds inkscape"
assert_contains "$out" "available" "search reports available"
assert_not_contains "$out" "thunderbird" "search excludes non-matching app"
assert_eq "$(list_desktops)" "" "uninstalled catalog entries have no desktop files anywhere"
[[ ! -e $STATE ]] || fail "catalog search must not create state"
pass "catalog search is read-only"

# --- install creates only package-owned real desktop entries -----------------
out=$(tom app install inkscape)
assert_contains "$out" "installed app: inkscape (inkscape)" "install reports success"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "inkscape" "package backend records package"
assert_file "$ROOT/usr/share/applications/inkscape.desktop"
[[ -f $ROOT/usr/share/applications/inkscape.desktop && ! -L $ROOT/usr/share/applications/inkscape.desktop ]] ||
  fail "installed desktop entry should be a real package file"
pass "installed desktop entry is a real package file"
assert_contains "$(cat "$ROOT/usr/share/applications/inkscape.desktop")" "Exec=inkscape %F" "desktop entry is real package content"
[[ ! -e $STATE/modules.json ]] || fail "catalog app install must not write module state"
pass "catalog app install does not touch module state"

out=$(tom app search vector)
assert_contains "$out" "inkscape" "search still finds installed app"
assert_contains "$out" "installed" "search reports installed after install"
assert_eq "$(list_desktops | wc -l | tr -d ' ')" "1" "install creates exactly one desktop entry"

out=$(tom app install inkscape)
assert_contains "$out" "already installed" "second install is idempotent"
assert_eq "$(list_desktops | wc -l | tr -d ' ')" "1" "idempotent install creates no duplicates"

# --- second app, unmanaged desktop files, removal ----------------------------
out=$(tom app search mail)
assert_contains "$out" "thunderbird" "search by name finds thunderbird"
assert_contains "$out" "available" "uninstalled app remains available"

tom app install thunderbird >/dev/null
expected=$(printf '%s\n%s' "$ROOT/usr/share/applications/inkscape.desktop" \
  "$ROOT/usr/share/applications/thunderbird.desktop" | LC_ALL=C sort)
assert_eq "$(list_desktops)" "$expected" "two package-owned desktop files"

printf '[Desktop Entry]\nType=Application\nName=User Tool\nExec=/usr/bin/user-tool\n' \
  >"$ROOT/usr/share/applications/user.desktop"
printf '[Desktop Entry]\nType=Application\nName=Local Tool\nExec=/usr/bin/local-tool\n' \
  >"$ROOT/home/alice/.local/share/applications/local.desktop"

out=$(tom app remove inkscape)
assert_contains "$out" "removed app: inkscape (inkscape)" "remove reports success"
expected=$(printf '%s\n%s\n%s' "$ROOT/home/alice/.local/share/applications/local.desktop" \
  "$ROOT/usr/share/applications/thunderbird.desktop" "$ROOT/usr/share/applications/user.desktop" | LC_ALL=C sort)
assert_eq "$(list_desktops)" "$expected" "remove deletes only the app's package-owned desktop file"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "thunderbird" "remove clears package from backend"
assert_cmd_fails "removing already-removed app fails" tom app remove inkscape

tom app remove thunderbird >/dev/null
expected=$(printf '%s\n%s' "$ROOT/home/alice/.local/share/applications/local.desktop" \
  "$ROOT/usr/share/applications/user.desktop" | LC_ALL=C sort)
assert_eq "$(list_desktops)" "$expected" "unmanaged desktop files preserved after all removals"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "" "mock package backend empty after removals"
assert_eq "$(sed '/^$/d' "$ROOT/usr/share/applications/user.desktop")" \
  $'[Desktop Entry]\nType=Application\nName=User Tool\nExec=/usr/bin/user-tool' "user desktop file content preserved"

out=$(tom app search vector)
assert_contains "$out" "available" "removed app becomes available again"
assert_eq "$(grep -REl '^Exec=.*install' "$ROOT" || true)" "" "no installer stub desktop entries in launcher dirs"

# --- package without real desktop entry is rolled back -----------------------
cat >"$TMP/broken-catalog.json" <<'EOF'
{
  "version": 1,
  "apps": [
    {
      "id": "broken",
      "name": "Broken",
      "description": "Package does not provide its desktop file.",
      "package": "broken",
      "desktop": "broken.desktop"
    }
  ]
}
EOF
if out=$(env TOM_CATALOG_FILE="$TMP/broken-catalog.json" "$PROJECT_ROOT/bin/tom" app install broken 2>&1); then
  fail "app without real desktop entry should fail to install"
fi
assert_contains "$out" "did not provide desktop entry" "missing package desktop error"
assert_eq "$(sed '/^$/d' "$STATE/mock-packages.txt")" "" "failed app install rolls back package"
[[ ! -e $ROOT/usr/share/applications/broken.desktop ]] || fail "failed install must not create placeholder desktop entry"
pass "failed install creates no placeholder desktop entry"

# --- the computer itself: pacman, never a pretended change --------------------
mkdir -p "$TMP/real"
cat >"$TMP/real/pacman" <<EOF
#!/bin/bash
echo "\$*" >>"$TMP/real/calls"
[[ \$1 != -Qq ]] || echo inkscape
EOF
chmod +x "$TMP/real/pacman"
before=$(find "$ROOT" "$STATE" -type f | LC_ALL=C sort)
own() {
  env -u TOM_STATE_DIR -u TOM_STATE_FILE -u TOM_TARGET_ROOT -u TOM_PACKAGE_BACKEND -u TOM_PKG_BACKEND \
    PATH="$TMP/real:$PATH" "$PROJECT_ROOT/bin/tom" app "$@"
}
assert_contains "$(own search inkscape)" "inkscape     installed" "search asks pacman"
if ((EUID != 0)); then
  : >"$TMP/real/calls"
  for change in "install thunderbird" "remove inkscape"; do
    # shellcheck disable=SC2086
    if out=$(own $change 2>&1); then fail "app $change without root must fail"; fi
    assert_contains "$out" "use sudo, or 'tom catalog'" "app $change says what is missing"
  done
  assert_eq "$(cat "$TMP/real/calls")" "" "a refused change runs nothing"
fi
if ! command -v pacman >/dev/null 2>&1; then
  rm "$TMP/real/pacman"
  for change in "install thunderbird" "remove inkscape"; do
    # shellcheck disable=SC2086
    if out=$(own $change 2>&1); then fail "app $change without pacman must fail"; fi
    assert_contains "$out" "this computer has no pacman, so apps cannot be changed" "app $change is not pretended"
  done
fi
[[ ! -e /etc/tom/mock-packages.txt ]] || fail "nothing may be recorded"
assert_eq "$(find "$ROOT" "$STATE" -type f | LC_ALL=C sort)" "$before" "nothing was pretended"
pass "app changes on the computer itself are real or refused"

echo
echo "Catalog checks passed."
