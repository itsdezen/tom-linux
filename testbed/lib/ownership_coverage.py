#!/usr/bin/env python3
"""S0 ownership coverage and docs index/claims audit.

Hermetic: reads the repository, copies files only into a temporary directory,
invokes packages/install-files.sh for every recipe and a synthetic future
tom-settings source root; no network, no host installs, no real package tools.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SKIP_DIRS = {"__pycache__"}
SKIP_SUFFIXES = (".pyc", ".pyo")
SKIP_NAMES = {".DS_Store"}
SCOPE_DIRS = ("branding", "shell", "styles", "themes", "cursors", "config", "i18n", "docs")
FUTURE_SETTINGS_BINS = (
    "tom-settings-path",
    "tom-settings-edit",
    "tom-settings-diff",
    "tom-settings-refresh",
)
FUTURE_SETTINGS_LIBS = (
    "settings-path.sh",
    "settings-edit.sh",
    "settings-diff.sh",
    "settings-refresh.sh",
)

# Active destinations for default/** assets beyond the read-only reference tree
# at /usr/share/tom/default/**. Values are (owner package, destinations). Files
# absent here deliberately stay reference-only (uwsm default, bash inputrc
# owned by readline, input methods, camera relay/guard templates, voxtype
# config copied by the dictation installer, i18n data and superseded systemd
# timeout/limits drop-ins).
DEFAULT_ACTIVE = {
    "default/profile.d/tom-editor.sh": ("tom-desktop", ["etc/profile.d/tom-editor.sh"]),
    "default/wireplumber/50-tom-bluetooth.conf": (
        "tom-desktop",
        ["usr/share/wireplumber/wireplumber.conf.d/50-tom-bluetooth.conf"],
    ),
    "default/xdg-desktop-portal/hyprland-portals.conf": (
        "tom-desktop",
        ["etc/xdg/xdg-desktop-portal/hyprland-portals.conf"],
    ),
    "default/uwsm/env.d/10-tom": (
        "tom-desktop",
        ["usr/share/uwsm/env.d/10-tom"],
    ),
    "default/wayland-sessions/tom.desktop": (
        "tom-desktop",
        ["usr/share/wayland-sessions/tom.desktop"],
    ),
    "default/systemd/logind.conf.d/10-tom-power-button.conf": (
        "tom-desktop",
        ["usr/lib/systemd/logind.conf.d/10-tom-power-button.conf"],
    ),
    "default/systemd/logind.conf.d/20-tom-lid.conf": (
        "tom-desktop",
        ["usr/lib/systemd/logind.conf.d/20-tom-lid.conf"],
    ),
    "default/sysctl/90-tom-file-watchers.conf": (
        "tom-desktop",
        ["usr/lib/sysctl.d/90-tom-file-watchers.conf"],
    ),
    "default/fontconfig/conf.avail/50-tom.conf": (
        "tom-desktop",
        [
            "usr/share/fontconfig/conf.avail/50-tom.conf",
            "etc/fonts/conf.d/50-tom.conf",
        ],
    ),
    "default/xdg-terminal-exec/hyprland-xdg-terminals.list": (
        "tom-desktop",
        ["usr/share/xdg-terminal-exec/hyprland-xdg-terminals.list"],
    ),
    "default/gpg/dirmngr.conf": ("tom-desktop", ["etc/skel/.gnupg/dirmngr.conf"]),
    "default/xcompose": ("tom-desktop", ["etc/skel/.XCompose"]),
    "default/firefox/policies.json": (
        "tom-desktop",
        ["usr/lib/firefox/distribution/policies.json"],
    ),
    "default/wireplumber/wireplumber.conf.d/alsa-soft-mixer.conf": (
        "tom-desktop",
        ["usr/share/wireplumber/wireplumber.conf.d/alsa-soft-mixer.conf"],
    ),
    "default/systemd/timesyncd.conf.d/10-tom.conf": (
        "tom-desktop",
        ["usr/lib/systemd/timesyncd.conf.d/10-tom.conf"],
    ),
    "default/systemd/zram-generator.conf.d/90-tom.conf": (
        "tom-desktop",
        ["usr/lib/systemd/zram-generator.conf.d/90-tom.conf"],
    ),
    "default/systemd/user/app.slice.d/10-oomd.conf": (
        "tom-desktop",
        ["usr/lib/systemd/user/app.slice.d/10-oomd.conf"],
    ),
    "default/systemd/user/wireplumber.service.d/10-tom-camera-access.conf": (
        "tom-desktop",
        ["usr/lib/systemd/user/wireplumber.service.d/10-tom-camera-access.conf"],
    ),
    "default/systemd/user/wireplumber.service.d/20-tom-soundwire.conf": (
        "tom-desktop",
        ["usr/lib/systemd/user/wireplumber.service.d/20-tom-soundwire.conf"],
    ),
    "default/systemd/user/tom-camera-setup.service": (
        "tom-hw",
        [
            "usr/lib/systemd/user/tom-camera-setup.service",
            "usr/lib/systemd/user/graphical-session.target.wants/tom-camera-setup.service",
        ],
    ),
    "default/systemd/system/fprintd.service.d/10-stop-timeout.conf": (
        "tom-desktop",
        ["usr/lib/systemd/system/fprintd.service.d/10-stop-timeout.conf"],
    ),
    "default/systemd/system/plocate-updatedb.service.d/10-tom.conf": (
        "tom-desktop",
        ["usr/lib/systemd/system/plocate-updatedb.service.d/10-tom.conf"],
    ),
    "default/systemd/system/supergfxd.service.d/delay-start.conf": (
        "tom-desktop",
        ["usr/lib/systemd/system/supergfxd.service.d/delay-start.conf"],
    ),
    "default/systemd/system/tom-hibernate-swap.service": (
        "tom-desktop",
        ["usr/lib/systemd/system/tom-hibernate-swap.service"],
    ),
    "default/systemd/user/tom-fcitx5.service": (
        "tom-desktop",
        ["usr/lib/systemd/user/tom-fcitx5.service"],
    ),
    "default/systemd/system-sleep/tom-sleep-stats": (
        "tom-desktop",
        ["usr/lib/systemd/system-sleep/tom-sleep-stats"],
    ),
    "default/udev/shure-mv7plus.rules": (
        "tom-hw",
        ["etc/udev/rules.d/62-shure-mv7plus.rules"],
    ),
    "default/splash/tom-splash-hold.service": (
        "tom-splash",
        ["usr/lib/systemd/system/tom-splash-hold.service"],
    ),
}
DEFAULT_ACTIVE_PREFIXES = {
    "default/alsa/ucm2/": ("tom-hw", "usr/share/alsa/ucm2/"),
}
# Duplicate/conflicting active paths that must stay reference-only (existing
# etc/systemd/{system,user}.conf.d and desktop/module mechanisms own them).
FORBIDDEN_ACTIVE_DESTINATIONS = (
    "usr/lib/systemd/system.conf.d/10-tom-faster-shutdown.conf",
    "usr/lib/systemd/user@.service.d/faster-shutdown.conf",
    "usr/lib/systemd/system.conf.d/10-tom-limits.conf",
    "usr/lib/systemd/user.conf.d/10-tom-limits.conf",
    "usr/lib/systemd/system/systemd-logind.service.d/10-tom-hibernate-swap.conf",
    "usr/lib/systemd/user/tom-speaker-tuning.service",
    "usr/lib/systemd/user/tom-camera-relay.service",
    "usr/lib/systemd/user/tom-camera-guard.service",
    "usr/share/uwsm/default",
    "etc/environment.d/10-tom-fcitx.conf",
    "etc/skel/.config/voxtype/config.toml",
)
CONFIG_EXTRA_DESTINATIONS = {
    "config/zsh/user.zshrc": ["etc/skel/.zshrc"],
    "config/zsh/user.zshenv": ["etc/skel/.zshenv"],
    "config/readline/user.inputrc": ["etc/skel/.inputrc"],
    "config/user-defaults/starship.toml": ["etc/skel/.config/starship.toml"],
    "config/user-defaults/tmux.conf": ["etc/skel/.tmux.conf"],
    "config/user-defaults/btop.conf": ["etc/skel/.config/btop/btop.conf"],
    "config/user-defaults/superfile/config.toml": ["etc/skel/.config/superfile/config.toml"],
    "config/user-defaults/superfile/hotkeys.toml": ["etc/skel/.config/superfile/hotkeys.toml"],
    "config/user-defaults/mise/config.toml": ["etc/skel/.config/mise/config.toml"],
    "config/user-defaults/gtk-3.0/bookmarks": ["etc/skel/.config/gtk-3.0/bookmarks"],
    "config/user-defaults/gtk-4.0/bookmarks": ["etc/skel/.config/gtk-4.0/bookmarks"],
}
BOOKMARK_SCHEMES = {"file", "recent", "starred", "trash", "network", "computer"}
BOOKMARK_LINE_RE = re.compile(r"^([a-z][a-z0-9+.-]*://\S+)(?: (.+))?$")


def fail(message):
    raise SystemExit(f"ownership-coverage: {message}")


def is_skipped(path):
    return (
        any(part in SKIP_DIRS for part in path.parts)
        or path.name in SKIP_NAMES
        or path.suffix in SKIP_SUFFIXES
    )


def source_files_under(root, rel_dir):
    base = root / rel_dir
    if not base.is_dir():
        fail(f"missing source directory: {rel_dir}")
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(root)
        if any(part in SKIP_DIRS for part in rel.parts):
            continue
        if path.suffix in SKIP_SUFFIXES or path.name in SKIP_NAMES:
            continue
        yield rel.as_posix()


def scope_files(root):
    files = []
    for directory in SCOPE_DIRS:
        files.extend(source_files_under(root, directory))
    for path in sorted((root / "bin").glob("tom*")):
        if path.is_file() and path.suffix not in SKIP_SUFFIXES:
            files.append(path.relative_to(root).as_posix())
    for path in sorted((root / "lib" / "tom").iterdir()):
        if path.is_file() and not is_skipped(path):
            files.append(path.relative_to(root).as_posix())
    return sorted(set(files))


def load_dev_only(root):
    manifest = root / "packages" / "dev-only.list"
    if not manifest.is_file():
        fail("missing packages/dev-only.list")
    entries = []
    seen = set()
    for lineno, raw in enumerate(manifest.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line in seen:
            fail(f"packages/dev-only.list:{lineno}: duplicate entry {line}")
        seen.add(line)
        if line.endswith("/**"):
            prefix = line[:-3].rstrip("/")
            if not prefix or ".." in Path(prefix).parts or not (root / prefix).is_dir():
                fail(f"packages/dev-only.list:{lineno}: invalid dev-only path {line}")
            entries.append((line, "prefix", prefix))
        else:
            if "*" in line or "?" in line or line.endswith("/"):
                fail(f"packages/dev-only.list:{lineno}: use exact paths or prefix/** ({line})")
            if ".." in Path(line).parts or not (root / line).is_file():
                fail(f"packages/dev-only.list:{lineno}: stale dev-only path {line}")
            entries.append((line, "exact", line))
    if not entries:
        fail("packages/dev-only.list contains no entries")
    return entries


def dev_only_matches(rel, entry):
    _label, kind, value = entry
    if kind == "exact":
        return rel == value
    return rel == value or rel.startswith(value + "/")


def expected_destinations(rel):
    if rel.startswith("shell/polkit/"):
        return [f"usr/share/polkit-1/actions/{Path(rel).name}"]
    dests = [f"usr/share/tom/{rel}"]
    if rel.startswith("config/hypr/user/"):
        dests.append("etc/skel/.config/hypr/" + rel[len("config/hypr/user/"):])
    if rel.startswith("config/fcitx5/"):
        dests.append("etc/xdg/fcitx5/" + rel[len("config/fcitx5/"):])
    if rel.startswith("config/user-defaults/nvim/.config/nvim/"):
        dests.append("etc/skel/.config/nvim/" + rel[len("config/user-defaults/nvim/.config/nvim/"):])
    if rel in CONFIG_EXTRA_DESTINATIONS:
        dests.extend(CONFIG_EXTRA_DESTINATIONS[rel])
    return dests


def run_checked(argv, **kwargs):
    proc = subprocess.run(argv, capture_output=True, text=True, **kwargs)
    if proc.returncode != 0:
        fail(
            f"command failed ({proc.returncode}): {' '.join(map(str, argv))}\n"
            f"{proc.stdout}{proc.stderr}"
        )
    return proc


def install_all_packages(root, work):
    pkg_root = work / "packages"
    pkg_root.mkdir(parents=True)
    recipes = sorted(p.parent.name for p in (root / "packages").glob("*/recipe.json"))
    if len(recipes) != 26:
        fail(f"expected 26 package recipes, found {len(recipes)}: {recipes}")
    for name in recipes:
        pkg_dir = root / "packages" / name
        recipe = pkg_dir / "recipe.json"
        if not recipe.is_file() or not (pkg_dir / "PKGBUILD").is_file():
            fail(f"{name}: missing recipe.json or PKGBUILD")
        if f'"name": "{name}"' not in recipe.read_text(encoding="utf-8"):
            fail(f"{name}: recipe.json name mismatch")
        run_checked(
            ["bash", str(root / "packages" / "install-files.sh"), name, str(pkg_root / name)]
        )
    run_checked([str(root / "bin" / "tom-package-render"), "--check"])
    print("ok - all 26 package recipes render and install through packages/install-files.sh")

    owner_by_dest = {}
    for name in recipes:
        base = pkg_root / name
        installed = sorted(path for path in base.rglob("*") if path.is_file())
        if not installed:
            fail(f"{name}: install-files installed no files")
        license_path = base / "usr/share/licenses" / name / "LICENSE"
        if not license_path.is_file():
            fail(f"{name}: missing MIT license payload")
        for path in installed:
            rel = path.relative_to(base).as_posix()
            if "__pycache__" in rel or path.suffix in SKIP_SUFFIXES:
                fail(f"{name}: local Python cache leaked into package: {rel}")
            if rel in owner_by_dest:
                fail(f"duplicate destination {rel}: {owner_by_dest[rel]} and {name}")
            owner_by_dest[rel] = name
    return recipes, owner_by_dest, pkg_root


def audit_scope(root, recipes, owner_by_dest, pkg_root, dev_entries):
    scope = scope_files(root)
    used_dev = set()
    shipped = 0
    for rel in scope:
        matches = [entry for entry in dev_entries if dev_only_matches(rel, entry)]
        if len(matches) > 1:
            fail(f"{rel}: matches multiple dev-only entries: {[m[0] for m in matches]}")
        dests = expected_destinations(rel)
        if matches:
            used_dev.add(matches[0][0])
            for dest in dests:
                if dest in owner_by_dest:
                    fail(
                        f"dev-only path {rel} is installed as {dest} "
                        f"by {owner_by_dest[dest]}"
                    )
            continue
        shipped += 1
        owners = []
        for dest in dests:
            if dest not in owner_by_dest:
                fail(
                    f"unowned shipped file: {rel} "
                    f"(expected installed destination {dest})"
                )
            owners.append(owner_by_dest[dest])
        if len(set(owners)) != 1:
            fail(f"{rel}: destinations owned by different packages: {sorted(set(owners))}")
        owner = owners[0]
        if owner not in recipes:
            fail(f"{rel}: unknown owner package {owner}")
        if rel.startswith("bin/tom"):
            wrapper = f"usr/bin/{Path(rel).name}"
            if wrapper not in owner_by_dest:
                fail(f"{rel}: missing /usr/bin launcher")
            if owner_by_dest[wrapper] != owner:
                fail(f"{rel}: launcher owned by {owner_by_dest[wrapper]}, script by {owner}")
            text = (pkg_root / owner / wrapper).read_text(encoding="utf-8")
            expected = f'exec /usr/share/tom/bin/{Path(rel).name} "$@"'
            if expected not in text:
                fail(f"{rel}: launcher does not point at installed script")
            if not os.access(pkg_root / owner / wrapper, os.X_OK):
                fail(f"{rel}: launcher is not executable")
    stale_dev = sorted(entry[0] for entry in dev_entries if entry[0] not in used_dev)
    if stale_dev:
        fail(f"stale packages/dev-only.list entries: {', '.join(stale_dev)}")
    print(
        f"ok - {shipped} shipped assets under branding/shell/styles/themes/cursors/"
        "config/i18n/docs/bin/lib are owned exactly once; dev-only paths are explicit and uninstalled"
    )

    required = [
        "usr/share/tom/shell/catalog/CatalogWindow.qml",
        "usr/share/tom/shell/help/HelpWindow.qml",
        "usr/share/tom/shell/help/topics.json",
        "usr/share/tom/shell/welcome/WelcomeWindow.qml",
        "usr/share/tom/shell/i18n/en.json",
        "usr/share/tom/shell/i18n/vi.json",
        "usr/share/tom/shell/i18n/shell-i18n.py",
        "usr/share/tom/shell/i18n/shell-i18n.sh",
        "usr/share/tom/docs/architecture.md",
        "usr/share/tom/docs/manual.md",
        "usr/share/tom/config/hypr/hyprland.lua",
        "etc/skel/.config/hypr/hyprland.lua",
        "usr/share/tom/bin/tom-hw-preflight",
        "usr/share/tom/bin/tom-capture-qr",
        "usr/share/tom/bin/tom-migrate",
        "usr/share/tom/lib/tom/preflight.py",
        "usr/share/tom/lib/tom/hw-preflight.sh",
        "usr/share/tom/lib/tom/clear-vt.sh",
        "usr/share/tom/lib/tom/LICENSE.Apache-2.0",
        "usr/share/tom/bin/tom-brand-export",
        "usr/share/tom/lib/tom/brand_export.py",
        "usr/share/tom/branding/logo/concept-paw.svg",
        "usr/share/tom/branding/logo/concept-paw-beans.svg",
        "usr/share/tom/branding/logo/previews/concept-paw-512.png",
        "usr/share/tom/branding/logo/previews/concept-paw-beans-512.png",
        "usr/share/tom/branding/exports/manifest.json",
        "usr/share/tom/branding/exports/contact-sheet.svg",
        "usr/share/tom/branding/exports/concept-paw/concept-paw-wordmark.svg",
        "usr/share/tom/branding/exports/concept-paw-beans/concept-paw-beans-wordmark.svg",
        "usr/share/tom/branding/wallpapers/tom-default-light.svg",
        "usr/share/tom/branding/wallpapers/tom-default-light.png",
        "usr/share/tom/branding/wallpapers/tom-default-dark.svg",
        "usr/share/tom/branding/wallpapers/tom-default-dark.png",
        "etc/xdg/fcitx5/config",
        "etc/xdg/fcitx5/conf/clipboard.conf",
        "etc/xdg/fcitx5/conf/pinyin.conf",
        "etc/xdg/fcitx5/conf/quickphrase.conf",
        "etc/xdg/fcitx5/conf/wayland.conf",
        "etc/xdg/fcitx5/conf/xcb.conf",
        "etc/skel/.XCompose",
        "etc/skel/.gnupg/dirmngr.conf",
        "etc/skel/.config/gtk-3.0/bookmarks",
        "etc/skel/.config/gtk-4.0/bookmarks",
        "etc/systemd/system/tom-clear-vt.service",
        "etc/systemd/system/graphical.target.wants/tom-clear-vt.service",
        "etc/xkb/rules/evdev",
        "etc/xkb/symbols/tom",
        "usr/share/tom/default/uwsm/default",
        "usr/share/tom/default/input-methods/configure.py",
        "usr/share/tom/default/i18n/en/cli.json",
    ]
    missing_required = [dest for dest in required if dest not in owner_by_dest]
    if missing_required:
        fail(f"missing installed assets: {', '.join(missing_required)}")
    forbidden = [
        "usr/share/tom/shell/tests",
        "usr/share/tom/config/hypr/tests",
    ]
    for prefix in forbidden:
        leaks = [dest for dest in owner_by_dest if dest == prefix or dest.startswith(prefix + "/")]
        if leaks:
            fail(f"dev/test-only tree installed: {leaks[0]}")
    print(
        "ok - shell catalog/help/welcome/i18n, manual/settings docs, hardware matrix, preflight "
        "libs and branding exports/tool/wallpaper are installed; shell/tests and config/hypr/tests are not"
    )


def audit_seed_trees(root, recipes, owner_by_dest, pkg_root):
    """Audit ported seed/default/etc/config trees and active unit helper refs.

    Every default/** file is installed once read-only under
    /usr/share/tom/default/** and only its explicitly listed active subset goes
    to system/tool destinations. Every etc/** file installs at the same path
    under /etc/**. Duplicate or conflicting active paths are rejected, and
    active system units/configs may reference Tom paths only when they exist or
    are guarded by a systemd Condition* check.
    """
    def installed_path_exists(ref):
        rel = ref.lstrip("/")
        if rel in owner_by_dest:
            return True
        prefix = rel.rstrip("/") + "/"
        return any(dest.startswith(prefix) for dest in owner_by_dest)

    default_files = list(source_files_under(root, "default"))
    if not default_files:
        fail("missing default/** seed files")
    active_default = 0
    for rel in default_files:
        expected = [(f"usr/share/tom/{rel}", "tom-hw")]
        if rel in DEFAULT_ACTIVE:
            owner, dests = DEFAULT_ACTIVE[rel]
            expected.extend((dest, owner) for dest in dests)
        else:
            for prefix, (owner, dest_prefix) in DEFAULT_ACTIVE_PREFIXES.items():
                if rel.startswith(prefix):
                    expected.append((dest_prefix + rel[len(prefix):], owner))
                    break
        for dest, owner in expected:
            if dest not in owner_by_dest:
                fail(f"unowned default seed destination: {rel} -> {dest}")
            if owner_by_dest[dest] != owner:
                fail(
                    f"default seed {rel} -> {dest} owned by {owner_by_dest[dest]}, "
                    f"expected {owner}"
                )
        active_default += len(expected) - 1
    for rel in DEFAULT_ACTIVE:
        if rel not in default_files:
            fail(f"stale DEFAULT_ACTIVE entry: {rel}")

    etc_files = list(source_files_under(root, "etc"))
    if not etc_files:
        fail("missing etc/** seed files")
    for rel in etc_files:
        if rel not in owner_by_dest:
            fail(f"unowned etc seed file: {rel}")
        if owner_by_dest[rel] != "tom-desktop":
            fail(f"etc seed {rel} owned by {owner_by_dest[rel]}, expected tom-desktop")

    for dest in FORBIDDEN_ACTIVE_DESTINATIONS:
        if dest in owner_by_dest:
            fail(f"duplicate/unsafe active seed destination installed: {dest}")

    # Checked generated links and modes for the ported config tree.
    desktop_root = pkg_root / "tom-desktop"
    font_link = desktop_root / "etc/fonts/conf.d/50-tom.conf"
    if not font_link.is_symlink() or os.readlink(font_link) != "../../../usr/share/fontconfig/conf.avail/50-tom.conf":
        fail("etc/fonts/conf.d/50-tom.conf must link to the shipped fontconfig config")
    clear_link = desktop_root / "etc/systemd/system/graphical.target.wants/tom-clear-vt.service"
    if not clear_link.is_symlink() or os.readlink(clear_link) != "../tom-clear-vt.service":
        fail("graphical.target.wants/tom-clear-vt.service must link to etc/systemd/system/tom-clear-vt.service")
    sudoers = sorted((desktop_root / "etc/sudoers.d").glob("tom-*"))
    if not sudoers:
        fail("missing etc/sudoers.d/tom-* defaults")
    for path in sudoers:
        if path.stat().st_mode & 0o777 != 0o440:
            fail(f"sudoers default mode must be 0440: {path.name}")

    # Active unit/config helper references must resolve or be condition-guarded.
    ref_re = re.compile(
        r"(/usr/bin/tom(?:-[A-Za-z0-9._-]+)?|/usr/share/tom/[A-Za-z0-9._+/-]+|/usr/lib/tom/[A-Za-z0-9._+/-]+)"
    )
    condition_re = re.compile(
        r"^\s*Condition(?:PathExists|PathExistsGlob|FileNotEmpty|FileIsExecutable|"
        r"DirectoryNotEmpty)\s*=\s*(.+)$"
    )
    checked = 0
    missing = []
    for dest in sorted(owner_by_dest):
        if not (
            dest.startswith("etc/")
            or dest.startswith("usr/lib/systemd/")
            or dest.startswith("usr/share/tom/install/hardware/defaults/systemd/")
            or dest.startswith("usr/share/tom/install/provisioning/")
        ):
            continue
        if dest.startswith("etc/skel/") or dest.startswith("etc/xdg/fcitx5/"):
            # User/menu config data, not a system unit/config executing helpers.
            continue
        path = pkg_root / owner_by_dest[dest] / dest
        if not path.is_file():
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        lines = [line for line in text.splitlines() if not line.lstrip().startswith(("#", ";"))]
        body = "\n".join(lines)
        guards = set()
        for line in lines:
            match = condition_re.match(line)
            if not match:
                continue
            for part in re.split(r"[|!]+", match.group(1).strip()):
                part = part.strip()
                if part.startswith("/"):
                    guards.add(part)
        for match in ref_re.finditer(body):
            ref = match.group(1).rstrip(".,;:)'\"")
            checked += 1
            if installed_path_exists(ref) or ref in guards:
                continue
            missing.append(f"{dest}: {ref}")
    if missing:
        fail("unit/config references missing unguarded helper: " + "; ".join(sorted(set(missing))))
    print(
        f"ok - {len(default_files)} default seed files ship read-only and {active_default} "
        f"active defaults map to correct owners; {len(etc_files)} etc files install under /etc; "
        f"{checked} active helper references resolve or are Condition*-guarded"
    )


def audit_bookmarks(root, pkg_root):
    """Check the seeded GTK bookmark files: GTK line syntax, supported schemes,
    static safe defaults only (no user path placeholders or hardcoded homes)."""
    checked = 0
    for version in (3, 4):
        rel = f"config/user-defaults/gtk-{version}.0/bookmarks"
        source = root / rel
        dest = pkg_root / "tom-desktop" / f"etc/skel/.config/gtk-{version}.0/bookmarks"
        if not source.is_file():
            fail(f"missing bookmark seed: {rel}")
        if not dest.is_file():
            fail(f"missing installed bookmark seed: {rel}")
        if source.read_bytes() != dest.read_bytes():
            fail(f"installed bookmark seed differs from source: {rel}")
        text = source.read_text(encoding="utf-8")
        if not text.endswith("\n"):
            fail(f"bookmark seed must end with a newline: {rel}")
        for lineno, raw in enumerate(text.splitlines(), 1):
            if not raw or raw != raw.strip():
                fail(f"{rel}:{lineno}: blank or padded bookmark line")
            match = BOOKMARK_LINE_RE.match(raw)
            if not match:
                fail(f"{rel}:{lineno}: malformed bookmark line: {raw!r}")
            uri, label = match.group(1), match.group(2)
            scheme = uri.split("://", 1)[0]
            if scheme not in BOOKMARK_SCHEMES:
                fail(f"{rel}:{lineno}: unsupported bookmark scheme: {scheme}")
            if any(token in uri for token in ("~", "$HOME", "${HOME}")):
                fail(f"{rel}:{lineno}: seed bookmark must not depend on a user path")
            if scheme == "file":
                # Static seeds must stay user-independent; per-user file
                # bookmarks are generated from XDG dirs at first session.
                fail(f"{rel}:{lineno}: static seed must not hardcode a file path")
            if label is not None and not label.strip():
                fail(f"{rel}:{lineno}: empty bookmark label")
            checked += 1
    print(f"ok - {checked} seeded GTK bookmark entries use supported static URIs")


def audit_placeholder_settings(root, work):
    src = work / "future-src"
    dest = work / "future-pkg"
    for directory in ("bin", "lib/tom", "shell/settings", "packages/tom-settings", "docs"):
        (src / directory).mkdir(parents=True, exist_ok=True)
    current_bins = sorted(p.name for p in (root / "bin").glob("tom-settings-*"))
    for name in sorted(set(current_bins) | set(FUTURE_SETTINGS_BINS)):
        target = src / "bin" / name
        real = root / "bin" / name
        if real.is_file():
            shutil.copy2(real, target)
        else:
            target.write_text("#!/bin/bash\nexit 0\n", encoding="utf-8")
            target.chmod(0o755)
    for name in ("settings.sh", "settings-query.sh", "config-edit.sh", "config-helpers.sh", "displays.sh", "files-bookmarks.sh"):
        shutil.copy2(root / "lib" / "tom" / name, src / "lib" / "tom" / name)
    for name in FUTURE_SETTINGS_LIBS:
        lib = src / "lib" / "tom" / name
        if not lib.exists():
            lib.write_text("#!/bin/bash\n", encoding="utf-8")
    shutil.copy2(
        root / "shell" / "settings" / "SettingsWindow.qml",
        src / "shell" / "settings" / "SettingsWindow.qml",
    )
    shutil.copy2(
        root / "packages" / "tom-settings" / "tom-settings.desktop",
        src / "packages" / "tom-settings" / "tom-settings.desktop",
    )
    shutil.copy2(root / "LICENSE", src / "LICENSE")
    run_checked(
        [
            "bash",
            str(root / "packages" / "install-files.sh"),
            "tom-settings",
            str(dest),
            str(src),
        ]
    )
    for name in FUTURE_SETTINGS_BINS:
        for rel in (f"usr/share/tom/bin/{name}", f"usr/bin/{name}"):
            path = dest / rel
            if not path.is_file():
                fail(f"placeholder-aware settings glob missed future command: {rel}")
            if not os.access(path, os.X_OK):
                fail(f"placeholder-aware settings command not executable: {rel}")
        wrapper = (dest / "usr/bin" / name).read_text(encoding="utf-8")
        if f'exec /usr/share/tom/bin/{name} "$@"' not in wrapper:
            fail(f"bad wrapper for future settings command: {name}")
    for name in FUTURE_SETTINGS_LIBS:
        path = dest / "usr/share/tom" / "lib" / "tom" / name
        if not path.is_file():
            fail(f"placeholder-aware settings glob missed future helper: {name}")
    for name in current_bins:
        if not (dest / "usr/share/tom/bin" / name).is_file():
            fail(f"placeholder-aware settings glob lost existing command: {name}")
    print("ok - tom-settings globs package future path/edit/diff/refresh commands and helpers")


def slugify_heading(text):
    text = text.strip().lower()
    text = re.sub(r"[^\w\s-]", "", text)
    return text.replace(" ", "-")


def markdown_files(root):
    skip_parts = {".git", "cache", "runs", "build", "node_modules"}
    files = []
    for path in sorted(root.rglob("*.md")):
        rel = path.relative_to(root)
        if any(part in skip_parts for part in rel.parts):
            continue
        files.append(path)
    return files


def audit_docs(root, recipes):
    files = markdown_files(root)
    if root / "README.md" not in files or root / "AGENTS.md" not in files:
        fail("README.md or AGENTS.md missing")
    link_count = 0
    for path in files:
        text = path.read_text(encoding="utf-8")
        text = re.sub(r"```.*?```", "", text, flags=re.S)
        text = re.sub(r"`[^`]*`", "", text)
        links = re.findall(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)", text)
        for link in links:
            if not link or link.startswith(("http://", "https://", "mailto:", "tel:", "#")):
                continue
            if any(ch in link for ch in ("<", ">", "{", "}")):
                continue
            target_part = link.split("#", 1)[0]
            anchor = link.split("#", 1)[1] if "#" in link else ""
            if not target_part:
                continue
            dest = (path.parent / target_part).resolve()
            try:
                dest.relative_to(root.resolve())
            except ValueError:
                continue
            if not dest.exists():
                fail(f"broken markdown link in {path.relative_to(root)}: {link}")
            link_count += 1
            if anchor and dest.suffix == ".md" and dest.is_file():
                headings = []
                for line in dest.read_text(encoding="utf-8").splitlines():
                    match = re.match(r"^#+\s+(.*)$", line)
                    if match:
                        headings.append(slugify_heading(match.group(1)))
                if anchor.lower() not in headings:
                    fail(
                        f"broken markdown anchor in {path.relative_to(root)}: "
                        f"{link} (no heading #{anchor})"
                    )
    print(
        f"ok - {len(files)} markdown files ({link_count} local links/anchors, including "
        "README.md and AGENTS.md doc indexes) resolve"
    )

    for rel in ("docs/architecture.md", "docs/manual.md", "docs/development.md", "docs/status.md"):
        if not (root / rel).is_file():
            fail(f"required doc missing: {rel}")
    print("ok - current docs set is present and local links resolve")

def main():
    if len(sys.argv) != 2:
        fail("usage: ownership_coverage.py PROJECT_ROOT")
    root = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="tom-ownership-") as tmp:
        work = Path(tmp)
        dev_entries = load_dev_only(root)
        recipes, owner_by_dest, pkg_root = install_all_packages(root, work)
        audit_scope(root, recipes, owner_by_dest, pkg_root, dev_entries)
        audit_seed_trees(root, recipes, owner_by_dest, pkg_root)
        audit_bookmarks(root, pkg_root)
        audit_placeholder_settings(root, work)
        audit_docs(root, recipes)


if __name__ == "__main__":
    main()
