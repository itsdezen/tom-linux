#!/bin/bash
# S0 (user manual audit) — the manual exists, is valid Markdown with local
# links resolving, and ships with the tom package. Hermetic: read-only repo.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

assert_file "$PROJECT_ROOT/docs/manual.md"
assert_file "$PROJECT_ROOT/docs/architecture.md"
[[ -s $PROJECT_ROOT/docs/manual.md ]] || fail "docs/manual.md is empty"
pass "user manual files are present"

python3 - "$PROJECT_ROOT" <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
manual = root / "docs/manual.md"
text = manual.read_text(encoding="utf-8")
assert text.startswith("# Tom user manual\n"), "manual title"
headings = [line[3:].strip() for line in text.splitlines() if line.startswith("## ")]
for required in ("What Tom is", "Installing Tom", "Command reference"):
    assert required in headings, f"manual missing section: {required}"
def slug(value):
    value = re.sub(r"`", "", value).strip().lower()
    value = re.sub(r"[^\w\s-]", "", value)
    return re.sub(r"\s+", "-", value)
anchors = {slug(m.group(1)) for m in re.finditer(r"^#{1,6}\s+(.+?)\s*$", text, re.M)}
links = 0
for match in re.finditer(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)", text):
    link = match.group(1)
    if link.startswith(("http://", "https://", "mailto:", "tel:", "#")):
        continue
    target, _, anchor = link.partition("#")
    dest = (manual.parent / target).resolve()
    assert dest.is_file(), f"manual broken link target: {link}"
    if anchor:
        assert anchor.lower() in anchors, f"manual broken anchor: {link}"
    links += 1
assert links >= 1, "manual should link to installed architecture doc"
print(f"ok - manual has {len(headings)} sections and {links} local links")
PY
pass "manual structure and local links are valid"

grep -qF 'install_doc manual.md' "$PROJECT_ROOT/packages/install-files.sh" ||
  fail "packages/install-files.sh must install docs/manual.md"
grep -qF 'usr/share/tom/docs/manual.md' "$PROJECT_ROOT/testbed/lib/ownership_coverage.py" ||
  fail "ownership_coverage.py must require installed usr/share/tom/docs/manual.md"
if grep -qE '^docs/manual\.md$' "$PROJECT_ROOT/packages/dev-only.list"; then
  fail "docs/manual.md must not be listed as dev-only"
fi
bash "$PROJECT_ROOT/packages/install-files.sh" tom "$TMP/tom-pkg" >/dev/null
assert_file "$TMP/tom-pkg/usr/share/tom/docs/manual.md"
assert_file "$TMP/tom-pkg/usr/share/tom/docs/architecture.md"
cmp -s "$PROJECT_ROOT/docs/manual.md" "$TMP/tom-pkg/usr/share/tom/docs/manual.md" ||
  fail "staged tom package manual differs from docs/manual.md"
pass "tom package stages docs/manual.md verbatim"

echo
echo "S0 manual audit checks passed."
