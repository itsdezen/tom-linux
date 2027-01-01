#!/bin/bash
# S0 — static checks: identity, schema, assets, anti-ghost-app guard.
# Hermetic: reads only the repository; no network, no writes outside temp.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- required layout ---------------------------------------------------------
for f in README.md LICENSE AGENTS.md THIRD-PARTY-NOTICES.md VERSION \
         docs/architecture.md docs/manual.md docs/development.md docs/status.md modules/schema/module.schema.json \
         i18n/en.json i18n/vi.json i18n/schema/catalog.schema.json \
         bin/tom-i18n bin/tom-update-channel bin/tom-release bin/tom-hw-preflight \
         lib/tom/i18n.py lib/tom/i18n.sh lib/tom/release.py lib/tom/preflight.py lib/tom/hw-preflight.sh lib/tom/hw-preflight.schema.json \
         install/release/release-notes.md.tmpl install/release/github-release-workflow.yml \
         bin/tom-iso-build bin/tom-installer bin/tom-macos-installer install/installer/tom-installer.service \
         install/installer/install-config.example.json install/installer/install-config.schema.json \
         install/macos/README.md install/macos/fixture-host.example.json \
         install/platform/apple-common.sh packages/tom-apple/recipe.json packages/tom-apple-boot/recipe.json \
         catalog/README.md catalog/index.json catalog/modules.json \
         catalog/schema/catalog.schema.json catalog/schema/modules.schema.json \
         bin/tom-repo-catalog-index bin/tom testbed/bin/tom-testbed; do
  assert_file "$PROJECT_ROOT/$f"
done

for d in branding/logo branding/wallpapers catalog cursors/src modules packages styles/classic styles/sleek testbed/scenarios install/profiles install/installer install/macos install/platform/apple install/platform/apple-boot; do
  assert_dir "$PROJECT_ROOT/$d"
done

# --- version -----------------------------------------------------------------
version=$(tr -d '[:space:]' <"$PROJECT_ROOT/VERSION")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?$ ]] || fail "VERSION is not semver: $version"
tom_version_output=$("$PROJECT_ROOT/bin/tom" version) || fail "bin/tom version failed"
grep -qF "tom $version" <<<"$tom_version_output" || fail "tom version does not match VERSION"
pass "tom version reports $version"

# --- JSON schema parses ------------------------------------------------------
python3 -m json.tool "$PROJECT_ROOT/modules/schema/module.schema.json" >/dev/null ||
  fail "module schema is not valid JSON"
pass "module schema JSON parses"

python3 -m json.tool "$PROJECT_ROOT/catalog/schema/catalog.schema.json" >/dev/null ||
  fail "catalog schema is not valid JSON"
python3 -m json.tool "$PROJECT_ROOT/catalog/index.json" >/dev/null ||
  fail "catalog index is not valid JSON"
python3 -m json.tool "$PROJECT_ROOT/catalog/modules.json" >/dev/null ||
  fail "catalog modules data is not valid JSON"
python3 -m json.tool "$PROJECT_ROOT/catalog/schema/modules.schema.json" >/dev/null ||
  fail "catalog modules schema is not valid JSON"
for locale in en vi; do
  python3 -m json.tool "$PROJECT_ROOT/i18n/$locale.json" >/dev/null ||
    fail "i18n/$locale.json is not valid JSON"
  i18n_errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/i18n/schema/catalog.schema.json" \
    -f "$PROJECT_ROOT/lib/tom/validate.jq" "$PROJECT_ROOT/i18n/$locale.json")
  if [[ -n $i18n_errors ]]; then
    printf '%s\n' "$i18n_errors" >&2
    fail "i18n/$locale.json does not match catalog schema"
  fi
done
pass "catalog schema, index/modules data and i18n catalogs JSON parse and validate"

catalog_errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/catalog.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$PROJECT_ROOT/catalog/index.json")
if [[ -n $catalog_errors ]]; then
  printf '%s\n' "$catalog_errors" >&2
  fail "catalog index does not match catalog schema"
fi
pass "catalog index matches catalog schema"

# --- valid SVG sources -------------------------------------------------------
python3 - "$PROJECT_ROOT" <<'PY'
import glob
import os
import sys
import xml.etree.ElementTree as ET

root = sys.argv[1]
svgs = sorted(
    glob.glob(os.path.join(root, "branding", "logo", "*.svg"))
    + glob.glob(os.path.join(root, "branding", "wallpapers", "*.svg"))
    + glob.glob(os.path.join(root, "cursors", "src", "*.svg"))
)
if not svgs:
    sys.exit("no SVG assets found")
for path in svgs:
    try:
        tree = ET.parse(path)
    except ET.ParseError as exc:
        sys.exit(f"invalid SVG {path}: {exc}")
    if not tree.getroot().tag.endswith("svg"):
        sys.exit(f"not an SVG root: {path}")
    text = open(path, encoding="utf-8").read().lower()
    for forbidden in ("apple", "tom and jerry", "talking tom"):
        if forbidden in text:
            sys.exit(f"forbidden reference {forbidden!r} in {path}")
print(f"ok - {len(svgs)} SVG assets parse and pass provenance scan")
PY

# --- one original default wallpaper (light/dark), no extra or third-party wallpaper assets ---
python3 - "$PROJECT_ROOT" <<'PY'
import os
import struct
import sys
import zlib

root = sys.argv[1]
wall = os.path.join(root, "branding", "wallpapers")
expected = [
    "README.md",
    "tom-default-dark.png",
    "tom-default-dark.svg",
    "tom-default-light.png",
    "tom-default-light.svg",
]
actual = sorted(name for name in os.listdir(wall) if os.path.isfile(os.path.join(wall, name)))
assert actual == expected, f"wallpapers: {actual}"

palettes = {
    "light": ("#eff1f3", "#e8ebee", "#edeff1", "#f5f6f8", "#e2e6ea"),
    "dark": ("#1e2126", "#191b1f", "#1d2024", "#25292f", "#1e2228"),
}
for mode, colors in palettes.items():
    svg = open(os.path.join(wall, f"tom-default-{mode}.svg"), encoding="utf-8").read()
    assert 'width="2560"' in svg and 'height="1600"' in svg, f"{mode} wallpaper SVG size"
    for color in colors:
        assert color in svg.lower(), f"{mode} wallpaper palette missing {color}"
    assert 'x1="309.0895" y1="-278.3054" x2="2250.9105" y2="1878.3054"' in svg, \
        f"{mode} wallpaper linear gradient geometry"
    assert 'translate(358.4 128) scale(2176 1440)' in svg, f"{mode} wallpaper top-left glow geometry"
    assert 'translate(2355.2 1408) scale(1920 1440)' in svg, f"{mode} wallpaper bottom-right glow geometry"
    assert 'offset="0.55"' in svg and 'offset="0.64"' in svg and 'offset="0.66"' in svg, \
        f"{mode} wallpaper gradient stops"
    assert "<image" not in svg.lower() and "href=" not in svg.lower(), \
        "wallpaper must be original vector art"
    for forbidden in ("apple", "tom and jerry", "talking tom"):
        assert forbidden not in svg.lower(), f"{mode} wallpaper mentions {forbidden}"

    png = open(os.path.join(wall, f"tom-default-{mode}.png"), "rb").read()
    assert png[:8] == b"\x89PNG\r\n\x1a\n", f"{mode} wallpaper PNG signature"
    pos, chunks, width, height, bit_depth, color_type = 8, [], None, None, None, None
    while pos < len(png):
        length = struct.unpack(">I", png[pos:pos + 4])[0]
        kind = png[pos + 4:pos + 8]
        data = png[pos + 8:pos + 8 + length]
        crc = struct.unpack(">I", png[pos + 8 + length:pos + 12 + length])[0]
        assert crc == zlib.crc32(kind + data) & 0xffffffff, f"{mode} wallpaper PNG CRC {kind}"
        chunks.append(kind)
        if kind == b"IHDR":
            width, height, bit_depth, color_type, compression, filter_method, interlace = struct.unpack(">IIBBBBB", data)
            assert (width, height, bit_depth, compression, filter_method, interlace) == (2560, 1600, 8, 0, 0, 0), \
                f"{mode} wallpaper PNG header"
            assert color_type in (2, 6), f"{mode} wallpaper PNG color type"
        assert kind not in (b"tIME", b"tEXt", b"zTXt", b"iTXt"), \
            f"{mode} wallpaper PNG must not carry timestamp/text metadata"
        pos += 12 + length
    assert chunks[0] == b"IHDR" and chunks[-1] == b"IEND", f"{mode} wallpaper PNG chunks"
    assert b"IDAT" in chunks, f"{mode} wallpaper PNG image data"
assert open(os.path.join(wall, "tom-default-light.png"), "rb").read() != \
    open(os.path.join(wall, "tom-default-dark.png"), "rb").read(), "light and dark wallpapers differ"
print("ok - light and dark Tom default wallpaper assets with no vendor wallpapers")
PY
pass "original light/dark Tom default wallpapers with no vendor wallpaper assets"

python3 - "$PROJECT_ROOT" <<'PY'
import os
import sys

root = sys.argv[1]
image_files = []
for directory, dirs, names in os.walk(root):
    rel_dir = os.path.relpath(directory, root)
    dirs[:] = [name for name in dirs if name not in ("__pycache__", ".git")
               and os.path.normpath(os.path.join(rel_dir, name)) not in ("build", "testbed/cache", "testbed/runs")]
    for name in names:
        if not name.lower().endswith((".png", ".jpg", ".jpeg", ".webp", ".svg")):
            continue
        rel = os.path.relpath(os.path.join(directory, name), root).replace(os.sep, "/")
        if rel.startswith("testbed/cache/") or rel.startswith("testbed/runs/"):
            continue
        lower = rel.lower()
        if "apple" in lower:
            image_files.append(rel)
        if "wallpaper" in lower and rel not in {
            "branding/wallpapers/tom-default-light.svg",
            "branding/wallpapers/tom-default-light.png",
            "branding/wallpapers/tom-default-dark.svg",
            "branding/wallpapers/tom-default-dark.png",
        }:
            image_files.append(rel)
assert not image_files, f"unexpected wallpaper/vendor image assets: {image_files}"
PY
pass "no vendor or extra wallpaper image assets"

# --- no ghost apps: no desktop entry may invoke an installer ----------------
if grep -rIl --include='*.desktop' -E '^Exec=.*install' \
     "$PROJECT_ROOT" >"$TMP/ghost" 2>/dev/null; then
  cat "$TMP/ghost" >&2
  fail "ghost-app desktop entry found in repository"
fi
pass "no ghost-app desktop entries in repository"

# --- shell syntax / lint -----------------------------------------------------
while IFS= read -r -d '' script; do
  bash -n "$script" || fail "bash syntax: ${script#"$PROJECT_ROOT"/}"
done < <(find "$PROJECT_ROOT/bin" "$PROJECT_ROOT/lib" "$PROJECT_ROOT/testbed" "$PROJECT_ROOT/install" "$PROJECT_ROOT/packages/install-files.sh" \
  \( -path "$PROJECT_ROOT/testbed/cache" -o -path "$PROJECT_ROOT/testbed/runs" \) -prune -o \
  -type f \( -name 'tom' -o -name 'tom-*' -o -name 'tom-testbed' -o -name '*.sh' \
    -o -path "$PROJECT_ROOT/install/platform/apple/*" -o -path "$PROJECT_ROOT/install/platform/apple-boot/*" \) \
  ! -name '*.packages' ! -name '*.json' ! -name '*.service' ! -name '*.conf' ! -name '*.rules' -print0)
pass "shell scripts pass bash -n"

if command -v shellcheck >/dev/null 2>&1; then
  while IFS= read -r -d '' script; do
    shellcheck --severity=warning "$script" || fail "shellcheck: ${script#"$PROJECT_ROOT"/}"
  done < <(find "$PROJECT_ROOT/bin" "$PROJECT_ROOT/lib" "$PROJECT_ROOT/testbed" "$PROJECT_ROOT/install" "$PROJECT_ROOT/packages/install-files.sh" \
    \( -path "$PROJECT_ROOT/testbed/cache" -o -path "$PROJECT_ROOT/testbed/runs" \) -prune -o \
    -type f \( -name 'tom' -o -name 'tom-*' -o -name 'tom-testbed' -o -name '*.sh' \
      -o -path "$PROJECT_ROOT/install/platform/apple/*" -o -path "$PROJECT_ROOT/install/platform/apple-boot/*" \) \
  ! -name '*.packages' ! -name '*.json' ! -name '*.service' ! -name '*.conf' ! -name '*.rules' -print0)
  pass "shellcheck passes on scripts"
else
  skip "shellcheck passes on scripts" "shellcheck not installed"
fi

echo
echo "S0 static checks passed."
