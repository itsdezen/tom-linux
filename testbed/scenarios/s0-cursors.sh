#!/bin/bash
# S0 (cursors) — building tom-cursors from its drawings, installing it,
# choosing it with the theme, and what happens when any of that fails.
# xcursorgen, hyprcursor-util, hyprctl and gsettings are stand-ins here.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

command -v python3 >/dev/null || { skip "cursors" "python3 not found"; exit 0; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME TOM_TARGET_ROOT HYPRLAND_INSTANCE_SIGNATURE TOM_CURSOR_SOURCE
export XDG_DATA_DIRS="$TMP/system/share" HOME="$TMP/home"
mkdir -p "$HOME"
TOM="$PROJECT_ROOT/bin/tom"

cursor() {
  "$TOM" cursor "$@"
}

for file in "$PROJECT_ROOT"/bin/tom-cursor-* "$PROJECT_ROOT/lib/tom/cursor.sh"; do
  bash -n "$file"
done
if command -v shellcheck >/dev/null; then
  (cd "$PROJECT_ROOT/bin" && shellcheck -x --severity=warning tom-cursor-*)
fi

# --- the real theme ----------------------------------------------------------
cursor build --output "$TMP/theme" >/dev/null &
first=$!
cursor build --output "$TMP/again" >/dev/null
wait "$first" || fail "build"

listing() { # <directory>: its files with checksums, and its links
  (cd "$1" && find . -type f -exec cksum {} + | sort && find . -type l -exec sh -c 'echo "$1 $(readlink "$1")"' _ {} \; | sort)
}
assert_eq "$(listing "$TMP/again")" "$(listing "$TMP/theme")" "a second build has the same bytes"
[[ ! -e $PROJECT_ROOT/cursors/__pycache__ ]] || fail "the build left files next to its sources"

python3 - "$TMP/theme" "$PROJECT_ROOT/cursors/theme.json" <<'PY' || fail "the built theme"
import json, struct, sys, zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

theme, source = Path(sys.argv[1]), json.loads(Path(sys.argv[2]).read_text())
manifest = dict(line.split(" = ", 1) for line in (theme / "manifest.hl").read_text().splitlines())
assert manifest["name"] == "tom-cursors" and manifest["cursors_directory"] == "hyprcursors", manifest
assert (theme / "index.theme").read_text().startswith("[Icon Theme]\nName=Tom\n")

# What cursor-shape-v1 and CSS can ask for, and the X11 names of old apps.
wanted = """default context-menu help pointer progress wait cell crosshair text vertical-text alias copy move no-drop
  not-allowed grab grabbing e-resize n-resize ne-resize nw-resize s-resize se-resize sw-resize w-resize ew-resize ns-resize
  nesw-resize nwse-resize col-resize row-resize all-scroll zoom-in zoom-out dnd-ask all-resize
  left_ptr top_left_arrow right_ptr xterm hand1 hand2 watch left_ptr_watch fleur crosshair sb_h_double_arrow
  sb_v_double_arrow top_left_corner top_right_corner bottom_left_corner bottom_right_corner left_side right_side top_side
  bottom_side question_arrow X_cursor center_ptr""".split()
missing = [name for name in wanted if not (theme / "cursors" / name).exists()]
assert not missing, f"no cursor for {missing}"

for name, cursor in source["cursors"].items():
    frames = cursor.get("frames", 1)
    data = (theme / "cursors" / name).read_bytes()
    magic, header, version, count = struct.unpack_from("<4s3I", data)
    assert (magic, header, version, count) == (b"Xcur", 16, 0x10000, frames * len(source["sizes"])), name
    pictures, end = {}, 16 + 12 * count
    for i in range(count):
        kind, size, at = struct.unpack_from("<3I", data, 16 + 12 * i)
        chunk = struct.unpack_from("<9I", data, at)
        assert at == end and kind == 0xFFFD0002 and chunk[:6] == (36, kind, size, 1, size, size), f"{name}: chunk {i}"
        x, y, delay = chunk[6:]
        assert x < size and y < size and delay == cursor.get("delay", 0), f"{name}: hotspot or delay"
        pixels = data[at + 36:at + 36 + size * size * 4]
        end = at + 36 + len(pixels)
        quads = [pixels[p:p + 4] for p in range(0, len(pixels), 4)]
        assert all(max(q[:3]) <= q[3] for q in quads), f"{name}: colors must be premultiplied"
        # Legible on any background: solid black and solid white are both there.
        if size >= 32:
            assert b"\0\0\0\xff" in quads and b"\xff\xff\xff\xff" in quads, f"{name}: black and white at {size}"
        assert any(q[3] > 200 for p, q in enumerate(quads) if abs(p % size - x) <= size / 7 and abs(p // size - y) <= size / 7), \
            f"{name}: nothing is drawn at the hotspot"
        pictures.setdefault(size, []).append(pixels)
    assert end == len(data) and list(pictures) == source["sizes"], name
    assert all(len(set(same)) == frames for same in pictures.values()), f"{name}: frames differ"

    with zipfile.ZipFile(theme / "hyprcursors" / f"{name}.hlc") as pack:
        assert pack.testzip() is None
        meta = [line.split(" = ", 1) for line in pack.read("meta.hl").decode().splitlines()]
        drawings = [value.split(", ") for key, value in meta if key == "define_size"]
        assert len(drawings) == frames and all(d[0] == "0" and int(d[2] if frames > 1 else 0) == cursor.get("delay", 0) for d in drawings), name
        assert sorted(pack.namelist()) == sorted(["meta.hl", *(d[1] for d in drawings)]), name
        for drawing in drawings:
            root = ET.fromstring(pack.read(drawing[1]))
            assert root.get("viewBox") == "0 0 24 24", name
        assert [value for key, value in meta if key == "define_override"] == cursor.get("aliases", []), name
        assert all(0 <= float(value) < 1 for key, value in meta if key.startswith("hotspot")), name
    for alias in cursor.get("aliases", []):
        link = theme / "cursors" / alias
        assert link.is_symlink() and link.resolve() == (theme / "cursors" / name).resolve(), alias
PY
pass "the built theme"

# --- install, choose, remove -------------------------------------------------
part_install() {
  local INSTALLED="$HOME/.local/share/icons/tom-cursors"
  assert_eq "$(cursor status --json | jq -c '[.theme, .size, .installed]')" '["tom-cursors",24,false]' "nothing is installed at first"
  assert_contains "$(cursor status)" "tom cursor install" "status says what to do"
  assert_eq "$(cursor install --dry-run "$TMP/theme")" "create $INSTALLED" "dry run"
  [[ ! -e $INSTALLED ]] || fail "a dry run installed the theme"
  cursor install "$TMP/theme" >/dev/null
  assert_eq "$(listing "$INSTALLED")" "$(listing "$TMP/theme")" "the installed copy"
  assert_eq "$(cursor install "$TMP/again")" "no changes" "a second install"
  assert_eq "$(cursor status --json | jq -c '[.path, .hyprcursor, .xcursor, .current]')" "[\"$INSTALLED\",true,true,true]" "status"
  echo '{"id": "tom-cursors", "cursors": 30, "source": "old"}' >"$INSTALLED/tom-cursors.json"
  assert_contains "$(cursor status)" "current: no" "an old build is noticed"
  assert_eq "$(cursor install --dry-run "$TMP/theme")" "update $INSTALLED" "and replaced"
  cursor install "$TMP/theme" >/dev/null
  assert_eq "$(listing "$INSTALLED")" "$(listing "$TMP/theme")" "the updated copy"
  assert_eq "$(find "$HOME/.local/share/icons" -mindepth 1 -maxdepth 1)" "$INSTALLED" "nothing else is left behind"

  # A package installs for everyone; the user's own copy wins.
  mkdir -p "$TMP/system/share/icons"
  cp -R "$TMP/theme" "$TMP/system/share/icons/tom-cursors"
  assert_eq "$(cursor status --json | jq -r .path)" "$INSTALLED" "the user's copy comes first"
  cursor remove >/dev/null
  assert_eq "$(cursor status --json | jq -r .path)" "$TMP/system/share/icons/tom-cursors" "then the packaged one"
  assert_eq "$(cursor remove)" "no changes" "a second removal"

  mkdir -p "$INSTALLED"
  touch "$INSTALLED/mine"
  local command tool line generated SESSION_PATH
  for command in "install $TMP/theme" remove; do
    # shellcheck disable=SC2086 # two words
    assert_cmd_fails "a foreign directory is safe from $command" cursor $command
  done
  [[ -e $INSTALLED/mine ]] || fail "a foreign file is gone"
  rm -r "$INSTALLED"
  ln -s "$TMP/theme" "$INSTALLED"
  assert_cmd_fails "a link is safe from install" cursor install "$TMP/theme"
  assert_cmd_fails "a link is safe from remove" cursor remove
  rm "$INSTALLED"
  cp -R "$TMP/theme" "$TMP/partial"
  rm "$TMP/partial/hyprcursors/default.hlc"
  assert_cmd_fails "an incomplete theme is not installed" cursor install "$TMP/partial"
  assert_cmd_fails "a missing theme is not installed" cursor install "$TMP/none"
  [[ ! -e $INSTALLED ]] || fail "a failed install left something"

  # The theme says which pointer is used; the session follows at once.
  mkdir -p "$TMP/bin" "$TMP/system/share/icons/Other/cursors"
  for tool in hyprctl gsettings; do
    printf '#!/bin/sh\necho "%s $*" >>"%s/session"\n' "$tool" "$TMP" >"$TMP/bin/$tool"
    chmod +x "$TMP/bin/$tool"
  done
  SESSION_PATH="$TMP/bin:$PATH"
  PATH=$SESSION_PATH "$TOM" theme set tom-light >/dev/null
  [[ ! -e $TMP/session ]] || fail "a command outside a session changed the pointer"
  PATH=$SESSION_PATH HYPRLAND_INSTANCE_SIGNATURE=test "$TOM" settings set appearance.cursor-size 48 >/dev/null
  assert_eq "$(cat "$TMP/session")" "hyprctl reload
hyprctl setcursor tom-cursors 48
gsettings set org.gnome.desktop.interface color-scheme prefer-light
gsettings set org.gnome.desktop.interface gtk-theme adw-gtk3
gsettings set org.gnome.desktop.interface icon-theme Tom
gsettings set org.gnome.desktop.interface cursor-theme tom-cursors
gsettings set org.gnome.desktop.interface cursor-size 48" "the running session gets the new size"
  "$TOM" settings set appearance.cursor-theme Other >/dev/null
  assert_eq "$(cursor status --json | jq -c '[.theme, .size, .hyprcursor, .xcursor, .version]')" '["Other",48,false,true,null]' "another theme"
  generated=$(cat "$HOME/.local/state/tom/current/theme/hyprland.lua")
  for line in 'XCURSOR_THEME", "Other"' 'HYPRCURSOR_THEME", "Other"' 'XCURSOR_SIZE", "48"' 'HYPRCURSOR_SIZE", "48"'; do
    assert_contains "$generated" "$line" "Hyprland's environment"
  done
  assert_contains "$(cat "$HOME/.config/gtk-3.0/settings.ini")" "gtk-cursor-theme-name=Other" "GTK"
  "$TOM" settings reset appearance.cursor-theme >/dev/null
  assert_eq "$(cursor status --json | jq -r .theme)" tom-cursors "Tom's own again"
}

# --- a small theme, for quick builds -------------------------------------------
begin() { # <part>
  WORK="$TMP/$1.work" SMALL="$TMP/$1.work/small"
  mkdir "$WORK"
  fresh
}
fresh() {
  rm -rf "$SMALL"
  mkdir -p "$SMALL/src"
  cp "$PROJECT_ROOT/cursors/build.py" "$SMALL/"
  cp "$PROJECT_ROOT"/cursors/src/{default,wait}.svg "$SMALL/src/"
  jq '.sizes = [24] | .cursors |= {default, wait} | .cursors.wait.frames = 2' "$PROJECT_ROOT/cursors/theme.json" >"$SMALL/theme.json"
}
edit() { # <file> <from> <to>
  python3 - "$SMALL/$1" "$2" "$3" <<'PY'
import sys
from pathlib import Path
file, old, new = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
assert old in file.read_text(), old
file.write_text(file.read_text().replace(old, new, 1))
PY
}
small() {
  TOM_CURSOR_SOURCE="$SMALL" cursor build --output "$WORK/out" "$@" 2>&1
}
rejects() { # <expected message>
  local output
  if output=$(small); then fail "accepted: $1"; fi
  assert_contains "$output" "$1" "message"
  assert_not_contains "$output" "Traceback" "message"
  assert_eq "$(listing "$WORK/out")" "$good" "a failed build leaves the last one alone"
  assert_eq "$(find "$WORK" -maxdepth 1 -name '.tom-cursors.*')" "" "and cleans up"
  fresh
}
part_mistakes() {
  begin mistakes
  small >/dev/null
  local good
  good=$(listing "$WORK/out")
  edit src/default.svg "<path" "<circle"; rejects "default.svg: <circle> is not supported"
  edit src/default.svg 'fill="#000000"' 'fill="black"'; rejects "fill must be none or #rrggbb"
  edit src/default.svg 'stroke-linejoin="round"' 'stroke-linejoin="miter"'; rejects 'stroke-linejoin="round"'
  edit src/default.svg 'd="M' 'opacity="0.5" d="M'; rejects "attribute not supported: opacity"
  edit src/default.svg ' Z"' ' A1 1 0 0 0 4 4 Z"'; rejects "'A' is not supported"
  edit src/default.svg ' Z"' ' L3 Z"'; rejects "L needs 2 numbers"
  edit src/default.svg 'data-hotspot="3.5 2"' 'data-hotspot="3.5 40"'; rejects "data-hotspot is outside"
  edit src/default.svg '</svg>' ''; rejects "default.svg: not valid XML"
  edit src/wait.svg 'data-spin="12 12"' 'data-spin="12"'; rejects "data-spin must be two numbers"
  edit theme.json '"frames": 2,' '"frames": 1,'; rejects "2 to 99 frames"
  edit theme.json '"left_ptr"' '"wait"'; rejects "used twice: wait"
  edit theme.json '"left_ptr"' '"../left_ptr"'; rejects "'../left_ptr' is not a cursor name"
  edit theme.json '"sizes"' '"size"'; rejects "theme.json: KeyError"
  edit theme.json '"id"' 'id'; rejects "theme.json: JSONDecodeError"
  rm "$SMALL/src/wait.svg"; rejects "does not match the drawings in src/: wait"
  mkdir "$TMP/foreign"
  touch "$TMP/foreign/mine"
  assert_cmd_fails "a foreign directory is not overwritten" cursor build --output "$TMP/foreign"
  assert_cmd_fails "an unknown packer is rejected" cursor build --packer magic
  assert_contains "$(TOM_CURSOR_SOURCE="$TMP/none" cursor build 2>&1 || true)" "source repository" "without drawings"
}

part_tools() {
  begin tools
  # Only what the build needs, so that installed ones are not found.
  mkdir "$TMP/tools"
  local tool path good
  for tool in bash env python3 jq dirname mktemp mkdir rm mv cat sed find wc tr sha256sum shasum perl; do
    path=$(command -v "$tool") && ln -s "$path" "$TMP/tools/$tool"
  done
  only() {
    PATH="$TMP/tools" small "$@"
}
assert_contains "$(only --packer tools || true)" "xcursorgen and hyprcursor-util not found (Arch packages" "missing tools are named"
assert_contains "$(only --packer auto)" "packing without" "auto works without them"
assert_eq "$(jq -r .packed_by "$WORK/out/tom-cursors.json")" tom "the packer is recorded"

cat >"$TMP/tools/xcursorgen" <<'PY'
#!/usr/bin/env python3
"""Stand-in: checks the config and pictures and writes their names."""
import sys
from pathlib import Path
_, flag, folder, config, out = sys.argv
assert flag == "-p"
lines = [line.split() for line in Path(config).read_text().splitlines()]
for line in lines:
    data = (Path(folder) / line[3]).read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n" and int.from_bytes(data[16:20], "big") == int(line[0])
Path(out).write_text("\n".join(" ".join(line[:3] + line[4:]) for line in lines))
PY
cat >"$TMP/tools/hyprcursor-util" <<'PY'
#!/usr/bin/env python3
import sys
from pathlib import Path
_, create, theme, output, out = sys.argv
assert (create, output) == ("--create", "--output")
name = next(l[7:] for l in (Path(theme) / "manifest.hl").read_text().splitlines() if l.startswith("name = "))
made = Path(out) / f"theme_{name}" / "hyprcursors"
made.mkdir(parents=True)
for shape in (Path(theme) / "hyprcursors").iterdir():
    (made / f"{shape.name}.hlc").write_text((shape / "meta.hl").read_text())
PY
chmod +x "$TMP/tools/xcursorgen" "$TMP/tools/hyprcursor-util"
only --packer tools >/dev/null
assert_eq "$(jq -r .packed_by "$WORK/out/tom-cursors.json")" "xcursorgen and hyprcursor-util" "the tools are used"
assert_eq "$(cat "$WORK/out/cursors/default") | $(tr '\n' '|' <"$WORK/out/cursors/wait")" "24 4 2 | 24 12 12 50|24 12 12 50" "what xcursorgen gets"
assert_contains "$(cat "$WORK/out/hyprcursors/default.hlc")" "define_override = left_ptr" "what hyprcursor-util gets"
assert_eq "$(readlink "$WORK/out/cursors/left_ptr")" default "names are links here too"

good=$(listing "$WORK/out")
printf '#!/bin/sh\necho "bad png" >&2\nexit 1\n' >"$TMP/tools/xcursorgen"
assert_contains "$(only --packer tools || true)" "xcursorgen failed: bad png" "a failing tool is reported"
printf '#!/bin/sh\nfor last; do :; done; echo x >"$last"\n' >"$TMP/tools/xcursorgen"
printf '#!/bin/sh\nexit 0\n' >"$TMP/tools/hyprcursor-util"
assert_contains "$(only --packer tools || true)" "hyprcursor-util did not write" "so is one that does nothing"
assert_eq "$(listing "$WORK/out")" "$good" "and the last build stays"
}

# The parts use separate directories, so they run at the same time.
parts=(install mistakes tools)
pids=()
for part in "${parts[@]}"; do
  ("part_$part") >"$TMP/$part.out" 2>&1 &
  pids+=($!)
done
failed=0
for i in "${!parts[@]}"; do
  wait "${pids[i]}" || failed=1
  cat "$TMP/${parts[i]}.out"
done
((!failed)) || fail "cursors"

pass "s0-cursors"
