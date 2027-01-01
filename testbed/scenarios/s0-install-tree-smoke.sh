#!/bin/bash
# S0 (staged install-tree smoke) — render and install all 26 package recipes
# into a fresh temporary target root, verify installed assets/launchers/desktop
# files match ownership expectations, and execute key installed commands from
# the staged /usr/share/tom tree under an isolated HOME/XDG/TOM_TARGET_ROOT and
# restricted PATH. Hermetic: temp roots only, no host writes, no network, no
# real package manager/systemd/gpg invocation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PACKAGES=(
  tom tom-settings tom-desktop tom-hw tom-cursors tom-keyring tom-boot
  tom-apple-boot tom-apple tom-platform-x86 tom-platform-aarch64 tom-platform-aarch64-apple
  tom-kernel-x86 tom-kernel-aarch64 tom-kernel-aarch64-apple
  tom-drivers-x86 tom-drivers-aarch64 tom-drivers-aarch64-apple
  tom-firmware-x86 tom-firmware-aarch64 tom-firmware-aarch64-apple
  linux-tom tom-boot-secure tom-font-maple-mono tom-oh-my-zsh tom-splash
)
META_PACKAGES=(
  tom-platform-x86 tom-platform-aarch64 tom-platform-aarch64-apple
  tom-kernel-x86 tom-kernel-aarch64 tom-kernel-aarch64-apple
  tom-drivers-x86 tom-drivers-aarch64 tom-drivers-aarch64-apple
  tom-firmware-x86 tom-firmware-aarch64 tom-firmware-aarch64-apple
  linux-tom tom-boot-secure
)

for file in packages/install-files.sh packages/dev-only.list bin/tom-package-render; do
  assert_file "$PROJECT_ROOT/$file"
done
[[ -x $PROJECT_ROOT/bin/tom-package-render ]] || fail "bin/tom-package-render must be executable"
bash -n "$PROJECT_ROOT/packages/install-files.sh"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning "$PROJECT_ROOT/packages/install-files.sh"
fi
pass "package install map and renderer are present, executable and lint-clean"

# --- render recipes and stage every package separately + merged ---------------
out=$("$PROJECT_ROOT/bin/tom-package-render" --check)
assert_contains "$out" "ok - packages/tom-settings/PKGBUILD matches recipe.json" "recipe render check"
assert_contains "$out" "ok - packages/tom-boot/PKGBUILD matches recipe.json" "recipe render check"
pass "all package recipes render and PKGBUILDs match recipe.json"

STAGE="$TMP/stage"
for pkg in "${PACKAGES[@]}"; do
  bash "$PROJECT_ROOT/packages/install-files.sh" "$pkg" "$TMP/pkgs/$pkg" >/dev/null ||
    fail "single-package install failed: $pkg"
  assert_file "$TMP/pkgs/$pkg/usr/share/licenses/$pkg/LICENSE"
  bash "$PROJECT_ROOT/packages/install-files.sh" "$pkg" "$STAGE" >/dev/null ||
    fail "merged install failed: $pkg"
done
for meta in "${META_PACKAGES[@]}"; do
  files=$(cd "$TMP/pkgs/$meta" && find . -type f | LC_ALL=C sort)
  [[ $files == "./usr/share/licenses/$meta/LICENSE" ]] ||
    fail "$meta must install only its MIT license" "$files"
done
pass "all 26 packages install separately with licenses and merge into one staging root"
cp -R "$STAGE" "$TMP/stage.orig"

# --- installed tree ownership, assets, wrappers and leaked-file checks --------
python3 - "$PROJECT_ROOT" "$TMP/pkgs" "$STAGE" <<'PY'
import hashlib
import os
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
pkg_root = Path(sys.argv[2])
stage = Path(sys.argv[3])
packages = [
    "tom", "tom-settings", "tom-desktop", "tom-hw", "tom-cursors", "tom-keyring",
    "tom-boot", "tom-apple-boot", "tom-apple", "tom-platform-x86",
    "tom-platform-aarch64", "tom-platform-aarch64-apple",
    "tom-kernel-x86", "tom-kernel-aarch64", "tom-kernel-aarch64-apple",
    "tom-drivers-x86", "tom-drivers-aarch64", "tom-drivers-aarch64-apple",
    "tom-firmware-x86", "tom-firmware-aarch64", "tom-firmware-aarch64-apple",
    "linux-tom", "tom-boot-secure", "tom-font-maple-mono", "tom-oh-my-zsh", "tom-splash",
]

def files_under(base):
    return {p.relative_to(base).as_posix(): p for p in base.rglob("*") if p.is_file()}

stage_files = files_under(stage)
owner_by_dest = {}
for pkg in packages:
    base = pkg_root / pkg
    assert base.is_dir(), pkg
    for rel, path in files_under(base).items():
        if rel.startswith("usr/share/licenses/"):
            continue
        assert rel not in owner_by_dest, f"duplicate destination {rel}: {owner_by_dest[rel]} and {pkg}"
        owner_by_dest[rel] = pkg
    assert (base / "usr/share/licenses" / pkg / "LICENSE").is_file(), f"missing license: {pkg}"
    for rel, path in files_under(base).items():
        assert "__pycache__" not in rel and not rel.endswith((".pyc", ".pyo")), f"cache leak: {pkg} {rel}"
    assert not list(base.rglob("__pycache__")), f"cache dir leak: {pkg}"

expected_merged = set(owner_by_dest)
for pkg in packages:
    expected_merged.add(f"usr/share/licenses/{pkg}/LICENSE")
assert set(stage_files) == expected_merged, (
    f"staged tree differs from package union: missing={sorted(expected_merged - set(stage_files))[:5]} "
    f"extra={sorted(set(stage_files) - expected_merged)[:5]}"
)

# Every repo bin/tom* script is installed executable with a matching wrapper,
# and every lib/tom file is installed (no missing runtime pieces).
repo_bins = sorted(p.name for p in (root / "bin").glob("tom*") if p.is_file())
assert repo_bins, "no bin/tom* scripts"
for name in repo_bins:
    target = stage / "usr/share/tom/bin" / name
    wrapper = stage / "usr/bin" / name
    assert target.is_file() and os.access(target, os.X_OK), f"missing/executable bin: {name}"
    assert wrapper.is_file() and os.access(wrapper, os.X_OK), f"missing/executable wrapper: {name}"
    expected_wrapper = f'#!/bin/sh\nset -eu\nexec /usr/share/tom/bin/{name} "$@"\n'
    assert wrapper.read_text() == expected_wrapper, f"bad wrapper: {name}"
installed_wrappers = sorted(p.name for p in (stage / "usr/bin").glob("tom*") if p.is_file())
assert installed_wrappers == repo_bins, (
    f"wrapper set mismatch: missing={sorted(set(repo_bins) - set(installed_wrappers))} "
    f"extra={sorted(set(installed_wrappers) - set(repo_bins))}"
)
repo_libs = sorted(p.name for p in (root / "lib" / "tom").iterdir()
                   if p.is_file() and not p.name.endswith((".pyc", ".pyo")))
for name in repo_libs:
    path = stage / "usr/share/tom/lib/tom" / name
    assert path.is_file(), f"missing lib: {name}"
    assert path.read_bytes() == (root / "lib" / "tom" / name).read_bytes(), f"lib differs: {name}"

# Shipped asset trees copied by ownership rules must match the checkout bytes.
asset_roots = ["shell", "styles", "themes", "cursors", "config", "branding", "i18n", "modules", "catalog"]
dev_prefixes = ["shell/tests/", "shell/tools/", "config/hypr/tests/"]
asset_count = 0
for top in asset_roots:
    for path in sorted((root / top).rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(root).as_posix()
        if any(rel.startswith(prefix) for prefix in dev_prefixes):
            leak = stage / "usr/share/tom" / rel
            assert not leak.exists(), f"dev/test asset leaked: {rel}"
            continue
        if "__pycache__" in rel or rel.endswith((".pyc", ".pyo")) or path.name == ".DS_Store":
            continue
        if rel.startswith("shell/polkit/"):
            installed = stage / "usr/share/polkit-1/actions" / path.name
        else:
            installed = stage / "usr/share/tom" / rel
        assert installed.is_file(), f"missing shipped asset: {rel}"
        assert hashlib.sha256(installed.read_bytes()).digest() == hashlib.sha256(path.read_bytes()).digest(), rel
        asset_count += 1
assert not (stage / "usr/share/tom/shell/tests").exists(), "shell/tests leaked"
assert not (stage / "usr/share/tom/config/hypr/tests").exists(), "config/hypr/tests leaked"

# Research-ported seed/default/etc/config trees: every seed source has an exact
# destination and owner, with no duplicate or conflicting active copies.
sys.path.insert(0, str(root / "testbed" / "lib"))
import ownership_coverage as seed_audit

def bytes_match(dest, source):
    return (stage / dest).is_file() and (stage / dest).read_bytes() == source.read_bytes()

etc_files = sorted(
    path.relative_to(root).as_posix()
    for path in (root / "etc").rglob("*") if path.is_file()
)
assert etc_files, "no etc seed files"
for rel in etc_files:
    source = root / rel
    assert bytes_match(rel, source), f"etc seed missing or differs: {rel}"
    assert owner_by_dest.get(rel) == "tom-desktop", f"etc seed wrong owner: {rel}"
for rel in sorted((root / "etc/sudoers.d").glob("tom-*")):
    dest = rel.relative_to(root).as_posix()
    assert (stage / dest).stat().st_mode & 0o777 == 0o440, f"sudoers mode: {dest}"
assert os.readlink(stage / "etc/fonts/conf.d/50-tom.conf") == \
    "../../../usr/share/fontconfig/conf.avail/50-tom.conf"
assert os.readlink(stage / "etc/systemd/system/graphical.target.wants/tom-clear-vt.service") == \
    "../tom-clear-vt.service"

default_files = sorted(
    path.relative_to(root).as_posix()
    for path in (root / "default").rglob("*") if path.is_file()
)
assert default_files, "no default seed files"
for rel in default_files:
    source = root / rel
    ref = f"usr/share/tom/{rel}"
    assert bytes_match(ref, source), f"default reference missing or differs: {rel}"
    assert owner_by_dest.get(ref) == "tom-hw", f"default reference wrong owner: {rel}"
    expected = []
    if rel in seed_audit.DEFAULT_ACTIVE:
        owner, dests = seed_audit.DEFAULT_ACTIVE[rel]
        expected = [(dest, owner) for dest in dests]
    else:
        for prefix, (owner, dest_prefix) in seed_audit.DEFAULT_ACTIVE_PREFIXES.items():
            if rel.startswith(prefix):
                expected = [(dest_prefix + rel[len(prefix):], owner)]
                break
    for dest, owner in expected:
        if dest == "etc/fonts/conf.d/50-tom.conf":
            continue  # checked as a symlink above
        assert bytes_match(dest, source), f"active default missing or differs: {rel} -> {dest}"
        assert owner_by_dest.get(dest) == owner, f"active default wrong owner: {rel} -> {dest}"
for rel in seed_audit.FORBIDDEN_ACTIVE_DESTINATIONS:
    assert rel not in stage_files, f"duplicate/unsafe active seed destination shipped: {rel}"

# Existing Tom timeout/NOFILE policy stays authoritative; the ported duplicate
# system/user drop-ins remain reference-only.
assert (stage / "etc/systemd/system.conf.d/10-faster-shutdown.conf").read_text() == \
    "[Manager]\nDefaultTimeoutStopSec=5s\n"
assert (stage / "etc/systemd/user.conf.d/10-faster-shutdown.conf").read_text().count(
    "DefaultTimeoutStopSec=2s") == 1
assert not (stage / "etc/systemd/user.conf.d/10-tom-limits.conf").exists()
assert (stage / "etc/systemd/system.conf.d/20-tom-nofile.conf").is_file()
assert (stage / "etc/systemd/user.conf.d/20-tom-nofile.conf").is_file()

# Active fcitx defaults are the config/ tree, not the inert default/fcitx5 copy.
assert bytes_match("etc/xdg/fcitx5/config", root / "config/fcitx5/config")
assert (stage / "etc/xdg/fcitx5/config").read_bytes() != \
    (root / "default/fcitx5/config").read_bytes()
for rel in (
    "config/fcitx5/conf/clipboard.conf",
    "config/fcitx5/conf/pinyin.conf",
    "config/fcitx5/conf/quickphrase.conf",
    "config/fcitx5/conf/unikey.conf",
    "config/fcitx5/conf/wayland.conf",
    "config/fcitx5/conf/xcb.conf",
):
    assert bytes_match("etc/xdg/fcitx5/" + rel[len("config/fcitx5/"):], root / rel), rel
assert "InputMethod=Telex" in (stage / "etc/xdg/fcitx5/conf/unikey.conf").read_text()

# Neovim LazyVim seed lands in /etc/skel and stays available read-only.
for rel in (
    "init.lua",
    "lua/config/lazy.lua",
    "lua/plugins/example.lua",
):
    source = root / "config/user-defaults/nvim/.config/nvim" / rel
    assert bytes_match("etc/skel/.config/nvim/" + rel, source), rel
    assert bytes_match("usr/share/tom/config/user-defaults/nvim/.config/nvim/" + rel, source), rel

# Files (Nautilus) sidebar bookmark seeds land in /etc/skel with a read-only
# reference copy; both GTK 3 (Nautilus) and GTK 4 (file dialogs) match.
for version in (3, 4):
    rel = f"config/user-defaults/gtk-{version}.0/bookmarks"
    source = root / rel
    assert bytes_match(f"etc/skel/.config/gtk-{version}.0/bookmarks", source), rel
    assert bytes_match("usr/share/tom/" + rel, source), rel
    assert owner_by_dest.get(f"etc/skel/.config/gtk-{version}.0/bookmarks") == "tom-desktop", rel
    assert (stage / f"etc/skel/.config/gtk-{version}.0/bookmarks").stat().st_mode & 0o777 == 0o644, rel

# Tom's default user files: real files in /etc/skel, no AI agent/git identity
# or secret files, tmux without a plugin manager, and the migration installed.
assert bytes_match("etc/skel/.zshenv", root / "config/zsh/user.zshenv")
assert bytes_match("etc/skel/.zshrc", root / "config/zsh/user.zshrc")
assert bytes_match("etc/skel/.config/mise/config.toml", root / "config/user-defaults/mise/config.toml")
assert bytes_match("etc/skel/.config/starship.toml", root / "config/user-defaults/starship.toml")
assert bytes_match("etc/skel/.config/btop/btop.conf", root / "config/user-defaults/btop.conf")
assert bytes_match("etc/skel/.config/superfile/config.toml", root / "config/user-defaults/superfile/config.toml")
assert bytes_match("etc/skel/.config/superfile/hotkeys.toml", root / "config/user-defaults/superfile/hotkeys.toml")
assert bytes_match("etc/skel/.tmux.conf", root / "config/user-defaults/tmux.conf")
skel_zshrc = (stage / "etc/skel/.zshrc").read_text()
assert "/config/zsh/zshrc" in skel_zshrc
shared_zshrc = (stage / "usr/share/tom/config/zsh/zshrc").read_text()
for token in (
    "zinit", "zsh-autosuggestions", "zsh-completions", "fast-syntax-highlighting",
    "git.plugin.zsh", "mise activate zsh", "direnv hook zsh", "zoxide init zsh",
    "starship init zsh",
):
    assert token in shared_zshrc, token
for token in (
    "brew", "iCloud", "stat -f", "opencode", "herdr", "alias oc=", "alias h=",
    "alias dots=", "alias dots-sync=", "alias icloud=", "alias dev=", "~/Developer",
):
    assert token not in shared_zshrc, token
zshenv = (stage / "etc/skel/.zshenv").read_text()
assert "env.local" in zshenv and "XDG_STATE_HOME" in zshenv
tmux_conf = (stage / "etc/skel/.tmux.conf").read_text()
for token in ("@plugin", "tmux-plugins", "tpm", "resurrect", "continuum", "sessionx", "tmux-yank"):
    assert token not in tmux_conf, token
starship_conf = (stage / "etc/skel/.config/starship.toml").read_text()
assert '"config" = " config"' in starship_conf
for path in (
    "etc/skel/.config/opencode", "etc/skel/.config/herdr", "etc/skel/.claude",
    "etc/skel/.config/git", "etc/skel/.gitconfig", "etc/skel/.config/zsh/env.local",
):
    assert not (stage / path).exists(), path
migration = (stage / "usr/lib/tom/migrations/2027010201-seed-user-defaults.sh")
assert migration.stat().st_mode & 0o111
assert "tom-backup" not in migration.read_text()

# Units/helpers: tom-clear-vt references a shipped helper; units left inert do
# not activate missing helpers.
assert bytes_match("usr/share/tom/lib/tom/clear-vt.sh", root / "lib/tom/clear-vt.sh")
assert "ExecStop=-/bin/bash /usr/share/tom/lib/tom/clear-vt.sh" in \
    (stage / "etc/systemd/system/tom-clear-vt.service").read_text()
assert bytes_match("usr/lib/systemd/system-sleep/tom-sleep-stats",
                   root / "default/systemd/system-sleep/tom-sleep-stats")
assert (stage / "usr/lib/systemd/system-sleep/tom-sleep-stats").stat().st_mode & 0o111
assert bytes_match("usr/lib/systemd/user/tom-fcitx5.service", root / "default/systemd/user/tom-fcitx5.service")
assert (stage / "usr/share/tom/config/hypr/input-method.sh").is_file()
assert not list((stage / "usr/lib/systemd/user").glob("*.wants/tom-fcitx5.service")), "input-method.sh starts it"
assert not (stage / "usr/lib/systemd/user/tom-speaker-tuning.service").exists()
assert (stage / "usr/share/tom/default/systemd/user/tom-fcitx5.service").is_file()
assert (stage / "usr/share/tom/default/systemd/user/tom-speaker-tuning.service").is_file()
assert not (stage / "usr/share/uwsm/default").exists()
assert bytes_match("usr/share/uwsm/env.d/10-tom", root / "default/uwsm/env.d/10-tom")
assert bytes_match("usr/share/wayland-sessions/tom.desktop", root / "default/wayland-sessions/tom.desktop")
assert (stage / "usr/share/tom/default/uwsm/default").is_file()
assert (stage / "usr/share/tom/default/uwsm/env.d/10-tom").is_file()
assert (stage / "usr/share/tom/default/wayland-sessions/tom.desktop").is_file()
assert (stage / "usr/share/tom/default/input-methods/configure.py").is_file()

for name in ("install/profiles/recommended.json", "install/installer/install-config.schema.json",
             "install/macos/README.md", "install/hardware/leaves.list",
             "install/release/release-notes.md.tmpl", "install/release/github-release-workflow.yml"):
    assert (stage / "usr/share/tom" / name).is_file(), f"missing install asset: {name}"
for path in sorted((root / "install/platform/apple-boot").glob("*")):
    if path.is_file():
        dest = stage / "usr/lib/tom/apple-boot" / path.name
        assert dest.is_file() and os.access(dest, os.X_OK), f"missing apple-boot entry: {path.name}"
for path in sorted((root / "install/platform/apple").glob("*")):
    if path.is_file():
        dest = stage / "usr/lib/tom/apple" / path.name
        assert dest.is_file() and os.access(dest, os.X_OK), f"missing apple entry: {path.name}"
assert (stage / "usr/lib/tom/lib/apple-platform.sh").is_file(), "missing shared apple helper"
assert not (stage / "usr/share/tom/install/platform").exists(), "apple entrypoints leaked into share"

# Docs: all docs except maintainer/dev-only ones are installed; dev-only absent.
dev_docs = {"development.md", "status.md"}
repo_docs = {p.name for p in (root / "docs").glob("*.md")}
for name in sorted(repo_docs - dev_docs):
    assert (stage / "usr/share/tom/docs" / name).is_file(), f"missing installed doc: {name}"
for name in sorted(dev_docs):
    assert not (stage / "usr/share/tom/docs" / name).exists(), f"dev-only doc installed: {name}"
assert (stage / "usr/share/tom/README.md").is_file(), "missing README"
assert (stage / "usr/share/tom/VERSION").is_file(), "missing VERSION"

# Package ownership separation spot checks.
def has(pkg, rel):
    return (pkg_root / pkg / rel).is_file()
assert has("tom", "usr/share/tom/bin/tom-brand-export")
assert has("tom", "usr/share/tom/lib/tom/brand_export.py")
assert has("tom", "usr/share/tom/branding/exports/manifest.json")
assert has("tom", "usr/share/tom/branding/wallpapers/tom-default-light.svg")
assert has("tom", "usr/share/tom/branding/wallpapers/tom-default-light.png")
assert has("tom", "usr/share/tom/branding/wallpapers/tom-default-dark.svg")
assert has("tom", "usr/share/tom/branding/wallpapers/tom-default-dark.png")
assert has("tom", "usr/share/tom/i18n/en.json")
assert has("tom", "usr/share/tom/docs/manual.md")
assert not has("tom", "usr/share/tom/shell/shell.qml")
assert has("tom-settings", "usr/share/tom/bin/tom-settings-refresh")
assert has("tom-settings", "usr/share/tom/lib/tom/config-helpers.sh")
assert has("tom-settings", "usr/share/tom/lib/tom/files-bookmarks.sh")
assert has("tom-desktop", "etc/skel/.config/gtk-3.0/bookmarks")
assert has("tom-desktop", "etc/skel/.config/gtk-4.0/bookmarks")
assert has("tom-desktop", "usr/share/tom/config/user-defaults/gtk-3.0/bookmarks")
assert has("tom-settings", "usr/share/applications/tom-settings.desktop")
assert has("tom-desktop", "usr/share/tom/shell/shell.qml")
assert has("tom-desktop", "usr/share/tom/shell/models/UiStateModel.js")
assert has("tom-desktop", "usr/share/tom/config/hypr/hyprland.lua")
assert has("tom-desktop", "etc/skel/.config/hypr/hyprland.lua")
assert has("tom-hw", "usr/share/tom/bin/tom-hw-preflight")
assert has("tom-hw", "usr/lib/systemd/system/tom-provision-hardware.service")
assert has("tom-hw", "usr/share/tom/default/systemd/user/tom-speaker-tuning.service")
assert has("tom-hw", "usr/share/alsa/ucm2/CIX/cix_sky1/cix_sky1.conf")
assert has("tom-hw", "etc/udev/rules.d/62-shure-mv7plus.rules")
assert has("tom-desktop", "etc/xdg/fcitx5/config")
assert has("tom-desktop", "etc/intel_lpmd/tom-mtl.xml")
assert has("tom-desktop", "etc/pam.d/tom-login")
assert has("tom-desktop", "etc/skel/.config/nvim/init.lua")
assert has("tom-desktop", "etc/systemd/system/tom-clear-vt.service")
assert not has("tom-desktop", "usr/lib/systemd/system.conf.d/10-tom-limits.conf")
assert not has("tom-desktop", "usr/lib/systemd/user.conf.d/10-tom-limits.conf")
assert has("tom-desktop", "usr/share/uwsm/env.d/10-tom")
assert has("tom-desktop", "usr/share/wayland-sessions/tom.desktop")
assert has("tom-cursors", "usr/share/tom/cursors/src/default.svg")
assert has("tom-keyring", "usr/share/pacman/keyrings/tom.gpg")
assert has("tom-boot", "usr/share/tom/bin/tom-iso-build")
assert has("tom-boot", "usr/share/tom/install/installer/install-config.schema.json")
assert has("tom-apple-boot", "usr/lib/tom/apple-boot/setup-boot")
assert has("tom-apple", "usr/lib/tom/apple/setup-system")

# Desktop entry and unit sanity: real Settings entry and one Wayland session,
# no installer/ghost stub; the reference tree keeps its inert copy.
desktop_files = sorted((stage / "usr/share/applications").glob("*.desktop"))
assert [p.name for p in desktop_files] == ["tom-settings.desktop"], desktop_files
desktop = (stage / "usr/share/applications/tom-settings.desktop").read_text()
for needle in ("[Desktop Entry]", "Type=Application", "Name=Settings",
               "Exec=/usr/bin/tom settings show", "TryExec=/usr/bin/tom"):
    assert needle in desktop, f"desktop entry missing {needle}"
assert not re.search(r"^Exec=.*install", desktop, re.M)
session_desktop = (stage / "usr/share/wayland-sessions/tom.desktop").read_text()
for needle in ("[Desktop Entry]", "Type=Application", "Name=Tom (Hyprland uwsm)",
               "Exec=uwsm start -g -1 -e -D Hyprland hyprland.desktop", "TryExec=uwsm"):
    assert needle in session_desktop, f"Wayland session desktop missing {needle}"
assert not re.search(r"^Exec=.*install", session_desktop, re.M)
assert sorted(p.relative_to(stage).as_posix() for p in stage.rglob("*.desktop")) == [
    "usr/share/applications/tom-settings.desktop",
    "usr/share/tom/default/wayland-sessions/tom.desktop",
    "usr/share/wayland-sessions/tom.desktop",
], "unexpected desktop entries"
assert (stage / "usr/share/polkit-1/actions/org.tom.catalog.policy").is_file(), "missing polkit policy"
assert (stage / "usr/share/polkit-1/actions/org.tom.region.policy").is_file(), "missing region polkit policy"
assert has("tom", "usr/share/tom/bin/tom-region-timezone")
assert has("tom", "usr/share/tom/bin/tom-region-locale")
assert has("tom", "usr/share/tom/bin/tom-autologin")
assert "/usr/share/tom/bin/tom-autologin" in (stage / "usr/share/polkit-1/actions/org.tom.region.policy").read_text()
assert "org.tom.region.timezone" in (stage / "usr/share/polkit-1/actions/org.tom.region.policy").read_text()
assert "/usr/share/tom/bin/tom-region-locale" in (stage / "usr/share/polkit-1/actions/org.tom.region.policy").read_text()
assert "/usr/share/tom/bin/tom-region-timezone" in (stage / "usr/share/polkit-1/actions/org.tom.region.policy").read_text()
unit = (stage / "usr/lib/systemd/system/tom-provision-hardware.service").read_text()
for needle in ("ExecStart=/usr/bin/tom provision hardware",
               "Environment=TOM_PKG_BACKEND=pacman",
               "Environment=TOM_SERVICE_BACKEND=systemctl"):
    assert needle in unit, f"unit missing {needle}"

# Skeleton Hypr files mirror the shipped user config bytes.
for path in sorted((root / "config/hypr/user").glob("*.lua")):
    skel = stage / "etc/skel/.config/hypr" / path.name
    assert skel.is_file() and skel.read_bytes() == path.read_bytes(), f"skel mismatch: {path.name}"

# Nothing cache-like or source-only may leak into any package/stage path.
for rel in stage_files:
    assert not any(part in ("__pycache__", "testbed", "packages", "preview") for part in rel.split("/")), rel
    assert not rel.endswith((".pyc", ".pyo", ".DS_Store")), rel
print(f"ok - staged tree has {len(stage_files)} files, {len(repo_bins)} launchers, "
      f"{asset_count} asset files and no dev/test leaks")
PY
pass "installed assets, package ownership separation, wrappers, desktop entry and unit are valid"

# --- restricted isolated environment ------------------------------------------
HOME_DIR=/home/tom-smoke
TARGET="$TMP/target"
mkdir -p "$TARGET$HOME_DIR/.config/hypr" "$TARGET$HOME_DIR/.local/state" "$TMP/scratch"
mkdir -p "$TMP/toolbin"
for tool in \
  awk basename cat chmod cp cut date diff dirname find grep head jq ln ls mkdir \
  mktemp mv python3 readlink rm sed sh sort tail tr wc; do
  path=$(command -v "$tool" 2>/dev/null || true)
  [[ -n $path ]] || fail "host missing required smoke tool: $tool"
  ln -s "$path" "$TMP/toolbin/$tool"
done
if command -v shasum >/dev/null 2>&1; then
  ln -s "$(command -v shasum)" "$TMP/toolbin/shasum"
elif command -v sha256sum >/dev/null 2>&1; then
  ln -s "$(command -v sha256sum)" "$TMP/toolbin/sha256sum"
else
  fail "host needs shasum or sha256sum for staged settings smoke"
fi
TOM="$STAGE/usr/share/tom/bin/tom"
run_tom_target() {
  local root=$1
  shift
  env -i PATH="$TMP/toolbin" HOME="$HOME_DIR" \
    XDG_CONFIG_HOME="$HOME_DIR/.config" XDG_STATE_HOME="$HOME_DIR/.local/state" \
    TOM_TARGET_ROOT="$root" TMPDIR="$TMP/scratch" LC_ALL=C \
    PYTHONDONTWRITEBYTECODE=1 "$TOM" "$@"
}
run_tom() { run_tom_target "$TARGET" "$@"; }
tree_digest() {
  python3 - "$1" <<'PYTREE'
import hashlib, os, sys
from pathlib import Path
root = Path(sys.argv[1])
for path in sorted(root.rglob("*")):
    rel = path.relative_to(root).as_posix()
    if path.is_symlink():
        print(f"L {rel} -> {os.readlink(path)}")
    elif path.is_dir():
        print(f"D {rel}")
    else:
        print(f"F {rel} {hashlib.sha256(path.read_bytes()).hexdigest()}")
PYTREE
}
# --- installed router: version, root help, group help, errors ----------------
version=$(tr -d '[:space:]' <"$PROJECT_ROOT/VERSION")
assert_eq "$(run_tom version)" "tom $version" "installed tom version"
help=$(run_tom help)
assert_contains "$help" "Tom $version — a Linux-based OS" "installed root help"
assert_contains "$help" "brand export" "root help lists brand export"
assert_contains "$help" "i18n" "root help lists i18n"
assert_contains "$help" "hw preflight" "root help lists hw preflight"
assert_contains "$help" "release" "root help lists release"
assert_contains "$help" "settings" "root help lists settings"
assert_contains "$(run_tom help hw preflight)" "tom hw preflight" "installed hw preflight help"
assert_contains "$(run_tom help settings diff)" "tom settings diff" "installed settings diff help"
assert_contains "$(run_tom help brand-export)" "tom brand-export --check" "installed brand-export help"
assert_contains "$(run_tom help release)" "tom release metadata" "installed release help"
assert_contains "$(run_tom help pkg)" "pkg add" "installed hidden pkg group help"
assert_contains "$(run_tom pkg defaults x86)" "tom-hw" "installed router runs pkg command"
if out=$(run_tom no-such-command 2>&1); then
  fail "unknown installed route must fail"
fi
assert_contains "$out" "unknown command" "unknown installed route error"
pass "staged router reports version, root/group/command help and routes installed commands"

# --- installed i18n -----------------------------------------------------------
out=$(run_tom i18n validate)
assert_contains "$out" "ok - 2 locale catalogs validate (en, vi)" "installed i18n validate"
list_a=$(run_tom i18n list --locale vi --json)
list_b=$(run_tom i18n list --locale vi --json)
assert_eq "$list_a" "$list_b" "installed i18n list deterministic"
assert_eq "$(jq -r '.locale' <<<"$list_a")" "vi" "installed i18n list locale"
assert_eq "$(jq -r '.strings["update.check.offline"]' <<<"$list_a")" \
  "Máy tính này đang ngoại tuyến." "installed Vietnamese catalog value"
assert_eq "$(run_tom i18n t update.check.offline --locale vi)" \
  "Máy tính này đang ngoại tuyến." "installed i18n translate"
if out=$(run_tom i18n list --locale zz 2>&1); then fail "unknown locale must fail from installed tree"; fi
assert_contains "$out" "unknown locale: zz" "installed unknown locale error"
if out=$(run_tom i18n t test.no_such_key 2>&1); then fail "unknown translation key must fail"; fi
assert_contains "$out" "unknown translation key: test.no_such_key" "installed i18n key error"
pass "installed i18n catalogs validate, list and translate offline"

# --- installed branding exports ----------------------------------------------
out=$(run_tom brand-export --list)
assert_contains "$out" "concept-head" "installed brand list"
assert_contains "$out" "concept-head-eyes" "installed brand list"
assert_contains "$out" "concept-sitting" "installed brand list"
assert_contains "$out" "concept-paw" "installed brand list"
assert_contains "$out" "concept-paw-beans" "installed brand list"
assert_contains "$out" "concept-paw-beans.svg — Refined minimal five-bean cat paw print with smooth curved beans (selected)" "installed brand list selected"
[[ $(grep -c '^concept-' <<<"$out") == "5" ]] || fail "installed brand list must show all five concepts"
[[ $(grep -c ' (selected)$' <<<"$out") == "1" ]] || fail "installed brand list must mark only concept-paw-beans selected"
out=$(run_tom brand-export --check)
assert_contains "$out" "branding exports match sources" "installed brand check"
assert_contains "$out" "final logo selected: concept-paw-beans" "installed brand decision"
run_tom brand-export --out "$TMP/brand-out" >/dev/null
diff -r "$STAGE/usr/share/tom/branding/exports" "$TMP/brand-out" >/dev/null ||
  fail "installed brand-export fresh output must match installed exports"
for mode in light dark; do
  cmp -s "$STAGE/usr/share/tom/branding/wallpapers/tom-default-$mode.png" \
    "$PROJECT_ROOT/branding/wallpapers/tom-default-$mode.png" ||
    fail "installed $mode default wallpaper differs from the source asset"
done
if out=$(run_tom brand-export --renderer rsvg-convert --out "$TMP/brand-missing" 2>&1); then
  fail "missing external renderer must fail from installed tree"
fi
assert_contains "$out" "renderer not found on PATH: rsvg-convert" "installed missing renderer error"
[[ ! -e $TMP/brand-missing ]] || fail "failed installed brand export wrote output"
pass "installed brand-export lists concepts, verifies exports and renders offline"

# --- read-only installed commands leave isolated state untouched -------------
snapshot_target() {
  (cd "$TMP/scratch" && : >.keep)
  (cd "$TARGET" && find . -mindepth 1 -print | LC_ALL=C sort)
}
target_before=$(snapshot_target)
run_tom version >/dev/null
run_tom help >/dev/null
run_tom i18n validate >/dev/null
run_tom i18n list --locale vi --json >/dev/null
run_tom brand-export --check >/dev/null
run_tom settings list --json >"$TMP/settings-list.json"
run_tom settings path >"$TMP/settings-path.txt"
run_tom release --help >/dev/null
assert_eq "$(cat "$TMP/scratch/.keep")" "" "scratch marker"
assert_eq "$(snapshot_target)" "$target_before" "read-only installed commands left target root untouched"
pass "read-only installed commands do not mutate isolated HOME/XDG/target root"

# --- installed settings engine + config helpers under target root ------------
settings_json=$(cat "$TMP/settings-list.json")
assert_eq "$(jq -r '[.settings[] | .key] | length' <<<"$settings_json")" \
  "$(jq -r '[.settings[] | .key] | length' "$STAGE/usr/share/tom/shell/settings/registry.json")" \
  "installed settings list exposes every registry key"
assert_eq "$(jq -c '[.settings[] | select(.source == "config" or .error)]' <<<"$settings_json")" "[]" \
  "installed settings list starts from defaults"
assert_contains "$(cat "$TMP/settings-path.txt")" \
  $'hyprland.lua\t'"$STAGE/usr/share/tom/config/hypr/user/hyprland.lua" \
  "installed settings path resolves staged shipped default"
assert_contains "$(cat "$TMP/settings-path.txt")" \
  $'keyboard.conf\t'"$TARGET$HOME_DIR/.config/tom/keyboard.conf" \
  "installed settings path resolves target-root user path"
assert_eq "$(run_tom settings path hyprland.lua)" \
  "$STAGE/usr/share/tom/config/hypr/user/hyprland.lua" "installed settings path single default"

user_hypr="$TARGET$HOME_DIR/.config/hypr/hyprland.lua"
staged_default="$STAGE/usr/share/tom/config/hypr/user/hyprland.lua"
[[ $staged_default != "$TARGET"/* ]] || fail "staged shipped default must be outside the target root"
cp "$staged_default" "$user_hypr"
printf '%s\n' "-- staged smoke edit" >>"$user_hypr"
assert_eq "$(run_tom settings path hyprland.lua)" "$user_hypr" "installed settings path prefers user file"
rc=0
if err=$(run_tom settings path nope 2>&1); then fail "installed settings path unknown name must fail"; fi
assert_contains "$err" "unknown config: nope" "installed settings path unknown error"

# diff reads the read-only staged default outside TOM_TARGET_ROOT while user
# paths stay confined inside it.
target_before_diff=$(tree_digest "$TARGET")
rc=0
diff_out=$(run_tom settings diff hyprland.lua) || rc=$?
assert_eq "$rc" 1 "installed settings diff exits 1 when different under target root"
assert_contains "$diff_out" "--- shipped/hyprland.lua" "installed diff shipped label"
assert_contains "$diff_out" "+++ user/hyprland.lua" "installed diff user label"
assert_contains "$diff_out" "+-- staged smoke edit" "installed diff shows user edit"
assert_eq "$(tree_digest "$TARGET")" "$target_before_diff" "installed diff did not write the target root"

out=$(run_tom settings refresh --dry-run --yes hyprland.lua)
assert_contains "$out" "would reset hyprland.lua from $staged_default" "installed refresh dry-run"
grep -qF -- "-- staged smoke edit" "$user_hypr" || fail "dry-run changed user config"

if out=$(run_tom settings refresh hyprland.lua </dev/null 2>&1); then
  fail "installed refresh without --yes must fail non-interactively"
fi
assert_contains "$out" "not refreshed; add --yes to confirm" "installed refresh confirmation error"
grep -qF -- "-- staged smoke edit" "$user_hypr" || fail "refused refresh changed user config"

out=$(run_tom settings refresh --yes hyprland.lua)
assert_contains "$out" "refreshed hyprland.lua (backup: $user_hypr.bak." "installed refresh backup report"
cmp -s "$user_hypr" "$staged_default" || fail "installed refresh did not restore shipped default"
backup=$(find "$TARGET" -name 'hyprland.lua.bak.*' -type f | sed -n '1p')
[[ -n $backup && -f $backup ]] || fail "installed refresh did not create a backup"
[[ $backup == "$TARGET"/* ]] || fail "installed refresh backup escaped the target root"
grep -qF -- "-- staged smoke edit" "$backup" || fail "backup does not keep previous user content"
rc=0
diff_same=$(run_tom settings diff hyprland.lua) || rc=$?
assert_eq "$rc" 0 "installed settings diff exits 0 after refresh"
assert_eq "$diff_same" "" "installed equal diff prints nothing"

rc=0
err=$(run_tom settings diff nope 2>&1) || rc=$?
assert_eq "$rc" 2 "installed settings diff unknown exits 2"
assert_contains "$err" "unknown config: nope" "installed settings diff unknown error"
pass "installed settings list/path/diff/refresh work from staged defaults outside TOM_TARGET_ROOT"

# Confinement: escaping user symlinks and parent directory links remain refused
# and never write outside the target root.
mkdir -p "$TMP/outside" "$TMP/outside-config"
printf 'outside secret\n' >"$TMP/outside/monitors.txt"
printf '%s\n' "-- outside monitors" >"$TMP/outside-config/monitors.lua"
outside_before=$(tree_digest "$TMP/outside")
outside_config_before=$(tree_digest "$TMP/outside-config")

escape_link="$TARGET$HOME_DIR/.config/hypr/monitors.lua"
ln -s ../../../../../outside/monitors.txt "$escape_link"
[[ -L $escape_link && -e $escape_link ]] || fail "escape symlink fixture setup failed"
rc=0
err=$(run_tom settings path monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 1 "path refuses escaping user symlink under target root"
assert_contains "$err" "refusing path outside the target root" "escaping path link error"
rc=0
out=$(run_tom settings diff monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 2 "diff refuses escaping user symlink under target root"
assert_contains "$out" "refusing path outside the target root" "escaping diff link error"
rc=0
out=$(run_tom settings refresh --yes monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 1 "refresh refuses escaping user symlink under target root"
assert_contains "$out" "refusing path outside the target root" "escaping refresh link error"
rc=0
out=$(run_tom settings refresh --dry-run --yes monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 1 "refresh dry-run refuses escaping user symlink under target root"
assert_contains "$out" "refusing path outside the target root" "escaping dry-run link error"
[[ -L $escape_link ]] || fail "refused escape replaced the user symlink"
assert_eq "$(find "$TARGET" -name 'monitors.lua.bak.*' -print)" "" "escaping link created no backup"
assert_eq "$(tree_digest "$TMP/outside")" "$outside_before" "escaping user link left outside files untouched"
rm "$escape_link"

escape_target="$TMP/target-escape"
mkdir -p "$escape_target$HOME_DIR/.config" "$escape_target$HOME_DIR/.local/state"
ln -s "$TMP/outside-config" "$escape_target$HOME_DIR/.config/hypr"
rc=0
err=$(run_tom_target "$escape_target" settings path monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 1 "path refuses config directory symlink escaping target root"
assert_contains "$err" "refusing path outside the target root" "escaping directory path error"
rc=0
out=$(run_tom_target "$escape_target" settings diff monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 2 "diff refuses config directory symlink escaping target root"
assert_contains "$out" "refusing path outside the target root" "escaping directory diff error"
rc=0
out=$(run_tom_target "$escape_target" settings refresh --yes monitors.lua 2>&1) || rc=$?
assert_eq "$rc" 1 "refresh refuses config directory symlink escaping target root"
assert_contains "$out" "refusing path outside the target root" "escaping directory refresh error"
assert_eq "$(tree_digest "$TMP/outside-config")" "$outside_config_before" "escaping directory left outside files untouched"
assert_eq "$(find "$TMP/outside-config" -name '*.bak.*' -print)" "" "escaping directory created no outside backup"
pass "target-root settings writes stay confined; escaping user/directory links are refused without host writes"

# --- installed preflight with a PATH-stubbed fixture world --------------------
WORLD="$TMP/world"
mkdir -p "$WORLD/bin" "$TMP/preflight-cache"
ln -s "$(command -v jq)" "$WORLD/bin/jq"
ln -s "$(command -v cat)" "$WORLD/bin/cat"
ln -s "$(command -v dirname)" "$WORLD/bin/dirname"
ln -s "$(command -v sed)" "$WORLD/bin/sed"
ln -s "$(command -v head)" "$WORLD/bin/head"
if command -v shasum >/dev/null 2>&1; then
  ln -s "$(command -v shasum)" "$WORLD/bin/shasum"
else
  ln -s "$(command -v sha256sum)" "$WORLD/bin/sha256sum"
fi
if command -v tr >/dev/null 2>&1; then
  ln -s "$(command -v tr)" "$WORLD/bin/tr"
fi
write_stub() {
  cat >"$1"
  chmod +x "$1"
}
write_stub "$WORLD/bin/uname" <<'SH'
#!/bin/bash
if [[ ${1:-} == "-s" ]]; then echo Darwin; else echo arm64; fi
SH
write_stub "$WORLD/bin/sysctl" <<'SH'
#!/bin/bash
if [[ ${1:-} == "-n" && ${2:-} == "kern.hv_support" ]]; then echo 1; exit 0; fi
exit 1
SH
write_stub "$WORLD/bin/df" <<'SH'
#!/bin/bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/fixture 100000000 1 20971520 10%% /\n'
SH
write_stub "$WORLD/bin/docker" <<'SH'
#!/bin/bash
[[ ${1:-} == "info" ]] && exit 0
exit 1
SH
write_stub "$WORLD/bin/colima" <<'SH'
#!/bin/bash
[[ ${1:-} == "status" ]] && exit 0
exit 1
SH
write_stub "$WORLD/bin/podman" <<'SH'
#!/bin/bash
[[ ${1:-} == "info" ]] && exit 0
exit 1
SH
for tool in gpg qemu-system-aarch64 qemu-system-x86_64 pacman makepkg mkinitcpio ukify xorriso mformat mmd mcopy; do
  write_stub "$WORLD/bin/$tool" <<SH
#!/bin/bash
if [[ \${1:-} == "--version" ]]; then echo "$tool fixture 1.0"; exit 0; fi
exit 0
SH
done
printf 'fixture preview iso\n' >"$TMP/preflight-cache/tom-preview-aarch64.iso"
iso_hash=$(python3 - "$TMP/preflight-cache/tom-preview-aarch64.iso" <<'PY'
import hashlib, sys
print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())
PY
)
printf '%s  tom-preview-aarch64.iso\n' "$iso_hash" >"$TMP/preflight-cache/tom-preview-aarch64.iso.sha256"

preflight_cmd() {
  local path=$1 cache=$2
  shift 2
  env -i PATH="$path" HOME="$HOME_DIR" LC_ALL=C \
    TOM_PREFLIGHT_CACHE_DIR="$cache" \
    TOM_PREFLIGHT_DISK_PATH="$TARGET" \
    TOM_RELEASE_SIGN_KEY=fixture-secret-key \
    "$TOM" hw preflight "$@"
}
preflight_run() {
  local path=$1 cache=$2
  preflight_cmd "$path" "$cache" --json
}
ready_json=$(preflight_run "$WORLD/bin" "$TMP/preflight-cache")
if ! jq -e '
  .schema == 1 and .ready == true
  and .host.platform == "aarch64-apple"
  and .checks.arch_tooling == "ok" and .checks.container == "ok"
  and .checks.arch_route == "ok" and .checks.signing == "ok"
  and .cache.preview_iso.status == "ok"
  and .blocking == [] and (.warnings | length) == 0
' <<<"$ready_json" >/dev/null; then
  jq . <<<"$ready_json" >&2
  fail "installed hw preflight ready fixture JSON"
fi
assert_not_contains "$ready_json" "fixture-secret-key" "installed preflight secret handling"
assert_eq "$(preflight_run "$WORLD/bin" "$TMP/preflight-cache")" "$ready_json" \
  "installed hw preflight fixture output deterministic"

code=0
out=$(preflight_cmd "$WORLD/bin" "$TMP/preflight-cache" --json --min-free-gb 0 2>&1) || code=$?
assert_eq "$code" 2 "installed preflight invalid min-free-gb exit code"
assert_contains "$out" "invalid --min-free-gb: 0" "installed preflight invalid option error"

NOJQ="$TMP/world-nojq"
cp -R "$WORLD/bin" "$NOJQ"
rm "$NOJQ/jq"
code=0
out=$(preflight_run "$NOJQ" "$TMP/preflight-cache" 2>&1) || code=$?
assert_eq "$code" 2 "installed preflight missing jq exit code"
assert_contains "$out" "jq not found" "installed preflight missing jq error"
pass "installed hw preflight runs through staged router with fixture PATH and error codes"

# --- installed release tooling with offline fixtures -------------------------
assert_contains "$(run_tom release --help)" "Assemble deterministic offline releases" "installed release help"
cat >"$TMP/tools.json" <<'JSON'
{"bash": "5.2.26", "git": "2.43.0", "python3": "3.12.4", "xorriso": "1.5.6"}
JSON
cat >"$TMP/commits.json" <<'JSON'
{"commits": [{"hash": "1111111111111111111111111111111111111111", "subject": "feat(cli): staged smoke", "body": ""}]}
JSON
printf 'release artifact fixture\n' >"$TMP/artifact.bin"
COMMIT=0123456789abcdef0123456789abcdef01234567
EPOCH=1700000000
out=$(run_tom release assemble --out "$TMP/release" --artifact "$TMP/artifact.bin" \
  --commit "$COMMIT" --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" \
  --commits "$TMP/commits.json")
assert_contains "$out" "assembled release $version (v$version)" "installed release assemble summary"
for file in metadata.json CHANGELOG.md RELEASE-NOTES.md SHA256SUMS artifact.bin; do
  assert_file "$TMP/release/$file"
done
assert_eq "$(jq -r .version "$TMP/release/metadata.json")" "$version" "installed release version from staged VERSION"
assert_eq "$(jq -r .source_date_epoch "$TMP/release/metadata.json")" "$EPOCH" "installed release epoch"
out=$(run_tom release verify-checksums "$TMP/release/SHA256SUMS")
assert_contains "$out" "ok - verified 4 checksums" "installed release verify checksums"
printf 'tampered\n' >>"$TMP/release/artifact.bin"
if out=$(run_tom release verify-checksums "$TMP/release/SHA256SUMS" 2>&1); then
  fail "installed release verify-checksums must reject tampered artifacts"
fi
assert_contains "$out" "checksum mismatch: artifact.bin" "installed release tamper error"
pass "installed release assembles deterministic fixtures and verifies checksums"

# --- stage/repo remained untouched; no bytecode leaked anywhere --------------
if ! diff -r "$STAGE" "$TMP/stage.orig" >"$TMP/stage.diff" 2>&1; then
  cat "$TMP/stage.diff" >&2
  fail "installed commands modified the staged package tree"
fi
[[ ! -e $STAGE/usr/share/tom/lib/tom/__pycache__ ]] || fail "installed Python left bytecode in stage"
pass "installed commands left staged tree untouched and leaked no caches"

printf '\nS0 staged install-tree smoke checks passed.\n'
