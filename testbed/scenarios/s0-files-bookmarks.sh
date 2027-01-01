#!/bin/bash
# S0 (files bookmarks) — Nautilus/GTK sidebar bookmark seeds and first-session
# XDG folder generation. Verifies seed syntax/URI scheme, XDG user-dirs
# parsing (localized/space paths), missing folders skipped, custom bookmark
# files preserved, dry-run behavior and target-root confinement. Hermetic:
# temp target roots only, no host writes, no GUI/VM.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

for file in config/user-defaults/gtk-3.0/bookmarks \
  config/user-defaults/gtk-4.0/bookmarks lib/tom/files-bookmarks.sh \
  bin/tom-settings-apply packages/install-files.sh; do
  assert_file "$PROJECT_ROOT/$file"
done
for file in lib/tom/files-bookmarks.sh bin/tom-settings-apply packages/install-files.sh; do
  bash -n "$file"
done
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning lib/tom/files-bookmarks.sh bin/tom-settings-apply \
    packages/install-files.sh || fail "bookmark scripts fail shellcheck"
fi
pass "bookmark seed, generator and install map are present and lint-clean"

# --- static seed syntax and targets ------------------------------------------
python3 - "$PROJECT_ROOT" <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
seed_text = None
for version in (3, 4):
    path = root / f"config/user-defaults/gtk-{version}.0/bookmarks"
    text = path.read_text(encoding="utf-8")
    assert text.endswith("\n"), path
    assert text.strip(), f"{path}: empty seed"
    for lineno, line in enumerate(text.splitlines(), 1):
        assert line == line.strip() and line, f"{path}:{lineno}: bad padding/blank line"
        match = re.fullmatch(r"([a-z][a-z0-9+.-]*://\S+)(?: (.+))?", line)
        assert match, f"{path}:{lineno}: malformed bookmark line: {line!r}"
        uri, label = match.group(1), match.group(2)
        scheme = uri.split("://", 1)[0]
        assert scheme in {"file", "recent", "starred", "trash", "network", "computer"}, scheme
        assert scheme != "file", f"{path}:{lineno}: static seed must not hardcode a user path"
        for forbidden in ("~", "$HOME", "${HOME}", "/home/"):
            assert forbidden not in uri, f"{path}:{lineno}: user-dependent seed URI"
        if label is not None:
            assert label.strip() == label, f"{path}:{lineno}: invalid label"
    if seed_text is None:
        seed_text = text
    else:
        assert text == seed_text, "GTK 3 and GTK 4 seeds differ"
lines = seed_text.splitlines()
assert "computer:/// Other Locations" in lines, "seed should expose Other Locations"
assert not any(line.split()[0].startswith(("recent://", "trash://", "network://", "starred://"))
               for line in lines), "built-in Nautilus places must not be duplicated"
for term in ("Finder", "iCloud", "AirDrop", "Macintosh", "macOS"):
    assert term not in seed_text, f"trademark/name leak: {term}"
print(f"ok - {len(lines)} static GTK bookmark seed entries use supported URIs")
PY
pass "bookmark seed files use valid GTK syntax, supported schemes and safe defaults"

# --- first-session generation from XDG user dirs -----------------------------
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
HOME_DIR=/home/ada
SEED3="$PROJECT_ROOT/config/user-defaults/gtk-3.0/bookmarks"
SEED4="$PROJECT_ROOT/config/user-defaults/gtk-4.0/bookmarks"

run_settings() { # <target-root> <args...>
  local root=$1
  shift
  env -i PATH="$PATH" HOME="$HOME_DIR" LC_ALL=C \
    TOM_TARGET_ROOT="$root" "$PROJECT_ROOT/bin/tom" settings "$@"
}

prepare_root() { # <name> -> TARGET
  TARGET="$TMP/$1"
  mkdir -p "$TARGET$HOME_DIR/.config/gtk-3.0" "$TARGET$HOME_DIR/.config/gtk-4.0"
  cp "$SEED3" "$TARGET$HOME_DIR/.config/gtk-3.0/bookmarks"
  cp "$SEED4" "$TARGET$HOME_DIR/.config/gtk-4.0/bookmarks"
}

bookmarks3() { printf '%s' "$TARGET$HOME_DIR/.config/gtk-3.0/bookmarks"; }
bookmarks4() { printf '%s' "$TARGET$HOME_DIR/.config/gtk-4.0/bookmarks"; }

prepare_root generated
cat >"$TARGET$HOME_DIR/.config/user-dirs.dirs" <<'EOF'
# custom and localized XDG folders
XDG_DESKTOP_DIR="$HOME/Bureau"
XDG_DOCUMENTS_DIR="$HOME/Tài liệu"
XDG_DOWNLOAD_DIR="${HOME}/Téléchargements"
XDG_PICTURES_DIR="/home/ada/Images"
XDG_MUSIC_DIR="$HOME/Musique"
XDG_VIDEOS_DIR="$HOME/Vidéos"
EOF
mkdir -p "$TARGET$HOME_DIR/Bureau" "$TARGET$HOME_DIR/Tài liệu" \
  "$TARGET$HOME_DIR/Téléchargements" "$TARGET$HOME_DIR/Images"
run_settings "$TARGET" apply >/dev/null
expected=$'file:///home/ada/Bureau\nfile:///home/ada/T%C3%A0i%20li%E1%BB%87u\nfile:///home/ada/T%C3%A9l%C3%A9chargements\nfile:///home/ada/Images\ncomputer:/// Other Locations'
assert_eq "$(cat "$(bookmarks3)")" "$expected" "GTK 3 generated bookmarks follow XDG dirs"
assert_eq "$(cat "$(bookmarks4)")" "$expected" "GTK 4 generated bookmarks follow XDG dirs"
assert_not_contains "$expected" "Musique" "missing XDG folder is omitted"
assert_not_contains "$expected" "Vidéos" "missing XDG folder is omitted"
assert_not_contains "$expected" "$TARGET" "bookmark URIs never contain the target root"
pass "first session resolves XDG user dirs, percent-encodes paths and skips missing dirs"

# --- custom user bookmarks are never overwritten -----------------------------
custom=$'file:///home/ada/Projects Mine\nrecent:/// Recent'
printf '%s\n' "$custom" >"$(bookmarks3)"
run_settings "$TARGET" apply >/dev/null
assert_eq "$(cat "$(bookmarks3)")" "$custom" "custom GTK 3 bookmarks are preserved"
assert_eq "$(cat "$(bookmarks4)")" "$expected" "unmodified GTK 4 seed still updates"
mkdir -p "$TARGET$HOME_DIR/links"
printf '%s\n' "$custom" >"$TARGET$HOME_DIR/links/custom3"
rm "$(bookmarks3)"
ln -s ../../links/custom3 "$(bookmarks3)"
run_settings "$TARGET" apply >/dev/null
[[ -L $(bookmarks3) ]] || fail "custom bookmark symlink was replaced"
assert_eq "$(cat "$(bookmarks3)")" "$custom" "custom symlinked bookmarks are preserved"
rm "$(bookmarks3)"
pass "existing user bookmarks and symlinked custom files are left alone"

# --- no XDG folders: seed remains (Other Locations only), no broken entries ---
prepare_root nodirs
cat >"$TARGET$HOME_DIR/.config/user-dirs.dirs" <<'EOF'
XDG_DESKTOP_DIR="$HOME/Desktop"
XDG_DOCUMENTS_DIR="$HOME/Documents"
XDG_DOWNLOAD_DIR="$HOME/Downloads"
XDG_PICTURES_DIR="$HOME/Pictures"
XDG_MUSIC_DIR="$HOME/Music"
XDG_VIDEOS_DIR="$HOME/Videos"
EOF
run_settings "$TARGET" apply >/dev/null
cmp -s "$SEED3" "$(bookmarks3)" || fail "absent XDG dirs must not create broken bookmarks"
cmp -s "$SEED4" "$(bookmarks4)" || fail "absent XDG dirs must not create broken GTK 4 bookmarks"
pass "absent XDG folders leave the safe Other Locations seed unchanged"

# --- dry run plans bookmark updates without writing --------------------------
prepare_root dryrun
cat >"$TARGET$HOME_DIR/.config/user-dirs.dirs" <<'EOF'
XDG_DOCUMENTS_DIR="$HOME/Documents"
EOF
mkdir -p "$TARGET$HOME_DIR/Documents"
before=$(cat "$(bookmarks3)")
out=$(run_settings "$TARGET" apply --dry-run)
assert_contains "$out" "update $(bookmarks3)" "dry run plans GTK 3 bookmark update"
assert_contains "$out" "update $(bookmarks4)" "dry run plans GTK 4 bookmark update"
assert_eq "$(cat "$(bookmarks3)")" "$before" "dry run did not write bookmarks"
[[ ! -e $TARGET$HOME_DIR/.config/gtk-3.0/gtk.css ]] || fail "dry run wrote theme files"
pass "dry run plans bookmark updates without writing"

# --- real first-session invocation creates missing bookmark file -------------
prepare_root missing
rm "$(bookmarks3)" "$(bookmarks4)"
cat >"$TARGET$HOME_DIR/.config/user-dirs.dirs" <<'EOF'
XDG_DOWNLOAD_DIR="$HOME/Téléchargements"
EOF
mkdir -p "$TARGET$HOME_DIR/Téléchargements"
run_settings "$TARGET" apply >/dev/null
assert_eq "$(cat "$(bookmarks3)")" $'file:///home/ada/T%C3%A9l%C3%A9chargements\ncomputer:/// Other Locations' \
  "missing bookmark file is created from existing XDG dirs"
assert_eq "$(cat "$(bookmarks4)")" "$(cat "$(bookmarks3)")" "GTK 4 bookmark file matches GTK 3"
pass "missing bookmark files are created from existing XDG folders"

echo
echo "S0 files bookmarks checks passed."
