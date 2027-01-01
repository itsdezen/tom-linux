#!/bin/bash
# S0 (theme) — theme validation, selection, toolkit generation, dotfile safety.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_THEMES_DIR TOM_STYLES_DIR
export HOME=/home/ada
export TOM_TARGET_ROOT="$TMP/root"
CONFIG="$TOM_TARGET_ROOT/home/ada/.config"
THEME="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current/theme"
mkdir -p "$TOM_TARGET_ROOT"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

# Content and modification time of every file, to prove nothing was rewritten.
snapshot() {
  python3 - "$TOM_TARGET_ROOT" <<'PY'
import hashlib, os, sys
for base, dirs, files in sorted(os.walk(sys.argv[1])):
    for name in sorted(files):
        path = os.path.join(base, name)
        info = os.lstat(path)
        data = os.readlink(path) if os.path.islink(path) else hashlib.sha256(open(path, "rb").read()).hexdigest()
        print(path, info.st_mtime_ns, info.st_ino, data)
PY
}

# --- shipped themes ----------------------------------------------------------
python3 - "$PROJECT_ROOT" <<'PY' || fail "shipped theme contrast"
import glob, json, sys

def luminance(color):
    parts = [int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    parts = [p / 12.92 if p <= 0.04045 else ((p + 0.055) / 1.055) ** 2.4 for p in parts]
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]

def contrast(a, b):
    a, b = sorted((luminance(a), luminance(b)), reverse=True)
    return (a + 0.05) / (b + 0.05)

modes = set()
for path in sorted(glob.glob(sys.argv[1] + "/themes/*/theme.json")):
    theme = json.load(open(path))
    c = theme["colors"]
    modes.add(theme["mode"])
    checks = [("foreground", s, 7) for s in ("background", "surface", "surface_raised")]
    checks += [("muted", s, 4.5) for s in ("background", "surface")]
    # The default blue pairs with white on-accent by design.
    if c["accent"] in ("#3478f6", "#5b9bff"):
        if c["accent_foreground"] != "#ffffff":
            sys.exit(f"{path}: accent_foreground must be #ffffff for the default blue")
        checks += [("selection_foreground", "selection", 4.5), ("bright_black", "background", 3)]
    else:
        checks += [("accent", "background", 4.5), ("accent_foreground", "accent", 4.5),
                   ("selection_foreground", "selection", 4.5), ("bright_black", "background", 3)]
    checks += [(p + n, "background", 4.5) for p in ("", "bright_")
               for n in ("red", "green", "yellow", "blue", "magenta", "cyan", "white")]
    for front, back, minimum in checks:
        ratio = contrast(c[front], c[back])
        if ratio < minimum:
            sys.exit(f"{path}: {front} on {back} is {ratio:.2f}, needs {minimum}")
    # The neutral roles are truly neutral: no blue, green or warm cast.
    for role in ("background", "foreground", "surface", "surface_raised", "border", "muted",
                 "selection", "selection_foreground", "cursor", "black", "white",
                 "bright_black", "bright_white"):
        value = c[role]
        if not (value[1:3] == value[3:5] == value[5:7]):
            sys.exit(f"{path}: neutral color {role} {value} is not neutral")
    if c["selection"] == c["accent"]:
        sys.exit(f"{path}: selection must stay neutral, not the accent")
if modes != {"light", "dark"}:
    sys.exit("expected at least one light and one dark theme")
PY
pass "shipped themes cover light and dark with readable contrast"

out=$(tom theme list --json)
assert_eq "$(jq -r '.[] | "\(.id) \(.mode) \(.active)"' <<<"$out")" \
  $'tom-dark dark true\ntom-light light false' "theme list --json"

# --- dry run and first set ---------------------------------------------------
out=$(tom theme set --dry-run tom-dark)
assert_contains "$out" "create $CONFIG/tom/theme" "dry-run plan"
assert_eq "$(find "$TOM_TARGET_ROOT" -mindepth 1)" "" "dry run leaves the target root empty"

assert_eq "$(tom theme set tom-dark)" "theme: tom-dark" "theme set output"
assert_eq "$(cat "$CONFIG/tom/theme")" "tom-dark" "selection file"
assert_eq "$(find "$TOM_TARGET_ROOT" -name '.tom.*')" "" "no temporary files left"
if grep -rqE '/home/|\{\{' "$TOM_TARGET_ROOT"; then
  fail "generated files contain an absolute home path or an unrendered token"
fi
pass "generated files have no absolute home path or unrendered token"

# --- generated content -------------------------------------------------------
python3 - "$THEME" "$PROJECT_ROOT/themes/tom-dark/theme.json" <<'PY' || fail "generated toolkit files"
import configparser, json, re, sys
base, source = sys.argv[1:]
theme = json.load(open(source))
colors = theme["colors"]
assert json.load(open(f"{base}/theme.json")) == theme, "theme.json"

names = "black red green yellow blue magenta cyan white".split()
palette = [colors[p + n] for p in ("", "bright_") for n in names]

foot = configparser.ConfigParser(interpolation=None)
foot.read(f"{base}/foot.ini")
assert foot["main"]["initial-color-theme"] == "dark"
assert foot["main"]["pad"] == "10x10 center", "foot padding matches the 10 px balanced reference"
got = [foot["colors-dark"][f"{g}{i}"] for g in ("regular", "bright") for i in range(8)]
assert got == [c[1:] for c in palette], "foot"


qt = configparser.ConfigParser(interpolation=None)
qt.read(f"{base}/qt6ct-colors.conf")
for group in ("active_colors", "inactive_colors", "disabled_colors"):
    roles = qt["ColorScheme"][group].split(", ")
    # QPalette::NColorRoles is 22; qt6ct ignores shorter lists.
    assert len(roles) == 22 and all(re.fullmatch("#ff[0-9a-f]{6}", r) for r in roles), group
roles = qt["ColorScheme"]["active_colors"].split(", ")
for index, name in {0: "foreground", 9: "background", 12: "selection", 13: "selection_foreground", 20: "muted", 21: "accent"}.items():
    assert roles[index] == "#ff" + colors[name][1:], f"qt role {index}"

css = dict(re.findall(r"^@define-color (\S+) (\S+);$", open(f"{base}/gtk.css").read(), re.M))
assert css["accent_bg_color"] == colors["accent"] and css["view_bg_color"] == colors["background"] and css["theme_selected_bg_color"] == colors["selection"], "gtk"
PY
pass "terminal, Qt and GTK files carry the theme palette"

assert_eq "$(cat "$CONFIG/gtk-4.0/gtk.css")" \
  $'@import url("../../.local/state/tom/current/theme/gtk.css");' "GTK 4 import"
assert_eq "$(cat "$CONFIG/gtk-3.0/gtk.css")" \
  $'@import url("../../.local/state/tom/current/theme/gtk.css");' "GTK 3 import"
[[ -f $CONFIG/gtk-4.0/../../.local/state/tom/current/theme/gtk.css ]] || fail "GTK import does not resolve"
[[ ! -e $CONFIG/gtk-4.0/../../.local/state/tom/current/theme/gtk3.css && ! -e $CONFIG/gtk-4.0/../../.local/state/tom/current/theme/gtk4.css ]] ||
  fail "GTK traffic-light control CSS must not be generated"
pass "GTK imports resolve and no traffic-light control CSS is generated"
out=$(cat "$CONFIG/gtk-3.0/settings.ini")
for line in gtk-theme-name=adw-gtk3-dark gtk-application-prefer-dark-theme=1 \
  gtk-cursor-theme-name=tom-cursors gtk-cursor-theme-size=24 "gtk-font-name=Inter 11" gtk-icon-theme-name=Tom; do
  assert_contains "$out" "$line" "GTK 3 settings"
done
assert_not_contains "$out" "gtk-decoration-layout" "GTK 3 settings leave window controls to the toolkit"
assert_not_contains "$(cat "$CONFIG/gtk-4.0/settings.ini")" "gtk-theme-name" "GTK 4 settings"
out=$(cat "$CONFIG/qt6ct/qt6ct.conf")
assert_contains "$out" "color_scheme_path=~/.local/state/tom/current/theme/qt6ct-colors.conf" "qt6ct config"
assert_contains "$out" 'fixed="FantasqueSansM Nerd Font Mono,11,' "qt6ct config"

# --- the user's fonts and terminal --------------------------------------------
printf 'mono = Fantasque Sans Mono # mine\nui = "bad"\n' >"$CONFIG/tom/fonts.conf"
tom theme apply >/dev/null 2>"$TMP/fonts.err"
assert_contains "$(cat "$TMP/fonts.err")" "is not the name of a font" "a bad font is reported"
assert_contains "$(cat "$THEME/foot.ini")" "font=Fantasque Sans Mono:size=11" "terminal font"
assert_contains "$(cat "$THEME/foot.ini")" "pad = 10x10 center" "terminal inner padding"
assert_eq "$(jq -c .typography "$THEME/theme.json")" \
  '{"ui_family":"Inter","ui_size":11,"mono_family":"Fantasque Sans Mono","mono_size":11}' "fonts of the shell"
rm "$CONFIG/tom/fonts.conf"
echo '{"terminal": "foot"}' >"$CONFIG/tom/shell.json"
tom theme apply >/dev/null
assert_contains "$(cat "$CONFIG/foot/foot.ini")" "theme/foot.ini" "the chosen terminal follows the theme"
rm -f "$CONFIG/tom/shell.json"
tom theme apply >/dev/null

# --- idempotence -------------------------------------------------------------
before=$(snapshot)
tom theme set tom-dark >/dev/null
assert_eq "$(snapshot)" "$before" "repeated set rewrites nothing, so all files"
assert_eq "$(tom theme apply --dry-run)" "no changes" "apply after set"

# --- user files: symlinks, comments, unknown keys, opt-out -------------------
DOTS="$TOM_TARGET_ROOT/home/ada/linked"
mkdir -p "$DOTS"
printf '# my theme\n\ntom-dark\n' >"$DOTS/theme"
printf '# mine\n[Settings]\ngtk-enable-animations=0\ngtk-font-name = Old 9\n\n[Other]\nkeep=1\n' >"$DOTS/settings.ini"
printf '[main]\npad = 20x20\n\n[scrollback]\nlines=5000\n' >"$DOTS/foot.ini"
chmod 0600 "$DOTS/foot.ini"
ln -sf ../../linked/theme "$CONFIG/tom/theme"
# Absolute link as seen from inside the target system.
ln -sf /home/ada/linked/settings.ini "$CONFIG/gtk-3.0/settings.ini"
ln -sf "$DOTS/foot.ini" "$CONFIG/foot/foot.ini"

tom theme set tom-light >/dev/null
for link in tom/theme gtk-3.0/settings.ini foot/foot.ini; do
  [[ -L $CONFIG/$link ]] || fail "symlink was replaced: $link"
done
pass "symlinked config files stay symlinks"
assert_eq "$(cat "$DOTS/theme")" $'# my theme\n\ntom-light' "selection keeps comments in the link target"
assert_eq "$(cat "$DOTS/settings.ini")" "# mine
[Settings]
gtk-enable-animations=0
gtk-font-name=Inter 11
gtk-theme-name=adw-gtk3
gtk-application-prefer-dark-theme=0
gtk-icon-theme-name=Tom
gtk-cursor-theme-name=tom-cursors
gtk-cursor-theme-size=24

[Other]
keep=1" "settings.ini minimal edit"
assert_eq "$(cat "$DOTS/foot.ini")" $'include=~/.local/state/tom/current/theme/foot.ini\n[main]\npad = 20x20\n\n[scrollback]\nlines=5000' "foot include before user overrides"
assert_eq "$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$DOTS/foot.ini")" "0o600" "file mode"
assert_contains "$(cat "$THEME/foot.ini")" "pad = 10x10 center" "theme keeps its own padding"
pass "user foot overrides below the include stay"
assert_contains "$(cat "$THEME/foot.ini")" "[colors-light]" "light foot theme"

# --- rejected input leaves everything untouched ------------------------------
before=$(snapshot)
assert_cmd_fails "missing theme is rejected" tom theme set nope
assert_cmd_fails "path-like theme id is rejected" tom theme set ../tom-dark
assert_cmd_fails "set without an id is rejected" tom theme set
assert_cmd_fails "unknown option is rejected" tom theme set --force tom-dark
assert_eq "$(snapshot)" "$before" "rejected input changes nothing, so all files"

USER_THEMES="$CONFIG/tom/themes"
user_theme() { # <id> <jq edit>
  mkdir -p "$USER_THEMES/$1"
  jq --arg id "$1" ".id = \$id | $2" "$PROJECT_ROOT/themes/tom-dark/theme.json" >"$USER_THEMES/$1/theme.json"
}
expect_invalid() { # <id> <message>
  local out
  if out=$(tom theme set "$1" 2>&1); then
    fail "invalid theme '$1' was accepted"
  fi
  assert_contains "$out" "$2" "error for $1"
}
user_theme bad-color '.colors.accent = "red"'
expect_invalid bad-color "manifest.colors.accent: does not match pattern"
# A trailing newline passes a "$" anchor, so it needs its own check.
user_theme bad-newline '.icons.theme = "Adwaita\n"'
expect_invalid bad-newline "manifest.icons.theme: control characters are not allowed"
user_theme bad-range '.cursor.size = 9000'
expect_invalid bad-range "manifest.cursor.size: must be between 16 and 256"
user_theme bad-id '.id = "other"'
expect_invalid bad-id "manifest.id: must match directory name bad-id"
mkdir -p "$USER_THEMES/bad-json"
printf '{' >"$USER_THEMES/bad-json/theme.json"
expect_invalid bad-json "not a valid JSON document"
rm -rf "$USER_THEMES"
assert_eq "$(snapshot)" "$before" "invalid themes change nothing, so all files"

# --- user themes shadow shipped ones ----------------------------------------
user_theme tom-dark '.name = "Mine" | .colors.accent = "#ABCDEF"'
tom theme set tom-dark >/dev/null
assert_eq "$(jq -r .colors.accent "$THEME/theme.json")" "#abcdef" "user theme output"
assert_contains "$(tom theme show)" "source: user" "theme show"

# --- determinism, XDG overrides, containment ---------------------------------
rm -rf "$USER_THEMES"
XDG_CONFIG_HOME=/cfg XDG_STATE_HOME=/var/state TOM_TARGET_ROOT="$TMP/root" tom theme set tom-light >/dev/null
mkdir "$TMP/other"
XDG_CONFIG_HOME=/cfg XDG_STATE_HOME=/var/state TOM_TARGET_ROOT="$TMP/other" tom theme set tom-light >/dev/null
diff -r "$TMP/root/cfg" "$TMP/other/cfg" && diff -r "$TMP/root/var" "$TMP/other/var" ||
  fail "output differs between two roots"
pass "output is deterministic and honours XDG directories"
assert_eq "$(cat "$TMP/other/cfg/gtk-3.0/gtk.css")" $'@import url("../../var/state/tom/current/theme/gtk.css");' "XDG GTK import"

mkdir "$TMP/outside" "$TMP/escape"
ln -s "$TMP/outside" "$TMP/escape/home"
if out=$(TOM_TARGET_ROOT="$TMP/escape" tom theme set tom-dark 2>&1); then
  fail "a symlink out of the target root was followed"
fi
assert_contains "$out" "refusing path outside the target root" "containment error"
assert_eq "$(find "$TMP/outside" -mindepth 1)" "" "outside directory stays empty"
assert_cmd_fails "missing target root is rejected" env TOM_TARGET_ROOT="$TMP/absent" "$PROJECT_ROOT/bin/tom" theme set tom-dark

echo
echo "Theme checks passed."
