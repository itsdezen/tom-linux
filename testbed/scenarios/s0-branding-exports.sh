#!/bin/bash
# S0 (branding exports) — deterministic offline export of every logo concept:
# wordmark SVG, PNG sizes, ASCII art, contact sheet, index and checksummed
# manifest. All builds happen in temporary directories; no network, no host
# fonts, no external renderer required (missing rsvg-convert/inkscape fails
# clearly when explicitly requested). Final logo is selected
# concept-paw-beans; the other four concepts remain archived explorations.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

command -v python3 >/dev/null || { skip "branding exports" "python3 not found"; exit 0; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

EXPORT="$PROJECT_ROOT/bin/tom-brand-export"
LIB="$PROJECT_ROOT/lib/tom/brand_export.py"
OUT="$PROJECT_ROOT/branding/exports"

for path in \
  bin/tom-brand-export lib/tom/brand_export.py \
  branding/logo/concept-head.svg branding/logo/concept-head-eyes.svg \
  branding/logo/concept-sitting.svg branding/logo/concept-paw.svg \
  branding/logo/concept-paw-beans.svg \
  branding/logo/previews/concept-head-512.png \
  branding/logo/previews/concept-head-eyes-512.png \
  branding/logo/previews/concept-sitting-512.png \
  branding/logo/previews/concept-paw-512.png \
  branding/logo/previews/concept-paw-beans-512.png \
  branding/exports/manifest.json branding/exports/index.md \
  branding/exports/contact-sheet.svg; do
  assert_file "$PROJECT_ROOT/$path"
done
[[ -x $EXPORT ]] || fail "bin/tom-brand-export must be executable"
python3 -B -c 'import py_compile, sys; py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)' \
  "$LIB" "$TMP/brand_export.pyc"
[[ -f $TMP/brand_export.pyc ]] || fail "brand_export.py did not compile"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning "$EXPORT"
fi
out=$("$PROJECT_ROOT/bin/tom" help brand-export)
assert_contains "$out" "Export deterministic offline Tom branding assets" "brand-export router help"
assert_contains "$out" "tom brand-export --check" "brand-export help examples"
pass "brand-export tool, concepts, committed exports and router metadata are present"

# The tool must be offline and must keep the selected logo deterministic.
if grep -Eq '(^|[^A-Za-z_])(socket|urllib|http\.client|requests|ftplib)([^A-Za-z_]|$)' "$LIB"; then
  fail "brand export tool must not reference network code"
fi
pass "brand export tool is offline (no network imports)"

out=$("$EXPORT" --list)
assert_contains "$out" "concept-head" "list concepts"
assert_contains "$out" "concept-head-eyes" "list concepts"
assert_contains "$out" "concept-sitting" "list concepts"
assert_contains "$out" "concept-paw" "list concepts"
assert_contains "$out" "concept-paw-beans" "list concepts"
assert_contains "$out" "Refined solid cat paw silhouette with smooth equal-rim curved cutouts" "list paw title"
assert_contains "$out" "Refined minimal five-bean cat paw print with smooth curved beans" "list paw-beans title"
assert_contains "$out" "concept-paw-beans.svg — Refined minimal five-bean cat paw print with smooth curved beans (selected)" "list selected marker"
[[ $(grep -c '^concept-' <<<"$out") == "5" ]] || fail "list must show all five concepts"
[[ $(grep -c ' (selected)$' <<<"$out") == "1" ]] || fail "list must mark only concept-paw-beans as selected"
order=$(cut -f1 <<<"$out")
assert_eq "$order" $'concept-head\nconcept-head-eyes\nconcept-sitting\nconcept-paw\nconcept-paw-beans' "list concept order"
pass "list shows all five logo concepts in documented order with concept-paw-beans selected"

# Committed exports match the current SVG sources byte-for-byte.
out=$("$EXPORT" --check)
assert_contains "$out" "branding exports match sources" "check output"
assert_contains "$out" "final logo selected: concept-paw-beans" "check output"
assert_not_contains "$out" "no final logo" "check no stale decision"
pass "committed branding exports match sources byte-for-byte with selected final logo"

# Fresh deterministic builds in temporary directories; a second run matches and
# the committed tree is exactly the generated tree.
out=$("$EXPORT" --out "$TMP/out")
assert_contains "$out" "final logo selected: concept-paw-beans" "export output selected"
"$EXPORT" --out "$TMP/out2" >/dev/null
if ! diff -r "$TMP/out" "$TMP/out2" >"$TMP/diff" 2>&1; then
  cat "$TMP/diff" >&2
  fail "two fresh branding exports differ"
fi
if ! diff -r "$OUT" "$TMP/out" >"$TMP/diff-committed" 2>&1; then
  cat "$TMP/diff-committed" >&2
  fail "committed branding exports are not identical to a fresh build"
fi
pass "two fresh branding exports are identical and match the committed tree"

# A managed output directory is refreshed atomically enough for build
# workflows: stale files are removed, while a foreign directory is refused.
printf 'stale\n' >"$TMP/out/stale.txt"
mkdir -p "$TMP/out/stale-dir"
printf 'nested\n' >"$TMP/out/stale-dir/file"
"$EXPORT" --out "$TMP/out" >/dev/null
[[ ! -e $TMP/out/stale.txt && ! -e $TMP/out/stale-dir ]] ||
  fail "re-export must remove stale files from a managed export directory"
mkdir -p "$TMP/foreign"
printf 'keep\n' >"$TMP/foreign/notes.txt"
if out=$("$EXPORT" --out "$TMP/foreign/notes.txt" 2>&1); then
  fail "export must refuse an output path that is a file"
fi
if out=$("$EXPORT" --out "$TMP/foreign" 2>&1); then
  fail "export must refuse a non-export directory"
fi
assert_contains "$out" "refusing to overwrite non-export directory" "foreign output refusal"
assert_eq "$(cat "$TMP/foreign/notes.txt")" "keep" "foreign directory contents preserved"
pass "managed exports refresh cleanly and foreign output directories are refused"

# `--check` reports missing, changed and unexpected files with exit 2.
cp -R "$OUT" "$TMP/drift"
printf 'changed' >>"$TMP/drift/concept-head/concept-head-16.png"
rm "$TMP/drift/concept-head/concept-head-ascii.txt"
printf 'extra\n' >"$TMP/drift/extra.txt"
if out=$("$EXPORT" --check --out "$TMP/drift" 2>&1); then
  fail "--check must fail on drifted exports"
fi
assert_contains "$out" "changed: concept-head/concept-head-16.png" "drift check changed"
assert_contains "$out" "missing: concept-head/concept-head-ascii.txt" "drift check missing"
assert_contains "$out" "unexpected: extra.txt" "drift check unexpected"
pass "--check detects missing, changed and unexpected export files"

# Manifest, checksums, PNG headers/dimensions, SVG validity, ASCII art,
# contact-sheet references and markdown index links all validate.
python3 - "$OUT" "$PROJECT_ROOT" <<'PYM'
import hashlib, json, re, struct, sys
import xml.etree.ElementTree as ET
from pathlib import Path

out = Path(sys.argv[1])
root = Path(sys.argv[2])
manifest = json.loads((out / "manifest.json").read_text())
assert manifest["format"] == 1 and manifest["kind"] == "tom-branding-exports"
assert manifest["generator"] == "bin/tom-brand-export"
assert manifest["renderer"] == "builtin-python"
assert manifest["final_logo_selected"] is True
assert manifest["selected_concept"] == "concept-paw-beans"
assert manifest["product_decision"] == "selected:concept-paw-beans"
assert "pending-user" not in json.dumps(manifest)
assert manifest["sizes"] == [16, 32, 64, 128, 256, 512, 1024]
assert manifest["ascii"] == {"columns": 40, "rows": 20}
assert manifest["wordmark"] == {"width": 640, "height": 256}
assert manifest["contact_sheet"] == {"width": 1200, "height": 1564}
expected_concepts = [
    "concept-head", "concept-head-eyes", "concept-sitting",
    "concept-paw", "concept-paw-beans",
]
assert [c["name"] for c in manifest["concepts"]] == expected_concepts
assert all(isinstance(c.get("selected"), bool) for c in manifest["concepts"])
assert {c["name"]: c["selected"] for c in manifest["concepts"]} == {
    "concept-head": False,
    "concept-head-eyes": False,
    "concept-sitting": False,
    "concept-paw": False,
    "concept-paw-beans": True,
}
paw_info = {
    "concept-paw": (
        "Refined solid cat paw silhouette with smooth equal-rim curved cutouts",
        "Archived exploration (not selected): smooth equal-rim curves, plump egg-shaped beans, rounded shield pad and original unique plump silhouette; works at 16 px",
    ),
    "concept-paw-beans": (
        "Refined minimal five-bean cat paw print with smooth curved beans",
        "Selected final Tom logo: evenly spaced smooth curved plump beans, rounded pad and original unique plump silhouette; works at 16 px",
    ),
}
for concept in manifest["concepts"]:
    if concept["name"] in paw_info:
        assert concept["title"] == paw_info[concept["name"]][0], concept["name"]
assert len(manifest["files"]) == 47

actual = {
    path.relative_to(out).as_posix()
    for path in out.rglob("*")
    if path.is_file() or path.is_symlink()
}
listed = {entry["path"] for entry in manifest["files"]}
assert listed == actual - {"manifest.json"}, listed ^ (actual - {"manifest.json"})
assert len(actual) == 48, len(actual)
assert not any(path.is_symlink() for path in out.rglob("*")), "exports must not contain symlinks"
assert all(entry["bytes"] > 0 for entry in manifest["files"])

for entry in manifest["files"]:
    data = (out / entry["path"]).read_bytes()
    assert len(data) == entry["bytes"], entry["path"]
    assert hashlib.sha256(data).hexdigest() == entry["sha256"], entry["path"]
    if entry["kind"] == "mark-png":
        assert data[:8] == b"\x89PNG\r\n\x1a\n", entry["path"]
        width, height = struct.unpack(">2I", data[16:24])
        assert (width, height) == (entry["width"], entry["height"]) == (entry["height"], entry["height"])
        assert data[-8:-4] == b"IEND", entry["path"]
    elif entry["kind"] in ("wordmark-svg", "contact-sheet"):
        tree = ET.fromstring(data)
        assert tree.tag.endswith("svg"), entry["path"]
    elif entry["kind"] == "ascii-art":
        lines = data.decode("utf-8").splitlines()
        assert len(lines) == 20 and all(len(line) <= 40 for line in lines), entry["path"]
        assert any("@" in line for line in lines), entry["path"]

for concept in manifest["concepts"]:
    source = root / "branding" / "logo" / concept["source"]
    assert source.is_file(), concept["source"]
    assert hashlib.sha256(source.read_bytes()).hexdigest() == concept["source_sha256"]
    assert concept["title"] and concept["wordmark"] and concept["ascii"]
    preview = root / "branding" / "logo" / "previews" / f"{concept['name']}-512.png"
    assert preview.is_file(), preview
    preview_data = preview.read_bytes()
    assert preview_data[:8] == b"\x89PNG\r\n\x1a\n", preview
    assert struct.unpack(">2I", preview_data[16:24]) == (512, 512), preview
    assert preview_data[-8:-4] == b"IEND", preview
    assert sorted(concept["png"], key=int) == [str(size) for size in manifest["sizes"]]
    for size in manifest["sizes"]:
        rel = concept["png"][str(size)]
        assert rel == f"{concept['name']}/{concept['name']}-{size}.png"
        width, height = struct.unpack(">2I", (out / rel).read_bytes()[16:24])
        assert width == height == size
    wordmark = (out / concept["wordmark"]).read_text()
    assert 'viewBox="0 0 640 256"' in wordmark
    assert "no final logo" not in wordmark.lower()
    if concept["name"] == "concept-paw-beans":
        assert "selected final logo: concept-paw-beans" in wordmark.lower()
        assert "final logo lockup" in wordmark.lower()
        assert "archived" not in wordmark.lower()
    else:
        assert "archived logo concept" in wordmark.lower()
        assert "archived, not selected" in wordmark.lower()
        assert "selected final logo" not in wordmark.lower()
    assert source.read_text().split("<svg", 1)[1].split(">", 1)[1].rsplit("</svg>", 1)[0].strip() in wordmark

# All five concepts actually differ in both PNG and ASCII output.
png_hashes = {
    hashlib.sha256((out / c["png"]["256"]).read_bytes()).hexdigest()
    for c in manifest["concepts"]
}
ascii_hashes = {
    hashlib.sha256((out / c["ascii"]).read_bytes()).hexdigest()
    for c in manifest["concepts"]
}
assert len(png_hashes) == 5 and len(ascii_hashes) == 5

# Contact sheet is valid SVG, uses the wrapped 3-column grid dimensions and
# every local image/reference resolves for all five concepts.
sheet = (out / "contact-sheet.svg").read_text()
sheet_root = ET.fromstring(sheet)
assert sheet_root.get("viewBox") == "0 0 1200 1564", sheet_root.attrib
assert sheet_root.get("width") == "1200" and sheet_root.get("height") == "1564"
assert "no final logo" not in sheet.lower()
assert "Selected final logo: concept-paw-beans" in sheet
assert "archived explorations" in sheet
assert sheet.count(">FINAL</text>") == 1 and sheet.count(">ARCHIVED</text>") == 4
assert sheet.count('stroke-width="4"') == 1
assert ">Selected final logo</text>" in sheet
assert sheet.count(">Archived exploration (not selected)</text>") == 4
refs = re.findall(r'href="([^"]+)"', sheet)
expected_refs = set()
for concept in manifest["concepts"]:
    expected_refs.add(f"{concept['name']}/{concept['name']}-256.png")
    expected_refs.add(f"{concept['name']}/{concept['name']}-wordmark.svg")
assert len(refs) == 10 and set(refs) == expected_refs, refs
for ref in refs:
    assert ref.startswith("concept-") and (out / ref).is_file(), ref

# Index markdown links all resolve inside the export tree.
index = (out / "index.md").read_text()
assert "no final logo" not in index.lower()
assert "Selected final logo: `concept-paw-beans`." in index
assert "| `concept-paw-beans` | **selected final logo** |" in index
assert "archived exploration" in index
assert "(1200x1564, wrapped 3-column card grid; selected final logo `concept-paw-beans` highlighted)" in index
for title, note in paw_info.values():
    assert title in index and note in index, (title, note)
    assert re.sub(r"\s+", " ", title) in re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", sheet))
    assert note.split(":", 1)[0] in sheet, note
links = re.findall(r"\]\(([^)]+)\)", index)
assert links
for link in links:
    if link.startswith(("http://", "https://", "#")):
        continue
    target = (out / link).resolve()
    assert target.exists(), link
print("ok - manifest, checksums, dimensions, SVG validity, ASCII and index links")
PYM
pass "manifest checksums/dimensions, PNG headers, SVG/ASCII content and index links validate"

# A restricted PATH without rsvg-convert/inkscape still builds via the
# built-in renderer, and explicitly asking for an absent external tool fails
# clearly without falling back or writing partial output.
mkdir -p "$TMP/pathbin"
for tool in dirname python3; do
  ln -s "$(command -v "$tool")" "$TMP/pathbin/$tool"
done
PATH="$TMP/pathbin" "$EXPORT" --renderer builtin --out "$TMP/restricted" >"$TMP/restricted.out"
assert_contains "$(cat "$TMP/restricted.out")" "renderer builtin-python" "restricted PATH builtin export"
diff -r "$OUT" "$TMP/restricted" >/dev/null ||
  fail "builtin export with restricted PATH must still match committed exports"
for tool in rsvg-convert inkscape; do
  if out=$(PATH="$TMP/pathbin" "$EXPORT" --renderer "$tool" --out "$TMP/no-$tool" 2>&1); then
    fail "explicit missing renderer $tool must fail"
  fi
  assert_contains "$out" "renderer not found on PATH: $tool" "missing renderer message"
  assert_contains "$out" "use --renderer builtin" "missing renderer hint"
  [[ ! -e $TMP/no-$tool ]] || fail "missing renderer must not write output"
done
pass "built-in renderer works offline on a restricted PATH; missing external tools fail clearly"

# Source errors are actionable and never overwrite outputs.
if out=$("$EXPORT" --source "$TMP/missing-source" --out "$TMP/bad1" 2>&1); then
  fail "missing concept directory must fail"
fi
assert_contains "$out" "concept directory not found" "missing source message"
mkdir -p "$TMP/empty-source"
if out=$("$EXPORT" --source "$TMP/empty-source" --out "$TMP/bad2" 2>&1); then
  fail "empty concept directory must fail"
fi
assert_contains "$out" "no concept-" "empty source message"
mkdir -p "$TMP/bad-source"
printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>\n' \
  >"$TMP/bad-source/concept-bad.svg"
if out=$("$EXPORT" --source "$TMP/bad-source" --out "$TMP/bad3" 2>&1); then
  fail "unsupported SVG element must fail"
fi
assert_contains "$out" "concept-bad.svg" "bad source names file"
assert_contains "$out" "unsupported SVG element" "unsupported SVG message"
mkdir -p "$TMP/bad-source2"
printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path fill="url(#g)" d="M0 0L10 0L10 10Z"/></svg>\n' \
  >"$TMP/bad-source2/concept-bad2.svg"
if out=$("$EXPORT" --source "$TMP/bad-source2" --out "$TMP/bad4" 2>&1); then
  fail "non-solid SVG fill must fail"
fi
assert_contains "$out" "only solid #rrggbb fills are supported" "non-solid fill message"
printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M0 0A1 1 0 0 1 5 5Z"/></svg>\n' \
  >"$TMP/bad-source2/concept-bad2.svg"
if out=$("$EXPORT" --source "$TMP/bad-source2" --out "$TMP/bad5" 2>&1); then
  fail "unsupported SVG path command must fail"
fi
assert_contains "$out" "SVG path command 'A' is not supported" "unsupported path command message"
[[ ! -e $TMP/bad1 && ! -e $TMP/bad2 && ! -e $TMP/bad3 && ! -e $TMP/bad4 && ! -e $TMP/bad5 ]] ||
  fail "failed exports must not create output directories"
pass "missing sources, unsupported SVG elements/fills/commands and errors fail cleanly"

# Packaged ownership stays accurate.
assert_contains "$(cat "$PROJECT_ROOT/branding/logo/README.md")" "concept-paw-beans" "logo README paw concept"
assert_contains "$(cat "$PROJECT_ROOT/branding/logo/README.md")" "selected final logo" "logo README selected note"
assert_file "$PROJECT_ROOT/branding/exports/manifest.json"
assert_file "$PROJECT_ROOT/branding/logo/README.md"
pass "branding README and source/export tree are present"

echo
echo "S0 branding export checks passed."
