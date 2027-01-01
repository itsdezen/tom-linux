#!/bin/bash
# T3 (catalog / no ghost app) — installed root/ISO contains only real package
# .desktop entries (no installer stubs or placeholder launchers); real catalog
# install/launch/remove inside a booted VM remains a skipped skeleton step.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root" "$TMP/mirror" --user alice --profile recommended >/dev/null
"$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/iso-out" --fixture >/dev/null

mkdir -p "$TMP/installed-root"
tar -xJf "$TMP/iso-out/iso/tom/root/root.tar.xz" -C "$TMP/installed-root"
python3 - "$TMP/installed-root" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
apps = root / "usr/share/applications"
desktop_files = sorted(apps.glob("*.desktop")) if apps.is_dir() else []
assert any(p.name == "tom-settings.desktop" for p in desktop_files), desktop_files
for path in desktop_files:
    text = path.read_text()
    for line in text.splitlines():
        if line.startswith("Exec="):
            lowered = line.lower()
            assert "install" not in lowered, (path, line)
settings = (apps / "tom-settings.desktop").read_text()
assert "Exec=/usr/bin/tom settings show" in settings
assert "TryExec=/usr/bin/tom" in settings
for extra_dir in ("usr/local/share/applications", "etc/xdg/autostart"):
    target = root / extra_dir
    if target.is_dir():
        assert not list(target.glob("*.desktop")), list(target.glob("*.desktop"))
print("ok - installed root exposes only real .desktop entries and no installer stubs")
PY
if grep -rIl --include='*.desktop' -E '^Exec=.*install' \
  "$TMP/installed-root" >"$TMP/ghost" 2>/dev/null; then
  cat "$TMP/ghost" >&2
  fail "ghost-app desktop entry in installed root"
fi
pass "T3 installed root/ISO passes the no-ghost-app scan"

# The catalog index ships without placeholder desktop files in the repository.
assert_file "$PROJECT_ROOT/catalog/index.json"
python3 - "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
catalog = json.loads((root / "catalog/index.json").read_text())
assert isinstance(catalog.get("apps", []), list)
# No catalog app may be represented by a shipped .desktop stub in the repo.
for app in catalog.get("apps", []):
    app_id = app.get("id") if isinstance(app, dict) else None
    if app_id:
        for path in root.rglob(f"{app_id}.desktop"):
            if ".git" not in path.parts:
                raise SystemExit(f"catalog app {app_id} has a ghost desktop entry: {path}")
print("ok - catalog index has no repository desktop stubs")
PY
pass "catalog entries exist only in the catalog, not as repository ghost launchers"

skip "T3 VM catalog install/launch/remove from local repo" \
  "needs a real Arch VM with a booted desktop/shell; unit coverage lives in s0-catalog"

echo
echo "T3 catalog/no-ghost artifact checks passed (VM launch flow pending)."
