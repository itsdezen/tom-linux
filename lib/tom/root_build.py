#!/usr/bin/env python3
"""Assemble an Arch Linux ARM root image staging tree for Tom.

Sources:
  --fixture            synthesize a deterministic minimal Arch ARM root layout
                       (no network, no base tarball, no real pacman)
  --base-tar FILE      extract a supplied Arch Linux ARM base tarball safely

Packages come from a Tom local repository (`--repo DIR`) or an offline mirror
(`--mirror DIR`, M2e layout with mirror.json). In fixture package mode the
Tom core packages (and repository-resolvable dependencies) are verified against
the repository metadata and their payloads extracted with pure Python. In
pacman mode (`--packages-mode pacman`, default with --base-tar) the `pacman`
seam is invoked with --root (tests use a PATH/TOM_ROOT_PACMAN stub).

The builder writes the M2b image target manifest and first-boot hardware queue,
enables services, creates the user/skel/config and calls the M3a boot-chain
generator (systemd-boot/UKI default, Limine alternative, LUKS2+Btrfs
fstab/crypttab/cmdline). Builds happen in a staging directory and replace the
target atomically; a failed build leaves an existing root untouched.

No passwords or secrets are accepted: only a crypt hash (!, * or $...) may be
provided for /etc/shadow. Owners, setuid/setgid/sticky bits, POSIX ACLs and file
capabilities come from the base tarball and packages and are never flattened;
an unprivileged run skips chown and privileged xattrs (fixture seam) and
records that in the manifest.

A base tarball is a public image, so its login credentials and machine
identity are dropped: root is locked, the stock `alarm` account is removed,
and the machine-id, SSH host keys and pacman master key are reset. In pacman
mode the target gets its own keyring, populated before anything is installed,
and pacman runs in a private mount namespace (see target_chroot.py) so that
scriptlets find /dev and /proc without any mount reaching the host.
"""

import argparse
import base64
import gzip
import hashlib
import io
import json
import lzma
import os
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import boot_chain  # noqa: E402
import installer_profile  # noqa: E402
import package_set  # noqa: E402
import choices as install_choices  # noqa: E402
import pacman_keyring  # noqa: E402
import posix_acl  # noqa: E402
import repo_builder  # noqa: E402
import target_chroot  # noqa: E402
import vercmp  # noqa: E402
from package_set import parse_desc  # noqa: E402

CORE_PACKAGES = (
    "tom", "tom-settings", "tom-desktop", "tom-hw",
    "tom-cursors", "tom-keyring", "tom-boot",
)
# Packages a boot backend needs beyond the base root; systemd ships its own.
BACKEND_PACKAGES = {"limine": ("limine",), "systemd-boot": ()}
# Tools for the filesystems of the installed disk (mkinitcpio needs their fsck),
# and sudo: root is locked, so without it nobody can administer the system.
# Opens the TPM for systemd in the initramfs; systemd only loads it if it is there.
TPM2_PACKAGES = ("tpm2-tss",)
SYSTEM_PACKAGES = ("btrfs-progs", "cryptsetup", "dosfstools", "sudo")
STOCK_ACCOUNTS = ("alarm",)
KEYRING_FILES = ("tom.gpg", "tom-trusted", "tom-revoked")
GNUPG_REL = "etc/pacman.d/gnupg"
KEYRINGS_REL = "usr/share/pacman/keyrings"
# Boot images depend on the machine they are built for: the installer runs
# mkinitcpio on the target disk, so the package hook is masked during the build.
# The target's own /usr/share/libalpm/hooks stay active (root-prefixed by
# libalpm), so package hooks such as dkms's 70-dkms-install.hook still build
# broadcom-wl against the installed linux-headers during the offline install.
MASKED_HOOKS = ("90-mkinitcpio-install.hook", "90-tom-boot-splash.hook")
ARCH_MIRRORLIST_REL = "etc/pacman.d/mirrorlist"
ARCH_MIRRORS = (
    "https://fastly.mirror.pkgbuild.com/$repo/os/$arch",
    "https://geo.mirror.pkgbuild.com/$repo/os/$arch",
)
SUDOERS_REL = "etc/sudoers.d/10-tom-wheel"
# Root is locked, so wheel members need sudo to administer the system. visudo
# would look for vi, which is not installed.
SUDOERS = """%wheel ALL=(ALL:ALL) ALL
Defaults editor=/usr/bin/nvim:/usr/bin/nano
"""
PAM_ENV_REL = "etc/security/pam_env.conf"
PAM_ENV_PATH = (
    "PATH DEFAULT=@{HOME}/.local/state/tom/agent-accounts/bin:"
    "@{HOME}/.local/share/mise/shims:@{HOME}/.local/bin:"
    "/usr/local/sbin:/usr/local/bin:/usr/bin"
)
BASH_SKEL_REL = "etc/skel/.bashrc"
BASH_DEFAULTS_LINE = "[ -r /usr/share/tom/default/bash/envs ] && . /usr/share/tom/default/bash/envs"
# The Arch Linux ARM base image has Vim; Tom's editor is Neovim. They stay if a
# chosen package needs them.
BASE_UNWANTED = ("ex-vi-compat", "vim", "vim-runtime")
WRITABLE_DIRS = (
    "etc", "etc/pacman.d", "etc/systemd/system", "etc/tom",
    "var", "var/lib", "var/lib/tom", "var/lib/pacman",
    "usr", "usr/share", "usr/bin", "usr/lib", "home", "root", "boot",
)
PLATFORM_ARCH = dict(repo_builder.PLATFORMS)
PLATFORMS = tuple(repo_builder.PLATFORMS.keys())
IMAGE_PROFILES = ("desktop", "cloud")
PROFILE_IDS = ("recommended", "custom", "full")
PACKAGE_MODES = ("fixture", "pacman")
USER_RE = re.compile(r"^[a-z_][a-z0-9_-]{0,31}$")
HOSTNAME_RE = re.compile(r"^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")
TIMEZONE_RE = re.compile(r"^[A-Za-z0-9._+-]+(/[A-Za-z0-9._+-]+)*$")
LOCALE_RE = re.compile(r"^[A-Za-z0-9_.@-]+$")
LOCALE_FORMATS = ("LC_TIME", "LC_NUMERIC", "LC_MONETARY", "LC_PAPER", "LC_MEASUREMENT",
                  "LC_ADDRESS", "LC_TELEPHONE", "LC_NAME")
LANGUAGES_REL = "install/installer/languages.json"
REGIONS_REL = "config/i18n/regions.json"
KEYMAP_RE = re.compile(r"^[A-Za-z0-9_.-]+$")
# Layouts of the desktop: up to four, with a variant for each by position.
XKB_LAYOUT_RE = re.compile(r"^[a-z][a-z0-9_]{1,15}(,[a-z][a-z0-9_]{1,15}){0,3}\Z")
XKB_VARIANT_RE = re.compile(r"^[A-Za-z0-9_-]*(,[A-Za-z0-9_-]*){0,3}\Z")
KBD_MODEL_MAP_REL = "usr/share/systemd/kbd-model-map"
METADATA_NAMES = {".PKGINFO", ".BUILDINFO", ".MTREE", ".INSTALL", ".CHANGELOG"}

FIXTURE_ROOT_UUID = "11111111-1111-4111-8111-111111111111"
FIXTURE_ESP_UUID = "22222222-2222-4222-8222-222222222222"
FIXTURE_LUKS_UUID = "33333333-3333-4333-8333-333333333333"
FIXTURE_PKGVER = "0.1.0dev-1"
FIXTURE_KVER = "6.12-tom"
FIXTURE_PKGBASE = "linux-tom"

ENABLED_UNITS = (
    ("NetworkManager.service", "multi-user.target"),
    ("greetd.service", "multi-user.target"),
    ("tom-provision-hardware.service", "multi-user.target"),
    ("systemd-timesyncd.service", "multi-user.target"),
    ("ufw.service", "multi-user.target"),
    ("power-profiles-daemon.service", "multi-user.target"),
    ("fstrim.timer", "timers.target"),
    ("snapper-timeline.timer", "timers.target"),
    ("snapper-cleanup.timer", "timers.target"),
)
UNIT_DIRS = ("etc/systemd/system", "usr/lib/systemd/system")
UNIT_RE = re.compile(r"^[A-Za-z0-9:_.\\-]+(@[A-Za-z0-9:_.\\-]*)?\.(service|socket|timer|target|path)$")
# The graphical login on the first console, which falls back to a text login;
# greetd itself ships a login that starts /bin/sh. bin/tom-autologin edits it.
# The layout and PAM service follow the standard greetd/system-login layout;
# text_mode is ignored
# by older greetd and leaves the console as Plymouth left it on newer ones.
GREETD_CONFIG = """# Generated by tom-root-build: log in and start the Tom desktop.
[terminal]
vt = 1
text_mode = false

[general]
service = "tom-login"

[default_session]
command = "bash /usr/share/tom/config/hypr/greeter.sh"
user = "greeter"
"""
# Only the first session after the start: the disk has just asked for a secret.
GREETD_AUTOLOGIN = """
[initial_session]
command = "bash /usr/share/tom/config/hypr/greeter.sh auto"
user = "{user}"
"""
# Without a password at the login nothing can open an encrypted password store, so
# its first one has none; it lies on the encrypted disk.
OPEN_KEYRING = """[keyring]
display-name=Default keyring
ctime=0
mtime=0
lock-on-idle=false
lock-after=false
"""
# systemd goes on reporting on the console and buries the login prompt. The
# signals (systemd(1)) turn that off for the login and on again for the shutdown.
GREETD_CONSOLE_REL = "etc/systemd/system/greetd.service.d/10-tom-console.conf"
GREETD_CONSOLE = """# Generated by tom-root-build: keep boot messages out of the login prompt.
[Service]
ExecStartPre=-/usr/bin/kill -s RTMIN+21 1
ExecStopPost=-/usr/bin/kill -s RTMIN+20 1
"""
# Arch writes \S{PRETTY_NAME}, which agreety does not understand; \S alone means
# the same to agetty.
ISSUE = "\\S \\r (\\l)\n\n"
# The Arch Linux ARM base image starts sshd. Nobody asked for remote login, so it
# is off until `systemctl enable sshd`; the preset keeps it off for preset-all.
REMOTE_LOGIN_UNITS = ("sshd.service", "sshd.socket", "sshdgenkeys.service")
REMOTE_LOGIN_PRESET_REL = "etc/systemd/system-preset/10-tom-remote-login.preset"
# Creates sshd sockets by itself, among others for the host of a virtual machine.
SSH_GENERATOR_REL = "etc/systemd/system-generators/systemd-ssh-generator"
SNAPPER_CONFIG_REL = "etc/snapper/configs/root"
SNAPPER_LIST_REL = "etc/conf.d/snapper"
SNAPPER_CONFIG = """# Snapshots of the system, written by tom-root-build. See snapper-configs(5).
# /home and /var/log are subvolumes of their own and are not part of them.
SUBVOLUME="/"
FSTYPE="btrfs"
QGROUP=""
SPACE_LIMIT="0.3"
FREE_LIMIT="0.2"
UNIQUE_NUMBERS="yes"

# Administrators may see and take snapshots without a password prompt.
ALLOW_USERS=""
ALLOW_GROUPS="wheel"
SYNC_ACL="no"
BACKGROUND_COMPARISON="yes"

# Snapshots around package changes and updates.
NUMBER_CLEANUP="yes"
NUMBER_MIN_AGE="3600"
NUMBER_LIMIT="20"
NUMBER_LIMIT_IMPORTANT="10"

# Hourly snapshots: the last six hours and one for each day of the last week.
TIMELINE_CREATE="yes"
TIMELINE_CLEANUP="yes"
TIMELINE_MIN_AGE="3600"
TIMELINE_LIMIT_HOURLY="6"
TIMELINE_LIMIT_DAILY="7"
TIMELINE_LIMIT_WEEKLY="0"
TIMELINE_LIMIT_MONTHLY="0"
TIMELINE_LIMIT_QUARTERLY="0"
TIMELINE_LIMIT_YEARLY="0"

EMPTY_PRE_POST_CLEANUP="yes"
EMPTY_PRE_POST_MIN_AGE="3600"
"""
# Arch locks an account for ten minutes after three wrong passwords. The pam
# package owns this file and keeps a changed one on updates.
FAILLOCK_REL = "etc/security/faillock.conf"
FAILLOCK = """# Generated by tom-root-build; see faillock.conf(5). After ten wrong passwords
# an account waits two minutes, at login, for sudo and on the lock screen.
deny = 10
unlock_time = 120
"""

# Power and sleep defaults are generated here because the
# package ownership map only ships the logind drop-ins; hardware leaves add
# later, higher-priority sleep drop-ins and device rules as needed.
TOM_SLEEP_CONF_REL = "etc/systemd/sleep.conf.d/10-tom-sleep.conf"
TOM_POWER_PROFILES_REL = "etc/tmpfiles.d/10-tom-power-profiles.conf"
TOM_INTEL_HWP_BOOST_REL = "etc/tmpfiles.d/10-tom-intel-hwp-boost.conf"
TOM_USB_AUTOSUSPEND_REL = "etc/modprobe.d/10-tom-usb-autosuspend.conf"
TOM_MOTORCOMM_PM_REL = "etc/udev/rules.d/60-tom-motorcomm-pm.rules"
TOM_NVME_TUNING_REL = "etc/udev/rules.d/60-tom-nvme-tuning.rules"
TOM_WAKEUP_FILTER_REL = "etc/udev/rules.d/90-tom-wakeup-filter.rules"
TOM_SYSTEM_SLEEP_DIR = "usr/lib/systemd/system-sleep"

# Sleep/power defaults under default/systemd and etc. They are copied into
# built roots here and carried in the live installer
# bundle so root builds work from both a checkout and the installer medium.
POWER_DEFAULT_FILES = (
    ("default/systemd/logind.conf.d/10-tom-power-button.conf",
     "usr/lib/systemd/logind.conf.d/10-tom-power-button.conf", 0o644),
    ("default/systemd/logind.conf.d/20-tom-lid.conf",
     "usr/lib/systemd/logind.conf.d/20-tom-lid.conf", 0o644),
    ("etc/systemd/logind.conf.d/20-inhibit-delay.conf",
     "etc/systemd/logind.conf.d/20-inhibit-delay.conf", 0o644),
    ("etc/systemd/logind.conf.d/30-lid-external-power.conf",
     "etc/systemd/logind.conf.d/30-lid-external-power.conf", 0o644),
    ("default/systemd/system-sleep/tom-sleep-stats",
     "usr/lib/systemd/system-sleep/tom-sleep-stats", 0o755),
    ("default/systemd/system/fprintd.service.d/10-stop-timeout.conf",
     "usr/lib/systemd/system/fprintd.service.d/10-stop-timeout.conf", 0o644),
    ("default/systemd/system/supergfxd.service.d/delay-start.conf",
     "usr/lib/systemd/system/supergfxd.service.d/delay-start.conf", 0o644),
    ("default/systemd/system/tom-hibernate-swap.service",
     "usr/lib/systemd/system/tom-hibernate-swap.service", 0o644),
    ("default/systemd/zram-generator.conf.d/90-tom.conf",
     "usr/lib/systemd/zram-generator.conf.d/90-tom.conf", 0o644),
    ("etc/systemd/system/plocate-updatedb.service.d/ac-only.conf",
     "etc/systemd/system/plocate-updatedb.service.d/ac-only.conf", 0o644),
    ("etc/NetworkManager/conf.d/tom-wifi-powersave.conf",
     "etc/NetworkManager/conf.d/tom-wifi-powersave.conf", 0o644),
)
POWER_DEFAULT_SOURCES = tuple(src for src, _, _ in POWER_DEFAULT_FILES)

# Session defaults under default/uwsm, default/wayland-sessions, etc/pam.d
# and default/splash. Root builds install
# them from the checkout or live-installer bundle, and the text login/autologin
# keep the same fallbacks as before.
SESSION_DEFAULT_FILES = (
    ("default/uwsm/default", "usr/share/tom/default/uwsm/default", 0o644),
    ("default/uwsm/env.d/10-tom", "usr/share/tom/default/uwsm/env.d/10-tom", 0o644),
    ("default/uwsm/env.d/10-tom", "usr/share/uwsm/env.d/10-tom", 0o644),
    ("default/wayland-sessions/tom.desktop", "usr/share/wayland-sessions/tom.desktop", 0o644),
    ("etc/pam.d/greetd-greeter", "etc/pam.d/greetd-greeter", 0o644),
    ("etc/pam.d/tom-login", "etc/pam.d/tom-login", 0o644),
    ("default/splash/login-session.env", "usr/share/tom/default/splash/login-session.env", 0o644),
)
SESSION_DEFAULT_SOURCES = tuple(dict.fromkeys(src for src, _, _ in SESSION_DEFAULT_FILES))
# lib/tom/iso_build.py bundles root_build.POWER_DEFAULT_SOURCES for the live
# installer; keep every source tom-root-build reads from its own tree there.
POWER_DEFAULT_SOURCES += SESSION_DEFAULT_SOURCES

TOM_POWER_PROFILES = (
    "# Generated by tom-root-build.\n"
    "# Tom's desktop power picker manages the profile explicitly, so disable\n"
    "# power-profiles-daemon's battery_aware downgrade and keep\n"
    "# balanced on balance_performance when unplugged.\n"
    "d /var/lib/power-profiles-daemon 0755 root root -\n"
    "f /var/lib/power-profiles-daemon/state.ini 0644 root root - "
    "[State]\\nbattery_aware=false\\n\n"
)

TOM_INTEL_HWP_BOOST = """# Generated by tom-root-build.
# Boost Intel HWP frequency immediately on I/O wakeups for snappier interactive
# bursts under the powersave governor (including balanced mode). Boot-only (w!),
# so manual overrides stick until reboot, and a silent no-op on systems without
# Intel HWP (AMD, ARM, older Intel CPUs).
w! /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost - - - - 1
"""

TOM_USB_AUTOSUSPEND = """# Generated by tom-root-build.
# Keep USB devices from autosuspending by default: autosuspend drops USB-C hubs,
# docks, webcams and keyboards after a couple of idle seconds. Hardware leaves
# enable runtime PM only on devices that need it. Kernels with usbcore built in
# ignore this option; the Samsung Galaxy Book4 Edge 14 leaf adds it to cmdline.
options usbcore autosuspend=-1
"""

TOM_MOTORCOMM_PM = """# Generated by tom-root-build.
# Enable PCI runtime PM (D3cold) for Motorcomm YT6801 (1f0a:6801) Ethernet
# controllers bound to dwmac-motorcomm. YT6801 rev 01 keeps its upstream PCIe
# root port active in D0/D3hot and blocks Intel Package C10 (~2 W idle penalty
# when unplugged). With dwmac-motorcomm's no-carrier runtime PM support,
# setting power/control=auto drops the NIC and its root port to D3cold after
# 10s without carrier while preserving automatic link-up detection on cable
# plug-in. Harmless on kernels without dwmac-motorcomm runtime PM (the driver
# holds its runtime PM reference active).
ACTION=="add|bind", SUBSYSTEM=="pci", DRIVER=="dwmac-motorcomm", ATTR{vendor}=="0x1f0a", ATTR{device}=="0x6801", ATTR{power/control}="auto"
"""

TOM_NVME_TUNING = """# Generated by tom-root-build.
# Cap NVMe APST autonomous exit latency at 15ms (matching Linux's own primary
# idle tier boundary, apst_primary_latency_tol_us) instead of the 100ms kernel
# default. Allows PS3 (~25-50mW, ~1.5-15ms exit) so laptops stay cool and
# efficient at idle, while blocking PS4's 50-100ms wake stalls after 2s of disk
# idle (~20-45mW tradeoff while awake). Does not affect s2idle/S0ix sleep power:
# nvme_suspend() explicitly enters the deepest power state or PCI D3 regardless
# of the APST latency tolerance. Only lowers the 100000us kernel default so a
# user-set nvme_core.default_ps_max_latency_us (including 0 to disable APST) is
# left alone.
ACTION=="add|change", SUBSYSTEM=="nvme", KERNEL=="nvme[0-9]*", TEST=="power/pm_qos_latency_tolerance_us", ATTR{power/pm_qos_latency_tolerance_us}=="100000", ATTR{power/pm_qos_latency_tolerance_us}="15000"
"""

TOM_WAKEUP_FILTER = """# Generated by tom-root-build.
# Generalized to every PCI
# Wi-Fi endpoint so firmware interrupts and WoWLAN wakes do not interrupt
# s2idle/deep sleep. The lid, power button and internal keyboard still wake.
# Hardware leaves add device-specific rules on top of this filter.
ACTION=="add|bind|change", SUBSYSTEM=="pci", ATTR{class}=="0x028000", \\
  ATTR{power/wakeup}="disabled", ATTR{../power/wakeup}="disabled"
"""

TOM_SLEEP_UNMOUNT_FUSE = r"""#!/bin/bash
# Generated by tom-root-build.

# Lazy-unmount gvfsd-fuse filesystems before suspend/hibernate to prevent the
# kernel's process freeze from timing out. FUSE daemons (like gvfsd-fuse from
# Nautilus) can block in uninterruptible sleep during freeze, causing suspend
# to silently fail. After wake, restart gvfs so the FUSE mount is restored.

mounts=${TOM_SLEEP_PROC_MOUNTS:-/proc/mounts}
run_user_root=${TOM_SLEEP_RUN_USER_ROOT:-/run/user}

if [[ ${1:-} == "pre" ]]; then
  while IFS=' ' read -r _ mountpoint fstype _; do
    if [[ $fstype == fuse.gvfsd-fuse ]]; then
      mountpoint=$(printf '%b' "$mountpoint")
      fusermount3 -uz "$mountpoint" 2>/dev/null || fusermount -uz "$mountpoint" 2>/dev/null || true
    fi
  done <"$mounts"
fi

if [[ ${1:-} == "post" ]]; then
  # Hand the restart to a timer unit: systemd kills anything this hook leaves
  # behind when the sleep service ends, and user.slice stays frozen until the
  # hook returns.
  for uid_dir in "$run_user_root"/*; do
    uid=${uid_dir##*/}
    if [[ -S $uid_dir/bus ]]; then
      systemd-run --quiet --no-block --collect --on-active=5         --timer-property=AccuracySec=1s --uid="$uid"         --setenv=DBUS_SESSION_BUS_ADDRESS="unix:path=$uid_dir/bus"         --setenv=XDG_RUNTIME_DIR="$uid_dir"         systemctl --user restart gvfs-daemon.service 2>/dev/null || true
    fi
  done
fi
"""

TOM_SLEEP_FPRINTD_RESUME = r"""#!/bin/bash
# Generated by tom-root-build.

# Suspend can wedge fprintd's claim; restart it after resume to clear it.
# Upstream: https://gitlab.freedesktop.org/libfprint/fprintd/-/issues/173

if [[ ${1:-} == "post" ]]; then
  # user.slice stays frozen until this hook returns; enqueue rather than wait.
  systemctl --no-block try-restart fprintd.service 2>/dev/null || true
fi
"""

TOM_SLEEP_KEYBOARD_BACKLIGHT = r"""#!/bin/bash
# Generated by tom-root-build.

# Turn off keyboard backlight before hibernate to prevent hang on power-off.
# The ASUS keyboard controller can block S4 shutdown if LEDs are active.

sleep_action=${SYSTEMD_SLEEP_ACTION:-${2:-}}
leds_dir=${TOM_SLEEP_LEDS_DIR:-/sys/class/leds}

[[ ${1:-} == "pre" ]] || exit 0
case $sleep_action in
  hibernate | hybrid-sleep | suspend-then-hibernate) ;;
  *) exit 0 ;;
esac

device=""
for candidate in "$leds_dir"/*kbd_backlight*; do
  if [[ -e $candidate ]]; then
    device="$(basename "$candidate")"
    break
  fi
done

if [[ -n $device ]]; then
  brightnessctl -d "$device" set 0 >/dev/null 2>&1 || true
fi
"""

TOM_SLEEP_FORCE_IGPU = r"""#!/bin/bash
# Generated by tom-root-build.

set -e

# Use the Vfio to Integrated trick to turn off NVIDIA dGPU when in integrated
# mode without needing to restart the computer. This is needed because computers
# like the Asus G14 will wake after suspend in Hybrid mode, even if the system
# was in Integrated mode before suspending.

restore_marker=${TOM_SLEEP_FORCE_IGPU_MARKER:-/run/tom-force-igpu-integrated}
supergfxctl=${TOM_SLEEP_SUPERGFXCTL:-/usr/bin/supergfxctl}
supergfxd_conf=${TOM_SLEEP_SUPERGFXD_CONF:-/etc/supergfxd.conf}
settle=${TOM_SLEEP_FORCE_IGPU_SETTLE:-4}
sleep_action=${SYSTEMD_SLEEP_ACTION:-${2:-}}
[[ -x $supergfxctl ]] || exit 0

switch_mode() {
  local expected="$1" current

  if ! timeout --kill-after=1s 3s "$supergfxctl" -m "$expected"; then
    echo "Could not request the GPU transition to $expected mode" >&2
    return 1
  fi
  for _ in {1..10}; do
    if current=$(timeout --kill-after=1s 2s "$supergfxctl" -g 2>/dev/null) &&
      [[ $current == "$expected" ]]; then
      return 0
    fi
    sleep 1
  done

  echo "Could not confirm the GPU transition to $expected mode" >&2
  return 1
}

case "${1:-}" in
  pre)
    # Remember the mode this sleep cycle started in. supergfxctl persists the
    # temporary hibernate switch to Vfio, so post must not consult that mutable
    # value when deciding whether to restore Integrated mode.
    if [[ -L $restore_marker ]]; then
      exit 1
    elif [[ ! -f $restore_marker ]]; then
      grep -Eq '"mode"[[:space:]]*:[[:space:]]*"Integrated"' "$supergfxd_conf" 2>/dev/null || exit 0
      install -m 0600 -T /dev/null "$restore_marker"
    fi

    # Before hibernating, switch to Vfio so the nvidia driver is detached from
    # the dGPU. Without this, hibernate resume fails because the nvidia driver
    # can't freeze a powered-off dGPU (returns -EIO), which aborts resume.
    if [[ $sleep_action == "hibernate" ]]; then
      switch_mode Vfio
    fi
    ;;
  post)
    [[ -f $restore_marker && ! -L $restore_marker ]] || exit 0

    # small delay so the device is fully re-enumerated
    [[ $settle == "0" ]] || sleep "$settle"

    # force-bind dGPU to vfio (fully detached from nvidia)
    switch_mode Vfio

    # then go back to Integrated, which powers it off again
    switch_mode Integrated
    rm -f -- "$restore_marker"
    ;;
esac
"""
# ufw keeps its rules in files; `ufw enable` would also load them into the
# running kernel, which here is the installer's.
UFW_REL = "etc/ufw/ufw.conf"
UFW_DEFAULTS_REL = "etc/default/ufw"
UFW_BEFORE_REL = "etc/ufw/before.rules"
UFW_VM_MARK = "# Tom: virtual machines"
UFW_VM_RULES = (
    UFW_VM_MARK + " on this computer get an address and names from it, and reach",
    "# the network. Only libvirt (module vm) has this interface.",
    "-A ufw-before-input -i virbr0 -p udp -m multiport --dports 53,67 -j ACCEPT",
    "-A ufw-before-input -i virbr0 -p tcp --dport 53 -j ACCEPT",
    "-A ufw-before-forward -i virbr0 -j ACCEPT",
    "",
)
KEYRING_MODULE_REL = "usr/lib/security/pam_gnome_keyring.so"
# "-" and "optional": a login works without it.
KEYRING_PAM = {
    "etc/pam.d/greetd": ("-auth      optional     pam_gnome_keyring.so",
                         "-session   optional     pam_gnome_keyring.so auto_start"),
    "etc/pam.d/passwd": ("-password  optional     pam_gnome_keyring.so use_authtok",),
}
CATALOG_REL = "usr/share/tom/catalog"
MODULES_REL = "usr/share/tom/modules"
MODULE_STATE_REL = "etc/tom/modules.json"
IMAGE_DIR_REL = "var/lib/tom/image"
SCAN_REL = f"{IMAGE_DIR_REL}/hardware-scan"
PENDING_REL = f"{IMAGE_DIR_REL}/pending-packages"
# Ask every hardware leaf what this machine needs. TOM_TARGET_ROOT keeps the
# files that they write in a scratch directory and disables live actions; a leaf
# that fails here runs again, for real, at the first boot.
HARDWARE_SCAN = r"""
while IFS= read -r leaf || [[ -n $leaf ]]; do
  leaf=${leaf%%#*}
  leaf=${leaf//[[:space:]]/}
  [[ -z $leaf ]] || bash "$TOM_ROOT/install/hardware/$leaf" >/dev/null || echo "scan: $leaf failed" >&2
done <"$TOM_ROOT/install/hardware/leaves.list"
"""
# Scripts and root keep bash, whatever shell the user chose.
FALLBACK_SHELL = "/bin/bash"
DEFAULT_GROUPS = ("wheel", "audio", "video", "storage", "network", "input", "render")
FALLBACK_GIDS = {
    "wheel": 998, "audio": 995, "video": 994, "storage": 993,
    "network": 990, "input": 992, "render": 991, "users": 100,
}


class RootBuildError(Exception):
    pass


def repo_root():
    return Path(__file__).resolve().parents[2]


def source_date_epoch(value=None):
    raw = value if value is not None and value != "" else os.environ.get("SOURCE_DATE_EPOCH")
    if raw is None or raw == "":
        return None
    try:
        epoch = int(raw)
    except ValueError:
        raise RootBuildError(f"invalid SOURCE_DATE_EPOCH: {raw}")
    if epoch < 0:
        raise RootBuildError("SOURCE_DATE_EPOCH must be non-negative")
    return epoch


def normalize_uuid(value, what, fixture_default=None):
    if value is None:
        value = fixture_default
    if not value:
        raise RootBuildError(f"--{what}-uuid is required")
    if not boot_chain.UUID_RE.match(value):
        raise RootBuildError(f"invalid {what} UUID: {value!r}")
    return value.lower()


def validate_plain(value, regex, what):
    if not value or not regex.match(value):
        raise RootBuildError(f"invalid {what}: {value!r}")
    return value


# --------------------------------------------------------------------------
# File helpers
# --------------------------------------------------------------------------

def write_file(root, rel, content, mode=0o644, epoch=None):
    check_parent_safe(root, rel)
    target = root / rel
    data = content.encode("utf-8") if isinstance(content, str) else content
    if target.is_symlink() or target.is_dir():
        raise RootBuildError(f"refusing to replace non-regular path: {rel}")
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.parent / f".{target.name}.tom-tmp.{os.getpid()}"
    try:
        tmp.write_bytes(data)
        os.chmod(tmp, mode)
        if epoch is not None:
            os.utime(tmp, (epoch, epoch))
        os.replace(tmp, target)
    finally:
        if tmp.exists():
            tmp.unlink()


def ensure_dir(path, mode=0o755, epoch=None):
    path.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(path, mode)
        if epoch is not None:
            os.utime(path, (epoch, epoch))
    except OSError:
        pass


def write_symlink(path, target, epoch=None):
    if path.is_symlink() or path.exists():
        if path.is_dir() and not path.is_symlink():
            raise RootBuildError(f"refusing to replace directory with symlink: {path}")
        path.unlink()
    path.parent.mkdir(parents=True, exist_ok=True)
    os.symlink(target, path)
    if epoch is not None:
        try:
            os.utime(path, (epoch, epoch), follow_symlinks=False)
        except (OSError, NotImplementedError):
            pass


def normalize_mtimes(root, epoch):
    if epoch is None:
        return
    paths = [root, *root.rglob("*")]
    for path in sorted(paths, key=lambda p: len(p.parts), reverse=True):
        try:
            os.utime(path, (epoch, epoch), follow_symlinks=False)
        except (OSError, NotImplementedError):
            pass


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


# --------------------------------------------------------------------------
# Repository / mirror loading
# --------------------------------------------------------------------------

def read_repo_database(db_path):
    packages = {}
    if not db_path.is_file():
        raise RootBuildError(f"repository database not found: {db_path}")
    try:
        with tarfile.open(db_path, "r:*") as archive:
            for member in archive.getmembers():
                if not member.isfile() or not member.name.endswith("/desc"):
                    continue
                handle = archive.extractfile(member)
                if handle is None:
                    continue
                fields = parse_desc(handle.read().decode("utf-8", "replace"))
                name = (fields.get("NAME") or [""])[0]
                if not name:
                    continue
                filename = (fields.get("FILENAME") or [""])[0]
                if not filename:
                    raise RootBuildError(f"repository entry {member.name} has no %FILENAME%")
                pkg = {
                    "name": name,
                    "filename": filename,
                    "version": (fields.get("VERSION") or [""])[0],
                    "desc": (fields.get("DESC") or [""])[0],
                    "csize": int((fields.get("CSIZE") or ["0"])[0] or 0),
                    "isize": int((fields.get("ISIZE") or ["0"])[0] or 0),
                    "sha256": (fields.get("SHA256SUM") or [""])[0],
                    "url": (fields.get("URL") or [""])[0],
                    "license": fields.get("LICENSE") or [],
                    "arch": (fields.get("ARCH") or [""])[0],
                    "depends": fields.get("DEPENDS") or [],
                    "provides": fields.get("PROVIDES") or [],
                    "conflicts": fields.get("CONFLICTS") or [],
                }
                if not re.match(r"^[a-z0-9][a-z0-9@._+-]*$", name):
                    raise RootBuildError(f"invalid package name in repository: {name!r}")
                if "/" in filename or filename in ("", ".", ".."):
                    raise RootBuildError(f"unsafe package filename in repository: {filename!r}")
                packages[name] = pkg
    except (OSError, tarfile.TarError) as exc:
        raise RootBuildError(f"cannot read repository database {db_path}: {exc}")
    if not packages:
        raise RootBuildError(f"repository database is empty: {db_path}")
    return packages


def resolve_repository(inputs):
    """Return (repo_dir, packages, signed_mirror) after verifying metadata."""
    mirror = inputs.get("mirror")
    repo = inputs.get("repo")
    platform = inputs["platform"]
    arch = PLATFORM_ARCH[platform]
    signed = False
    if mirror:
        mirror_dir = Path(mirror)
        manifest_path = mirror_dir / "mirror.json"
        if not manifest_path.is_file():
            raise RootBuildError(f"mirror manifest not found: {manifest_path}")
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise RootBuildError(f"cannot parse {manifest_path}: {exc}")
        if manifest.get("format") != 1:
            raise RootBuildError("mirror.json format must be 1")
        if manifest.get("offline") is not True:
            raise RootBuildError("mirror.json must describe an offline mirror")
        platforms = manifest.get("platforms") or {}
        if platform not in platforms:
            raise RootBuildError(f"mirror does not include platform {platform}")
        if platforms[platform].get("arch") != arch:
            raise RootBuildError(f"mirror platform {platform} does not map to {arch}")
        repos = manifest.get("repositories") or {}
        if arch not in repos:
            raise RootBuildError(f"mirror has no {arch} repository")
        entry = repos[arch]
        rel = entry.get("path") or arch
        if "/" in str(rel) or ".." in str(rel):
            raise RootBuildError("mirror repository path is unsafe")
        repo_dir = mirror_dir / rel
        db_rel = entry.get("db")
        db_path = mirror_dir / db_rel if db_rel else repo_dir / "tom.db"
        if not db_path.is_file():
            raise RootBuildError(f"mirror repository database missing: {db_path}")
        if entry.get("db_sha256") and sha256_file(db_path) != entry["db_sha256"]:
            raise RootBuildError("mirror repository database checksum mismatch")
        files_rel = entry.get("files")
        if files_rel:
            files_path = mirror_dir / files_rel
            if not files_path.is_file():
                raise RootBuildError(f"mirror files database missing: {files_path}")
            if entry.get("files_sha256") and sha256_file(files_path) != entry["files_sha256"]:
                raise RootBuildError("mirror files database checksum mismatch")
        signed = bool(entry.get("signed"))
        if signed:
            if not (Path(str(db_path) + ".sig").is_file() or (repo_dir / "tom.db.sig").is_file()):
                raise RootBuildError("mirror is marked signed but the database signature is missing")
        packages = read_repo_database(db_path)
    else:
        repo_dir = Path(repo)
        if not repo_dir.is_dir():
            raise RootBuildError(f"repository directory not found: {repo_dir}")
        db_path = repo_dir / "tom.db"
        if not db_path.is_file():
            candidates = sorted(p for p in repo_dir.glob("*.db") if p.is_file())
            if len(candidates) != 1:
                raise RootBuildError(f"repository database tom.db not found in {repo_dir}")
            db_path = candidates[0]
        packages = read_repo_database(db_path)
    return repo_dir.resolve(), packages, signed


def package_compatible(pkg, arch):
    return pkg["arch"] in ("any", arch)


def required_packages(boot, package_mode, packages, tpm2=False):
    """Core packages plus what the boot backend and disk unlocking need.

    A fixture-mode build may take the boot loader from the base root, so there
    the backend packages are only added when the repository carries them. The
    system tools may come from the base root in both modes.
    """
    extra = BACKEND_PACKAGES[boot] + (TPM2_PACKAGES if tpm2 else ())
    if package_mode != "pacman":
        extra = tuple(name for name in extra if name in packages)
    return CORE_PACKAGES + extra + tuple(name for name in SYSTEM_PACKAGES if name in packages)


def resolve_packages(packages, arch, required=CORE_PACKAGES):
    try:
        return package_set.resolve(packages, arch, required)[0]
    except package_set.PackageSetError as exc:
        raise RootBuildError(str(exc))


def base_inventory(base_tar):
    """Packages of a base tarball. A prebuilt Tom root (tom/root on the ISO)
    lists them in the manifest next to it, which saves reading the archive."""
    base_tar = Path(base_tar)
    manifest = base_tar.with_name("image-build.json")
    if base_tar.name in ("root.tar.gz", "root.tar.xz") and manifest.is_file():
        try:
            installed = json.loads(manifest.read_text(encoding="utf-8")).get("installed")
        except (OSError, ValueError, AttributeError) as exc:
            raise RootBuildError(f"cannot read {manifest}: {exc}")
        if installed:
            return installed
    try:
        return package_set.installed_in_tar(base_tar)
    except package_set.PackageSetError as exc:
        raise RootBuildError(str(exc))


def plan_packages(repo, packages, *, platform, boot, package_mode, profile, modules=(), installed=None,
                  tpm2=False, choices=None):
    """Choose everything a root gets: defaults, boot chain and modules.

    In pacman mode the mirror must be complete: a missing default package or an
    unsatisfied dependency stops the build here, before anything is written, and
    modules the mirror cannot deliver are refused (Custom) or left out (Full).
    Fixture mode takes what its small repository has and records the rest.
    `choices` are the apps and settings of the installer: the apps replace the
    defaults, and what was not chosen is not installed.
    """
    arch = PLATFORM_ARCH[platform]
    strict = package_mode == "pacman"
    installed = (installed or []) if strict else None
    try:
        required = required_packages(boot, package_mode, packages, tpm2)
        defaults = package_set.default_packages(package_set.lists_dir(repo), platform)
        table = install_choices.load(repo)
        chosen = install_choices.check(table, choices or {}, arch)
        chosen_packages, others = install_choices.packages(table, chosen)
        others = [*others, *BASE_UNWANTED]
        # An app of the base root that was not chosen goes away.
        defaults = list(dict.fromkeys([*(name for name in defaults if name not in others), *chosen_packages]))
        if installed:
            installed = [entry for entry in installed if entry["name"] not in others]
        kernel = package_set.missing_kernel(packages, arch, installed) if strict else []
        base_names = list(dict.fromkeys([*required, *defaults, *kernel]))
        absent = [name for name in base_names if name not in packages]
        fallbacks = {name: package_set.FALLBACKS[name] for name in absent if name in package_set.FALLBACKS}
        if kernel:
            fallbacks["linux-tom"] = f"the Arch kernel package {kernel[0]} is used"
        missing = [name for name in absent if name not in fallbacks]
        fatal = missing if strict else [name for name in missing if name in required]
        if fatal:
            raise RootBuildError("required package(s) missing from repository: " + ", ".join(fatal))
        gaps = {}
        if strict:
            candidates = {
                key: module for key, module in installer_profile.load_modules(repo).items()
                if module["offline"] and installer_profile.module_compatible(module, arch, platform)
            }
            gaps = package_set.module_gaps(packages, arch, base_names, candidates, installed)
        resolution = installer_profile.resolve(
            repo, profile, modules, arch=arch, platform=platform, unavailable=gaps,
            extra=install_choices.modules(chosen))
        wanted = list(dict.fromkeys([*base_names, *resolution["module_packages"]]))
        missing = [name for name in wanted if name not in packages and name not in fallbacks]
        selected, unresolved = package_set.resolve(
            packages, arch, [name for name in wanted if name in packages], installed)
        if unresolved:
            raise RootBuildError("the mirror does not satisfy these dependencies: " + "; ".join(
                f"{name} needs {', '.join(items)}" for name, items in sorted(unresolved.items())))
    except (package_set.PackageSetError, installer_profile.ProfileError, install_choices.ChoiceError) as exc:
        raise RootBuildError(str(exc))
    return {
        "arch": arch,
        "choices": chosen,
        "chosen_packages": chosen_packages,
        "unwanted": [name for name in others if name not in selected],
        "resolution": resolution,
        "selected": selected,
        "wanted": wanted,
        "installed": installed,
        "module_gaps": gaps,
        "package_set": {
            "complete": not missing,
            "defaults": len(defaults),
            "missing": sorted(missing),
            "fallbacks": fallbacks,
        },
    }


def verify_package_files(repo_dir, packages, selected):
    for name in selected:
        pkg = packages[name]
        path = repo_dir / pkg["filename"]
        if not path.is_file() or path.is_symlink():
            raise RootBuildError(f"package file missing for {name}: {pkg['filename']}")
        try:
            path.resolve().relative_to(repo_dir)
        except ValueError:
            raise RootBuildError(f"package file escapes repository: {pkg['filename']}")
        digest = sha256_file(path)
        if pkg["sha256"] and digest != pkg["sha256"]:
            raise RootBuildError(
                f"package checksum mismatch for {name}: expected {pkg['sha256']}, got {digest}"
            )
        if pkg["csize"] and path.stat().st_size != pkg["csize"]:
            raise RootBuildError(f"package size mismatch for {name}")
    check_conflicts(packages, selected)


def check_conflicts(packages, selected):
    """Reject conflicts inside the selected closure, following libalpm.

    A package never conflicts with itself (replacing a virtual name uses
    provides + conflicts on the same token), version constraints are honoured,
    and an unversioned provision cannot satisfy a versioned conflict.
    """
    def constraint(text):
        try:
            return vercmp.parse_constraint(text)
        except ValueError as exc:
            raise RootBuildError(str(exc))

    offered = {}
    for name in selected:
        offered.setdefault(name, []).append((name, packages[name].get("version", "")))
        for item in packages[name].get("provides", []):
            token, _operator, version = constraint(item)
            offered.setdefault(token, []).append((name, version))
    for name in selected:
        for conflict in packages[name].get("conflicts", []):
            token, operator, wanted = constraint(conflict)
            others = {
                other for other, version in offered.get(token, [])
                if other != name and vercmp.satisfies(version, operator, wanted)
            }
            if others:
                raise RootBuildError(
                    f"package conflict: '{name}' conflicts with " + ", ".join(sorted(others))
                )


# --------------------------------------------------------------------------
# Package payload extraction / pacman seam
# --------------------------------------------------------------------------

def package_tar_bytes(path):
    data = Path(path).read_bytes()
    name = Path(path).name
    if name.endswith(".pkg.tar.zst"):
        return repo_builder.decompress_zstd(data)
    if name.endswith(".pkg.tar.gz"):
        return gzip.decompress(data)
    if name.endswith(".pkg.tar.xz"):
        return lzma.decompress(data)
    if name.endswith(".pkg.tar"):
        return data
    raise RootBuildError(f"not a pacman package tarball: {name}")


def validate_relative_path(raw, what="path"):
    clean = raw.lstrip("/")
    while clean.startswith("./"):
        clean = clean[2:]
    if not clean or clean in (".", ".."):
        raise RootBuildError(f"unsafe {what}: {raw!r}")
    if clean.startswith("/") or "\x00" in clean:
        raise RootBuildError(f"unsafe {what}: {raw!r}")
    parts = clean.split("/")
    if any(part in ("", ".", "..") for part in parts):
        raise RootBuildError(f"unsafe {what}: {raw!r}")
    return clean


def check_parent_safe(root, rel):
    current = root
    for part in rel.split("/")[:-1]:
        current = current / part
        if current.is_symlink():
            resolved = current.resolve()
            try:
                resolved.relative_to(root.resolve())
            except ValueError:
                raise RootBuildError(f"symlink escapes root while writing: {rel}")


def safe_symlink_target(rel, target, what):
    if not target or "\x00" in target:
        raise RootBuildError(f"unsafe symlink target in {what}: {target!r}")
    if target.startswith("/"):
        if ".." in target.split("/"):
            raise RootBuildError(f"unsafe symlink target in {what}: {target!r}")
        return
    parent = os.path.dirname(rel)
    joined = os.path.normpath(os.path.join(parent, target) if parent else target)
    if joined == ".." or joined.startswith("../") or joined.startswith("/"):
        raise RootBuildError(f"unsafe symlink target in {what}: {target!r}")
    return


def set_owner(path, uid, gid):
    os.lchown(path, uid, gid)


def set_xattr(path, name, value):
    if not hasattr(os, "setxattr"):
        raise OSError("extended attributes are not supported on this host")
    os.setxattr(path, name, value, follow_symlinks=False)


def read_xattrs(path):
    """Return the attributes worth archiving: capabilities and user.*."""
    if not hasattr(os, "listxattr"):
        return {}
    return {
        name: os.getxattr(path, name, follow_symlinks=False)
        for name in os.listxattr(path, follow_symlinks=False)
        if name == "security.capability" or name.startswith("user.")
    }


def read_acls(path):
    """Return the POSIX ACLs of a path as tar pax headers."""
    if not hasattr(os, "listxattr"):
        return {}
    names = os.listxattr(path, follow_symlinks=False)
    acls = {}
    for key, name in posix_acl.PAX_KEYS.items():
        if name in names:
            entries = posix_acl.decode(os.getxattr(path, name, follow_symlinks=False))
            if entries:
                acls[key] = posix_acl.to_text(entries)
    return acls


def member_has_acl(member):
    return any(
        key in posix_acl.PAX_KEYS or key.startswith("SCHILY.acl.")
        or key.split(".xattr.", 1)[-1].startswith("system.posix_acl_")
        for key in member.pax_headers
    )


def member_acls(member, resolve):
    """Decode a tar member's ACLs to {xattr name: value} for the kernel."""
    acls = {
        name: posix_acl.decode(value) for name, value in member_xattrs(member).items()
        if name in posix_acl.PAX_KEYS.values()
    }
    for key, text in member.pax_headers.items():
        if key in posix_acl.PAX_KEYS:
            acls[posix_acl.PAX_KEYS[key]] = posix_acl.parse_text(text, resolve)
        elif key.startswith("SCHILY.acl."):
            raise posix_acl.AclError(f"unsupported ACL type: {key}")
    if acls.get(posix_acl.XATTR_DEFAULT) and not member.isdir():
        raise posix_acl.AclError("default ACL on something that is not a directory")
    if posix_acl.is_minimal(acls.get(posix_acl.XATTR_ACCESS) or []):
        acls.pop(posix_acl.XATTR_ACCESS, None)  # already covered by the mode
    return {name: posix_acl.encode(entries) for name, entries in sorted(acls.items()) if entries}


def account_resolver(root):
    """Look names up in the target's own passwd/group, never in the host's."""
    tables = {}

    def resolve(kind, name):
        if kind not in tables:
            rel = "etc/passwd" if kind == "user" else "etc/group"
            check_parent_safe(root, rel)
            path = root / rel
            text = "" if path.is_symlink() or not path.is_file() else path.read_text(
                encoding="utf-8", errors="surrogateescape")
            tables[kind] = {
                fields[0]: int(fields[2]) for fields in (line.split(":") for line in text.splitlines())
                if len(fields) > 2 and fields[2].isdigit()
            }
        return tables[kind].get(name)

    return resolve


def apply_acls(root, members, privileged):
    """Apply ACLs after extraction, when the accounts they name exist."""
    resolve = account_resolver(root)
    for rel, member in sorted(members.items()):
        try:
            acls = member_acls(member, resolve)
        except posix_acl.AclError as exc:
            raise RootBuildError(f"invalid ACL on {rel}: {exc}")
        if not privileged:
            continue
        check_parent_safe(root, rel)
        for name, value in acls.items():
            set_xattr(root / rel, name, value)


def member_xattrs(member):
    """Decode xattrs from GNU tar/bsdtar pax headers."""
    xattrs = {}
    for key, value in member.pax_headers.items():
        if key.startswith("LIBARCHIVE.xattr."):
            name = urllib.parse.unquote(key[len("LIBARCHIVE.xattr."):])
            try:
                # libarchive omits the base64 padding.
                xattrs.setdefault(name, base64.b64decode(value + "=" * (-len(value) % 4)))
            except ValueError as exc:
                raise RootBuildError(f"invalid xattr {name} on {member.name}: {exc}")
        elif key.startswith("SCHILY.xattr."):
            xattrs[key[len("SCHILY.xattr."):]] = value.encode("utf-8", "surrogateescape")
    return xattrs


def apply_member_metadata(path, member, privileged, epoch=None):
    """Apply owner, mode and capabilities of a tar member, in that order.

    chown clears setuid bits and capabilities, so it has to come first.
    """
    if privileged:
        set_owner(path, member.uid, member.gid)
    if member.issym():
        return
    os.chmod(path, member.mode & 0o7777)
    for name, value in sorted(member_xattrs(member).items()):
        if name == "security.capability":
            if privileged:
                set_xattr(path, name, value)
        elif name.startswith("user."):
            try:
                set_xattr(path, name, value)
            except OSError:
                pass  # informational only; many filesystems reject user.*
    if epoch is not None:
        os.utime(path, (epoch, epoch))


def link_inside_root(root, link_rel, rel, what):
    """Hardlink rel to link_rel without ever following a symlink out of root."""
    check_parent_safe(root, link_rel)
    check_parent_safe(root, rel)
    src, dest = root / link_rel, root / rel
    try:
        mode = src.lstat().st_mode
    except OSError:
        raise RootBuildError(f"{what} hardlink target missing: {link_rel}")
    if not (stat.S_ISREG(mode) or stat.S_ISLNK(mode)):
        raise RootBuildError(f"{what} hardlink target is not a file: {link_rel}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.is_symlink() or dest.exists():
        if dest.is_dir() and not dest.is_symlink():
            raise RootBuildError(f"{what} replaces directory with hardlink: {rel}")
        if os.path.samestat(src.lstat(), dest.lstat()):
            return
        dest.unlink()
    if stat.S_ISLNK(mode):
        os.symlink(os.readlink(src), dest)
    else:
        os.link(src, dest, follow_symlinks=False)


def extract_package_payload(root, package_path, privileged=False):
    try:
        raw = package_tar_bytes(package_path)
        with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as archive:
            members = archive.getmembers()
            directories = []
            acls = {}
            for member in members:
                clean = repo_builder.clean_member_name(member.name).rstrip("/")
                if not clean or clean in METADATA_NAMES:
                    continue
                acls.pop(clean, None)
                if member.isdir():
                    rel = validate_relative_path(clean, "package path")
                    check_parent_safe(root, rel)
                    dest = root / rel
                    if dest.is_symlink():
                        raise RootBuildError(f"package replaces symlink with directory: {rel}")
                    # Like pacman, leave a directory that already exists alone.
                    if not dest.is_dir():
                        dest.mkdir(parents=True)
                        directories.append((dest, member))
                        if member_has_acl(member):
                            acls[rel] = member
                elif member.isfile():
                    rel = validate_relative_path(clean, "package path")
                    check_parent_safe(root, rel)
                    dest = root / rel
                    if dest.is_dir() or dest.is_symlink():
                        raise RootBuildError(f"package replaces directory/symlink with file: {rel}")
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    handle = archive.extractfile(member)
                    assert handle is not None
                    # A new inode: the old file may be hardlinked elsewhere.
                    dest.unlink(missing_ok=True)
                    dest.write_bytes(handle.read())
                    apply_member_metadata(dest, member, privileged)
                    if member_has_acl(member):
                        acls[rel] = member
                elif member.issym():
                    rel = validate_relative_path(clean, "package path")
                    safe_symlink_target(rel, member.linkname, rel)
                    check_parent_safe(root, rel)
                    dest = root / rel
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    if dest.exists() or dest.is_symlink():
                        if dest.is_dir() and not dest.is_symlink():
                            raise RootBuildError(f"package replaces directory with symlink: {rel}")
                        dest.unlink()
                    os.symlink(member.linkname, dest)
                    apply_member_metadata(dest, member, privileged)
                elif member.islnk():
                    rel = validate_relative_path(clean, "package path")
                    link_rel = validate_relative_path(
                        repo_builder.clean_member_name(member.linkname).rstrip("/"), "hardlink target"
                    )
                    link_inside_root(root, link_rel, rel, "package")
                else:
                    raise RootBuildError(f"unsupported tar entry type in package {package_path.name}: {member.name}")
            for dest, member in reversed(directories):
                apply_member_metadata(dest, member, privileged)
            apply_acls(root, acls, privileged)
    except RootBuildError:
        raise
    except (OSError, tarfile.TarError, repo_builder.BuildError) as exc:
        raise RootBuildError(f"failed to extract package {Path(package_path).name}: {exc}")


def install_packages_fixture(root, repo_dir, packages, selected, epoch, privileged=False):
    installed = []
    for name in sorted(selected):
        pkg = packages[name]
        path = repo_dir / pkg["filename"]
        extract_package_payload(root, path, privileged)
        installed.append({
            "name": name,
            "version": pkg["version"],
            "arch": pkg["arch"],
            "sha256": pkg["sha256"],
        })
    return installed


def arch_tool(name, variable):
    override = os.environ.get(variable) if os.geteuid() != 0 else None
    tool = override or name
    if "/" in tool:
        if not os.path.isfile(tool) or not os.access(tool, os.X_OK):
            raise RootBuildError(f"{name} seam not executable: {tool}")
        return tool
    resolved = shutil.which(tool)
    if not resolved:
        raise RootBuildError(
            f"{name} not found: run with --packages-mode fixture or use an Arch container/VM "
            f"(or set {variable} for an unprivileged fixture stub)"
        )
    return resolved


def pacman_tool():
    return arch_tool("pacman", "TOM_ROOT_PACMAN")


def pacman_key_tool():
    return arch_tool("pacman-key", "TOM_ROOT_PACMAN_KEY")


def tom_keyring_dir(repo, override=None):
    """Locate the Tom keyring the builder trusts, never the one being installed."""
    if override:
        candidates = [Path(override)]
    else:
        candidates = [Path(repo) / "packages/tom-keyring", Path("/") / KEYRINGS_REL]
    for directory in candidates:
        if (directory / "tom.gpg").is_file() and (directory / "tom-trusted").is_file():
            return directory
    return None


def release_gpg_agent(gpgdir):
    """Stop the agent pacman-key started and drop its sockets from the root."""
    if not gpgdir.is_dir():
        return
    gpgconf = shutil.which("gpgconf")
    if gpgconf:
        subprocess.run([gpgconf, "--homedir", str(gpgdir), "--kill", "all"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for path in gpgdir.iterdir():
        if stat.S_ISSOCK(path.lstat().st_mode):
            path.unlink(missing_ok=True)


def initialize_keyring(root, conf, keyring_dir):
    """Create and populate the target's own pacman keyring; fail if it is unusable."""
    if keyring_dir is None:
        raise RootBuildError(
            "Tom pacman keyring not found: pass --keyring-dir DIR with tom.gpg and tom-trusted"
        )
    try:
        fingerprints = pacman_keyring.trusted_fingerprints(keyring_dir / "tom-trusted")
    except pacman_keyring.KeyringError as exc:
        raise RootBuildError(str(exc))
    tool = pacman_key_tool()
    gpgdir = root / GNUPG_REL
    check_parent_safe(root, GNUPG_REL)
    gpgdir.mkdir(mode=0o755, exist_ok=True)
    base = [tool, "--config", str(conf), "--gpgdir", str(gpgdir)]
    commands = [
        ("initialize", [*base, "--init"]),
        ("populate tom", [*base, "--populate-from", str(keyring_dir.resolve()), "--populate", "tom"]),
    ]
    # Upstream packages in the mirror are signed by the distribution's keys.
    check_parent_safe(root, f"{KEYRINGS_REL}/tom.gpg")
    base_keyrings = root / KEYRINGS_REL
    upstream = sorted(
        path.stem for path in base_keyrings.glob("archlinux*.gpg") if path.is_file()
    ) if base_keyrings.is_dir() else []
    if upstream:
        commands.append((
            "populate " + " ".join(upstream),
            [*base, "--populate-from", str(base_keyrings), "--populate", *upstream],
        ))
    commands += [
        (f"find trusted key {fingerprint}", [*base, "--list-keys", fingerprint])
        for fingerprint in fingerprints
    ]
    for what, command in commands:
        try:
            proc = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        except OSError as exc:
            raise RootBuildError(f"failed to run pacman-key: {exc}")
        if proc.returncode != 0:
            detail = (proc.stdout or "").strip() or f"exit {proc.returncode}"
            raise RootBuildError(f"pacman-key failed to {what} in the target keyring: {detail}")


def placeholder_keys(path):
    """User IDs of development placeholder keys, or [] when it is a release key."""
    try:
        return pacman_keyring.placeholder_ids(path)
    except (OSError, pacman_keyring.KeyringError):
        return []


def pacman_environment():
    """Untranslated output, and no host paths that do not exist in the target."""
    env = {key: value for key, value in os.environ.items()
           if key not in ("TMPDIR", "LANG", "LANGUAGE") and not key.startswith("LC_")}
    env["LC_ALL"] = "C"
    # A root that is being built is no subvolume of its own to take snapshots of.
    env["SNAP_PAC_SKIP"] = "y"
    return target_chroot.safe_environment(env)


def install_packages_pacman(root, repo_dir, packages, selected, epoch, wanted=None,
                            keyring_dir=None, signed_mirror=False, allow_scriptlet_errors=False, unwanted=()):
    conf_rel = "etc/pacman.d/tom-offline.conf"
    conf = (
        "[options]\n"
        "Architecture = auto\n"
        f"SigLevel = Required {'DatabaseRequired' if signed_mirror else 'DatabaseOptional'}\n"
        "\n"
        "[tom]\n"
        f"Server = file://{repo_dir}\n"
    )
    write_file(root, conf_rel, conf, 0o644, epoch)
    ensure_dir(root / "var/lib/pacman", 0o755, epoch)
    check_parent_safe(root, "var/cache/pacman/pkg/x")
    ensure_dir(root / "var/cache/pacman/pkg", 0o755, epoch)
    # pacman refuses a --hookdir that does not exist.
    check_parent_safe(root, "etc/pacman.d/hooks/x")
    ensure_dir(root / "etc/pacman.d/hooks", 0o755, epoch)
    tool = pacman_tool()
    gpgdir = root / GNUPG_REL
    # pacman does not resolve gpgdir and hookdir below --root: without these the
    # build would trust the host's keys and run the host's hooks.
    args = [
        tool,
        "--root", str(root),
        "--gpgdir", str(gpgdir),
        "--hookdir", str(root / "etc/pacman.d/hooks"),
        "--hookdir", None,
        "--config", str(root / conf_rel),
        "--dbpath", str(root / "var/lib/pacman"),
        "--cachedir", str(root / "var/cache/pacman/pkg"),
        "--noconfirm",
    ]
    install = [
        # Arch does not support partial upgrades: what the base image already has
        # must move to the mirror's versions together with the new packages.
        "--needed", "-Syu",
        *sorted(selected),
    ]
    # Everything was named, so pacman takes it all for chosen by someone. What only
    # came for others has to go with them, for example when a module is removed.
    dependencies = sorted(set(selected) - set(selected if wanted is None else wanted))
    masks = Path(tempfile.mkdtemp(prefix="tom-hooks-"))
    output = ""
    try:
        for hook in MASKED_HOOKS:
            os.symlink("/dev/null", masks / hook)
        args[args.index(None)] = str(masks)
        initialize_keyring(root, root / conf_rel, keyring_dir)
        # Apps of the base root that the user did not choose leave with everything
        # only they needed; -u keeps one that something else needs.
        for step in (install, ["-D", "--asdeps", *dependencies] if dependencies else [], ["-Rnsu", *unwanted]):
            if step[:1] == ["-Rnsu"]:
                present = {entry["name"] for entry in package_set.installed_in_root(root)}
                step = [step[0], *(name for name in unwanted if name in present)]
            if len(step) < 2:
                continue
            # Only an unprivileged fixture stub runs without the target's mounts.
            command = [*args, *step]
            if os.geteuid() == 0:
                command = target_chroot.namespace_command(root, command)
            proc = subprocess.run(
                command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, errors="replace", env=pacman_environment(),
            )
            output += proc.stdout or ""
            if proc.returncode != 0:
                break
    except (OSError, target_chroot.ChrootError) as exc:
        raise RootBuildError(f"failed to run pacman: {exc}")
    finally:
        release_gpg_agent(gpgdir)
        shutil.rmtree(masks, ignore_errors=True)
    output = output.strip()
    if proc.returncode != 0:
        raise RootBuildError(f"pacman failed to install packages: {output or 'exit ' + str(proc.returncode)}")
    # pacman exits 0 when a scriptlet or hook fails and only prints an error.
    errors = [line for line in output.splitlines() if line.startswith("error: ")]
    if errors:
        message = f"{len(errors)} package scriptlet or hook error(s):\n{output}"
        if not allow_scriptlet_errors:
            raise RootBuildError(f"{message}\n(use --allow-scriptlet-errors to keep the root anyway)")
        print(f"warning: {message}", file=sys.stderr)
    # Copies of the mirror's packages would only make every root larger.
    for path in (root / "var/cache/pacman/pkg").iterdir():
        if path.is_file() or path.is_symlink():
            path.unlink()
    # The mirror is gone at the first boot: its database would make packages look
    # available that no configured repository offers.
    remove_path(root, "var/lib/pacman/sync")
    installed = []
    for name in sorted(selected):
        pkg = packages[name]
        installed.append({
            "name": name,
            "version": pkg["version"],
            "arch": pkg["arch"],
            "sha256": pkg["sha256"],
        })
    return installed


# --------------------------------------------------------------------------
# Base root creation / extraction
# --------------------------------------------------------------------------

def create_fixture_base(root, arch, epoch):
    for rel, mode in (
        ("etc", 0o755), ("etc/pacman.d", 0o755), ("etc/skel", 0o755),
        ("etc/skel/.config", 0o755), ("etc/systemd/system", 0o755),
        ("etc/tom", 0o755), ("etc/mkinitcpio.conf.d", 0o755),
        ("etc/mkinitcpio.d", 0o755), ("etc/kernel", 0o755),
        ("home", 0o755), ("root", 0o700), ("tmp", 0o1777),
        ("var/lib/pacman/local", 0o755), ("var/lib/tom", 0o755),
        ("var/cache/pacman/pkg", 0o755), ("usr/bin", 0o755),
        ("usr/lib/modules", 0o755), ("usr/share/zoneinfo", 0o755),
        ("usr/share/tom", 0o755), ("boot", 0o755), ("proc", 0o755),
        ("sys", 0o755), ("dev", 0o755), ("run", 0o755),
    ):
        ensure_dir(root / rel, mode, epoch)

    write_file(
        root, "etc/os-release",
        'NAME="Arch Linux"\n'
        'PRETTY_NAME="Arch Linux"\n'
        "ID=arch\n"
        "BUILD_ID=rolling\n"
        "ANSI_COLOR=\"38;2;23;147;209\"\n"
        "HOME_URL=\"https://archlinux.org/\"\n"
        "DOCUMENTATION_URL=\"https://wiki.archlinux.org/\"\n"
        "SUPPORT_URL=\"https://bbs.archlinux.org/\"\n"
        "BUG_REPORT_URL=\"https://gitlab.archlinux.org/groups/archlinux/-/issues\"\n"
        "LOGO=archlinux-logo\n",
        0o644, epoch,
    )
    write_file(root, "usr/lib/os-release", (root / "etc/os-release").read_text(), 0o644, epoch)
    write_file(
        root, "etc/passwd",
        "root:x:0:0:root:/root:/bin/bash\n"
        "nobody:x:65534:65534:Nobody:/:/usr/bin/nologin\n",
        0o644, epoch,
    )
    write_file(
        root, "etc/group",
        "root:x:0:\n"
        "wheel:x:998:\n"
        "audio:x:995:\n"
        "video:x:994:\n"
        "storage:x:993:\n"
        "input:x:992:\n"
        "render:x:991:\n"
        "network:x:990:\n"
        "users:x:100:\n"
        "nobody:x:65534:\n",
        0o644, epoch,
    )
    write_file(root, "etc/shadow", "root:!:19000:0:99999:7:::\nnobody:!:19000:0:99999:7:::\n", 0o600, epoch)
    write_file(root, "etc/gshadow", "root:!::\nnobody:!::\n", 0o600, epoch)
    write_file(root, "etc/shells", "/bin/bash\n/usr/bin/bash\n", 0o644, epoch)
    write_file(root, "etc/pacman.conf", "[options]\nArchitecture = auto\n", 0o644, epoch)
    write_file(
        root, "etc/mkinitcpio.conf",
        '# Base fixture config; Tom overrides hooks in mkinitcpio.conf.d/tom.conf.\n'
        'HOOKS=(base udev autodetect microcode modconf kms keyboard keymap consolefont block filesystems fsck)\n',
        0o644, epoch,
    )
    write_file(root, "etc/hostname", "tom\n", 0o644, epoch)
    write_file(
        root, "etc/hosts",
        "127.0.0.1 localhost\n"
        "::1 localhost\n",
        0o644, epoch,
    )
    write_file(root, "etc/skel/.bashrc", "# Tom skel bashrc\nexport EDITOR=nano\n", 0o644, epoch)
    write_file(root, "etc/skel/.bash_profile", "[[ -f ~/.bashrc ]] && . ~/.bashrc\n", 0o644, epoch)
    write_file(root, "etc/skel/.profile", "[[ -f ~/.bash_profile ]] && . ~/.bash_profile\n", 0o644, epoch)
    write_file(root, "usr/share/zoneinfo/UTC", "UTC\n", 0o644, epoch)
    write_file(
        root, f"usr/lib/modules/{FIXTURE_KVER}/pkgbase", FIXTURE_PKGBASE + "\n", 0o644, epoch
    )
    write_file(
        root, f"usr/lib/modules/{FIXTURE_KVER}/vmlinuz",
        f"fixture kernel {arch} {FIXTURE_PKGBASE} {FIXTURE_KVER}\n", 0o644, epoch,
    )
    write_file(
        root, f"boot/vmlinuz-{FIXTURE_PKGBASE}",
        f"fixture kernel {arch} {FIXTURE_PKGBASE} {FIXTURE_KVER}\n", 0o644, epoch,
    )
    write_file(root, f"boot/initramfs-{FIXTURE_PKGBASE}.img", b"fixture-initramfs\n", 0o644, epoch)
    # Essential top-level compatibility symlinks.
    (root / "bin").mkdir(exist_ok=True)
    if not (root / "bin").is_symlink():
        try:
            (root / "bin").rmdir()
            os.symlink("usr/bin", root / "bin")
        except OSError:
            pass


def extract_base_tar(root, tar_path, epoch, privileged=False):
    tar_path = Path(tar_path)
    if not tar_path.is_file():
        raise RootBuildError(f"base tarball not found: {tar_path}")
    try:
        with tarfile.open(tar_path, "r:*") as archive:
            members = archive.getmembers()
            prefixes = {match.group(0) for match in map(
                package_set.BOOTSTRAP_RE.match, (member.name for member in members)) if match}
            if len(prefixes) > 1:
                raise RootBuildError("base tarball holds more than one root")
            prefix = prefixes.pop() if prefixes else ""
            validated = []
            for member in members:
                name = member.name
                if prefix:
                    # Only the root itself; the notes next to it are not part of it.
                    if not name.startswith(prefix):
                        continue
                    name = name[len(prefix):]
                    if member.islnk():
                        if not member.linkname.startswith(prefix):
                            raise RootBuildError(f"hardlink leaves the base root: {member.name}")
                        member.linkname = member.linkname[len(prefix):]
                if name in (".", "./", ""):
                    continue
                style = name[2:] if name.startswith("./") else name
                if member.isdir():
                    style = style.rstrip("/")
                if style.startswith("/") or name.startswith("/"):
                    raise RootBuildError(f"unsafe absolute path in base tarball: {name!r}")
                rel = validate_relative_path(style, "base tarball path")
                if member.isdir():
                    validated.append(("dir", rel, member))
                elif member.isfile():
                    validated.append(("file", rel, member))
                elif member.issym():
                    safe_symlink_target(rel, member.linkname, rel)
                    validated.append(("sym", rel, member))
                elif member.islnk():
                    link_rel = validate_relative_path(
                        (member.linkname[2:] if member.linkname.startswith("./") else member.linkname).lstrip("/"),
                        "base tarball hardlink target",
                    )
                    validated.append(("lnk", rel, member, link_rel))
                else:
                    raise RootBuildError(f"unsupported tar entry in base tarball: {name}")
            hardlinks = []
            acls = {}
            for item in validated:
                kind, rel, member = item[0], item[1], item[2]
                check_parent_safe(root, rel)
                acls.pop(rel, None)
                if kind in ("dir", "file") and member_has_acl(member):
                    acls[rel] = member
                dest = root / rel
                if kind == "dir":
                    if dest.is_symlink():
                        raise RootBuildError(f"base tarball replaces symlink with directory: {rel}")
                    dest.mkdir(parents=True, exist_ok=True)
                elif kind == "file":
                    if dest.is_dir() or dest.is_symlink():
                        raise RootBuildError(f"base tarball replaces directory/symlink with file: {rel}")
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    handle = archive.extractfile(member)
                    assert handle is not None
                    with open(dest, "wb") as out:
                        shutil.copyfileobj(handle, out)
                    apply_member_metadata(dest, member, privileged, epoch)
                elif kind == "sym":
                    if dest.is_dir() or dest.is_symlink():
                        if dest.is_dir() and not dest.is_symlink():
                            raise RootBuildError(f"base tarball replaces directory with symlink: {rel}")
                        dest.unlink()
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    os.symlink(member.linkname, dest)
                    apply_member_metadata(dest, member, privileged)
                elif kind == "lnk":
                    hardlinks.append(item)
            for _kind, rel, _member, link_rel in hardlinks:
                link_inside_root(root, link_rel, rel, "base tarball")
            # Directory metadata last, deepest first, so that restrictive modes
            # do not block extraction. A later entry may have replaced a
            # directory, and chmod/chown would follow it out of the root.
            directories = [(item[1], item[2]) for item in validated if item[0] == "dir"]
            for rel, member in sorted(directories, key=lambda d: d[0].count("/"), reverse=True):
                check_parent_safe(root, rel)
                if (root / rel).is_symlink():
                    raise RootBuildError(f"base tarball replaces directory with symlink: {rel}")
                apply_member_metadata(root / rel, member, privileged, epoch)
            apply_acls(root, acls, privileged)
    except RootBuildError:
        raise
    except (OSError, tarfile.TarError) as exc:
        raise RootBuildError(f"cannot extract base tarball {tar_path.name}: {exc}")
    # The staging tree must be writable by the builder after extraction.
    for rel in WRITABLE_DIRS:
        check_parent_safe(root, rel)
        path = root / rel
        if path.is_symlink():
            raise RootBuildError(f"base tarball uses a symlink for a system directory: {rel}")
        if not path.is_dir():
            path.mkdir(parents=True)
            os.chmod(path, 0o700 if rel == "root" else 0o755)
        elif not privileged:
            os.chmod(path, stat.S_IMODE(path.stat().st_mode) | 0o700)


# --------------------------------------------------------------------------
# User / config / services / provisioning
# --------------------------------------------------------------------------

def read_lines(path):
    if not path.is_file():
        return []
    return path.read_text(encoding="utf-8").splitlines()


def write_lines(root, rel, lines, mode, epoch):
    write_file(root, rel, "\n".join(lines) + ("\n" if lines else ""), mode, epoch)


def remove_path(root, rel):
    """Delete one file, symlink or tree inside the root without following links."""
    check_parent_safe(root, rel)
    path = root / rel
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    else:
        path.unlink(missing_ok=True)


def previous_image_user(root):
    """Login user of a root that tom-root-build already produced, if it is one."""
    marker = root / "etc/tom/image-build.json"
    if marker.is_symlink() or not marker.is_file():
        return ()
    try:
        user = json.loads(marker.read_text(encoding="utf-8")).get("user")
    except (OSError, ValueError, AttributeError) as exc:
        raise RootBuildError(f"cannot read the Tom image marker in the base root: {exc}")
    if not isinstance(user, str) or not USER_RE.match(user) or user in ("root", "nobody"):
        raise RootBuildError(f"invalid user in the Tom image marker of the base root: {user!r}")
    return (user,)


def sanitize_accounts(root, epoch):
    """Drop the published credentials of a stock base image.

    Arch Linux ARM ships root/root and alarm/alarm. The stock account goes
    away entirely and every remaining password is locked; the login user is
    created afterwards with the hash given to the builder. A prebuilt Tom root
    loses the user it was built with in the same way.
    """
    dropped = STOCK_ACCOUNTS + previous_image_user(root)
    passwd = []
    for line in read_lines(root / "etc/passwd"):
        parts = line.split(":")
        if parts[0] in dropped:
            continue
        if len(parts) > 1 and parts[1] not in ("x", "*", "!"):
            parts[1] = "x"  # an empty or inline password bypasses shadow
        passwd.append(":".join(parts))
    if passwd:
        write_lines(root, "etc/passwd", passwd, 0o644, epoch)

    shadow = []
    for line in read_lines(root / "etc/shadow"):
        parts = line.split(":")
        if parts[0] in dropped:
            continue
        if len(parts) > 1 and not parts[1].startswith(("!", "*")):
            parts[1] = "!"
        shadow.append(":".join(parts))
    known = {line.split(":")[0] for line in shadow}
    shadow += [
        f"{name}:!:19000::::::" for name in (line.split(":")[0] for line in passwd)
        if name == "root" and name not in known
    ]
    if shadow:
        write_lines(root, "etc/shadow", shadow, 0o600, epoch)

    # Group files list members in their last field; gshadow also has admins.
    for rel, member_fields, mode in (
        ("etc/group", (3,), 0o644), ("etc/gshadow", (2, 3), 0o600),
    ):
        if not (root / rel).is_file():
            continue
        lines = []
        for line in read_lines(root / rel):
            parts = line.split(":")
            if parts[0] in dropped:
                continue
            for index in member_fields:
                if index < len(parts):
                    parts[index] = ",".join(
                        name for name in parts[index].split(",") if name not in dropped
                    )
            lines.append(":".join(parts))
        write_lines(root, rel, lines, mode, epoch)
    for rel in ("etc/subuid", "etc/subgid"):
        if (root / rel).is_file():
            kept = [l for l in read_lines(root / rel) if l.split(":")[0] not in dropped]
            write_lines(root, rel, kept, 0o644, epoch)
    # Backups written by shadow-utils still hold the published hashes.
    for name in ("passwd", "shadow", "group", "gshadow"):
        remove_path(root, f"etc/{name}-")
    for name in dropped:
        remove_path(root, f"home/{name}")
        remove_path(root, f"var/spool/mail/{name}")
    remove_path(root, "root/.ssh/authorized_keys")


def reset_identity(root, epoch):
    """Remove per-machine identity so that every install generates its own.

    An empty machine-id is filled in at boot without triggering systemd's
    interactive first-boot setup; sshd generates missing host keys itself.
    """
    remove_path(root, "etc/machine-id")
    write_file(root, "etc/machine-id", "", 0o444, epoch)
    for rel in ("var/lib/dbus/machine-id", "var/lib/systemd/random-seed",
                "var/lib/systemd/credential.secret"):
        remove_path(root, rel)
    ssh_dir = root / "etc/ssh"
    check_parent_safe(root, "etc/ssh/ssh_host_key")
    if ssh_dir.is_dir():
        for path in sorted(ssh_dir.glob("ssh_host_*")):
            remove_path(root, f"etc/ssh/{path.name}")


def ensure_group(root, group, epoch, gid_hint=None):
    path = root / "etc/group"
    lines = read_lines(path)
    for index, line in enumerate(lines):
        parts = line.split(":")
        if parts[0] == group:
            return int(parts[2])
    used_gids = set()
    for line in lines:
        parts = line.split(":")
        if len(parts) >= 3 and parts[2].isdigit():
            used_gids.add(int(parts[2]))
    gid = gid_hint if gid_hint is not None else FALLBACK_GIDS.get(group)
    if gid is None or gid in used_gids:
        gid = 1000
        while gid in used_gids:
            gid += 1
    lines.append(f"{group}:x:{gid}:")
    write_lines(root, "etc/group", lines, 0o644, epoch)
    return gid


def copy_skel(skel_dir, home_dir, uid, gid, chown_enabled, epoch):
    home_dir.mkdir(parents=True, exist_ok=True)
    if chown_enabled:
        os.chown(home_dir, uid, gid)
    os.chmod(home_dir, 0o755)
    if not skel_dir.is_dir():
        return
    for dirpath, dirnames, filenames in os.walk(skel_dir):
        dirnames.sort()
        filenames.sort()
        rel_dir = Path(dirpath).relative_to(skel_dir)
        dest_dir = home_dir / rel_dir
        if dest_dir.is_symlink():
            raise RootBuildError(f"home directory contains a symlink where skel has a directory: {dest_dir.name}")
        dest_dir.mkdir(parents=True, exist_ok=True)
        if chown_enabled:
            os.chown(dest_dir, uid, gid)
        for filename in filenames:
            src = Path(dirpath) / filename
            dest = dest_dir / filename
            if dest.exists() or dest.is_symlink():
                continue
            if src.is_symlink():
                os.symlink(os.readlink(src), dest)
            else:
                shutil.copy2(src, dest)
                if epoch is not None:
                    os.utime(dest, (epoch, epoch))
            if chown_enabled:
                os.lchown(dest, uid, gid)


def login_shell(root, epoch, wanted):
    """The shell of a new user: the chosen one, or bash in a system without it.
    Programs such as chsh and pam_shells accept only what /etc/shells lists."""
    if wanted == FALLBACK_SHELL or not (root / wanted.lstrip("/")).is_file():
        return FALLBACK_SHELL
    shells = read_lines(root / "etc/shells")
    if wanted not in shells:
        write_lines(root, "etc/shells", [*shells, wanted], 0o644, epoch)
    return wanted


def configure_choices(root, repo, chosen, epoch):
    """Make the choices of the installer the defaults of the system and of every
    new user. Settings changes them later, in the user's own files."""
    table = install_choices.load(repo)
    for rel, text in install_choices.files(table, chosen).items():
        if text is None:
            remove_path(root, rel)
        else:
            if rel == f"{install_choices.SKEL}/.config/tom/keyboard.conf":
                path = root / rel
                existing = path.read_text(encoding="utf-8") if path.is_file() and not path.is_symlink() else ""
                text = install_choices.keyboard_conf(table, chosen, existing)
            write_file(root, rel, text, 0o644, epoch)
    for shell, name in install_choices.SHELL_RC.items():
        rel = f"{install_choices.SKEL}/{name}"
        check_parent_safe(root, rel)
        path = root / rel
        old = path.read_text(encoding="utf-8") if path.is_file() and not path.is_symlink() else ""
        lines = install_choices.shell_lines(table, chosen) if shell == chosen["shell"] else []
        new = install_choices.shell_rc(old, lines)
        if new != old:
            write_file(root, rel, new, 0o644, epoch)


def create_user(root, user, full_name, password_hash, groups, epoch, chown_enabled, shell=FALLBACK_SHELL):
    passwd_path = root / "etc/passwd"
    group_path = root / "etc/group"
    shadow_path = root / "etc/shadow"
    passwd = read_lines(passwd_path)
    uid = None
    gid = None
    exists = False
    for line in passwd:
        parts = line.split(":")
        if len(parts) >= 4 and parts[0] == user:
            exists = True
            uid = int(parts[2])
            gid = int(parts[3])
            break
    if not exists:
        used_uids = set()
        for line in passwd:
            parts = line.split(":")
            if len(parts) >= 3 and parts[2].isdigit():
                used_uids.add(int(parts[2]))
        uid = 1000
        while uid in used_uids:
            uid += 1
        gid = ensure_group(root, user, epoch, gid_hint=uid)
        gecos = full_name.replace(":", "").replace("\n", "").strip() or user
        passwd.append(f"{user}:x:{uid}:{gid}:{gecos}:/home/{user}:{login_shell(root, epoch, shell)}")
        write_lines(root, "etc/passwd", passwd, 0o644, epoch)
    else:
        if gid is None:
            gid = ensure_group(root, user, epoch, gid_hint=uid)
    # The requested hash always wins over an entry from the base image.
    shadow = [line for line in read_lines(shadow_path) if line.split(":")[0] != user]
    shadow.append(f"{user}:{password_hash}:19000:0:99999:7:::")
    write_lines(root, "etc/shadow", shadow, 0o600, epoch)
    # supplementary groups
    for group in groups:
        if not group:
            continue
        ensure_group(root, group, epoch)
        lines = read_lines(group_path)
        for index, line in enumerate(lines):
            parts = line.split(":")
            if parts[0] != group:
                continue
            members = [m for m in (parts[3].split(",") if len(parts) > 3 and parts[3] else []) if m]
            if user not in members:
                members.append(user)
                while len(parts) < 4:
                    parts.append("")
                parts[3] = ",".join(members)
                lines[index] = ":".join(parts)
                write_lines(root, "etc/group", lines, 0o644, epoch)
            break
    # Keep /etc/gshadow in step with /etc/group, including the user's own group
    # and every supplementary group. A missing gshadow entry makes grpck and
    # shadow.service fail on a fresh install.
    gshadow_path = root / "etc/gshadow"
    gshadow = read_lines(gshadow_path)
    by_name = {}
    for line in gshadow:
        name = line.split(":", 1)[0]
        if name:
            by_name[name] = line
    for line in read_lines(group_path):
        parts = line.split(":")
        if not parts or not parts[0]:
            continue
        name = parts[0]
        members = parts[3] if len(parts) > 3 else ""
        if name in by_name:
            fields = by_name[name].split(":")
            while len(fields) < 4:
                fields.append("")
            fields[3] = members
            by_name[name] = ":".join(fields[:4])
        else:
            by_name[name] = f"{name}:!::{members}"
    order = [line.split(":", 1)[0] for line in read_lines(group_path) if line.split(":", 1)[0]]
    ordered = [by_name.pop(name) for name in order if name in by_name]
    ordered += [by_name[name] for name in sorted(by_name)]
    write_lines(root, "etc/gshadow", ordered, 0o600, epoch)
    home = root / "home" / user
    check_parent_safe(root, f"home/{user}/.profile")
    check_parent_safe(root, "etc/skel/.profile")
    if home.is_symlink():
        raise RootBuildError(f"home directory must not be a symlink: home/{user}")
    write_file(root, SUDOERS_REL, SUDOERS, 0o440, epoch)
    copy_skel(root / "etc/skel", home, uid, gid, chown_enabled, epoch)
    # A ready workspace folder for a new user, like the dotfiles-era default.
    developer = home / "Developer"
    developer.mkdir(parents=True, exist_ok=True)
    if chown_enabled:
        os.chown(developer, uid, gid)
    os.chmod(developer, 0o755)
    if epoch is not None:
        os.utime(developer, (epoch, epoch))
    return uid, gid


def check_xkb(layout, variant):
    """Explicit layouts for the desktop, or empty ones to follow the keymap."""
    if variant and not layout:
        raise RootBuildError("--xkb-variant needs --xkb-layout")
    if layout:
        validate_plain(layout, XKB_LAYOUT_RE, "XKB layout")
    if variant:
        validate_plain(variant, XKB_VARIANT_RE, "XKB variant")
        if variant.count(",") > layout.count(","):
            raise RootBuildError("more XKB variants than layouts")


def xkb_for_keymap(root, keymap):
    """The desktop's (layout, variant) for a console keymap, from systemd's table
    of both, or None. localectl uses the same table."""
    if keymap == "us":
        return "us", ""
    path = root / KBD_MODEL_MAP_REL
    if not path.is_file():
        return None
    for line in path.read_text(encoding="utf-8").splitlines():
        # console keymap, layout, model, variant, options; "-" is empty.
        fields = line.split()
        if len(fields) < 4 or fields[0] != keymap:
            continue
        layout, variant = fields[1], "" if fields[3] == "-" else fields[3]
        if XKB_LAYOUT_RE.match(layout) and XKB_VARIANT_RE.match(variant):
            return layout, variant
    return None


def configure_keyboard(root, args, epoch):
    """KEYMAP is for the console and the disk passphrase; the desktop reads the
    XKB settings from the same file (config/hypr/input.lua)."""
    xkb = (args.xkb_layout, args.xkb_variant or "") if args.xkb_layout else xkb_for_keymap(root, args.keymap)
    lines = [f"KEYMAP={args.keymap}"]
    if xkb is None:
        print(f"warning: no desktop keyboard layout is known for the keymap {args.keymap}, so the desktop "
              "uses English (US); choose one with --xkb-layout", file=sys.stderr)
    else:
        lines.append(f"XKBLAYOUT={xkb[0]}")
        if xkb[1].strip(","):
            lines.append(f"XKBVARIANT={xkb[1]}")
    write_lines(root, "etc/vconsole.conf", lines, 0o644, epoch)


def language_locale(repo, language):
    """The glibc locale of a display language key."""
    language = str(language or "en")
    if "." in language and LOCALE_RE.match(language):
        return language
    path = Path(repo) / LANGUAGES_REL
    try:
        options = json.loads(path.read_text(encoding="utf-8"))["options"]
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise RootBuildError(f"cannot read languages from {path}: {exc}")
    for item in options:
        if item.get("id") == language and item.get("locale"):
            return item["locale"]
    raise RootBuildError(f"unknown language: {language}")


def region_for(repo, value):
    """(key, record) of a region by key, locale or country code, or None."""
    value = str(value or "")
    path = Path(repo) / REGIONS_REL
    try:
        regions = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise RootBuildError(f"cannot read regions from {path}: {exc}")
    for key, entry in regions.items():
        if value in (key, entry.get("locale"), entry.get("region")):
            return key, entry
    return None


def locale_conf_text(locale):
    lines = [f"LANG={locale}", *(f"{name}={locale}" for name in LOCALE_FORMATS)]
    return "\n".join(lines) + "\n"


def configure_system(root, args, epoch, repo=None):
    repo = Path(repo) if repo is not None else repo_root()
    write_file(root, "etc/hostname", args.hostname + "\n", 0o644, epoch)
    write_file(
        root, "etc/hosts",
        "127.0.0.1 localhost\n"
        "::1 localhost\n"
        f"127.0.1.1 {args.hostname}\n",
        0o644, epoch,
    )
    tz_path = root / "usr/share/zoneinfo" / args.timezone
    if not tz_path.is_file():
        raise RootBuildError(f"timezone not found in root: {args.timezone}")
    write_symlink(root / "etc/localtime", f"/usr/share/zoneinfo/{args.timezone}")
    # Language controls the UI and every locale format; region only selects
    # metadata such as the time zone and is never written as LANG or LC_TIME.
    write_file(root, "etc/locale.conf", locale_conf_text(language_locale(repo, getattr(args, "language", "en"))), 0o644, epoch)
    configure_keyboard(root, args, epoch)
    write_file(root, FAILLOCK_REL, FAILLOCK, 0o644, epoch)
    if PLATFORM_ARCH[args.platform] == "x86_64":
        enable_arch_mirror(root, epoch)
    configure_release_repo(root, epoch)


def input_profile_text(layout, extra=()):
    """Fcitx profile for a new user: the keyboard stays the default."""
    default_im = f"keyboard-{layout}"
    text = (f"[Groups/0]\nName=Default\nDefault Layout={layout}\nDefaultIM={default_im}\n\n"
            f"[Groups/0/Items/0]\nName=keyboard-{layout}\nLayout=\n")
    for index, name in enumerate(extra, start=1):
        engine = "us" if layout != "us" else ""
        text += f"\n[Groups/0/Items/{index}]\nName={name}\nLayout={engine}\n"
    return text + "\n[GroupOrder]\n0=Default\n"


def configure_input_methods(root, repo, args, epoch):
    """Seed Fcitx so Vietnam's region adds Telex next to English (US)."""
    repo = Path(repo)
    keymap = getattr(args, "keymap", "us")
    xkb_layout = getattr(args, "xkb_layout", "")
    xkb_variant = getattr(args, "xkb_variant", "")
    xkb = (xkb_layout, xkb_variant or "") if xkb_layout else xkb_for_keymap(root, keymap)
    layout = "us"
    if xkb:
        candidate = xkb[0].split(",")[0]
        variant = xkb[1].split(",")[0]
        try:
            non_latin = set(json.loads((repo / "config/i18n/keyboards.json").read_text(encoding="utf-8")).get("non_latin_layouts", []))
        except (OSError, ValueError, TypeError):
            non_latin = set()
        if candidate and candidate not in non_latin and re.fullmatch(r"[A-Za-z0-9_-]+", candidate + variant):
            layout = candidate + (f"-{variant}" if variant else "")
    region = region_for(repo, getattr(args, "locale", "en_US.UTF-8"))
    extra = ("unikey",) if region and region[1].get("region") == "VN" else ()
    profile = root / "etc/skel/.config/fcitx5/profile"
    existing = profile.read_text(encoding="utf-8") if profile.is_file() and not profile.is_symlink() else ""
    if not existing.strip():
        write_file(root, "etc/skel/.config/fcitx5/profile", input_profile_text(layout, extra), 0o644, epoch)
    elif extra and "Name=unikey" not in existing:
        indices = [int(m.group(1)) for line in existing.splitlines()
                   if (m := re.fullmatch(r"\[Groups/0/Items/(\d+)\]", line.strip()))]
        index = max(indices, default=-1) + 1
        block = f"\n[Groups/0/Items/{index}]\nName=unikey\nLayout={'us' if layout != 'us' else ''}\n"
        anchor = re.search(r"(?m)^\[GroupOrder\]\s*$", existing)
        updated = existing[:anchor.start()] + block + "\n" + existing[anchor.start():] if anchor else existing.rstrip() + "\n" + block
        write_file(root, "etc/skel/.config/fcitx5/profile", updated, 0o644, epoch)

def configure_region_conf(root, repo, args, epoch):
    """Record non-default region and timezone choices for the first user."""
    repo = Path(repo)
    path = root / "etc/skel/.config/tom/language.conf"
    existing = path.read_text(encoding="utf-8") if path.is_file() and not path.is_symlink() else ""
    lines = existing.splitlines()
    wanted = {}
    locale = getattr(args, "locale", "en_US.UTF-8")
    if locale != "en_US.UTF-8":
        wanted["region"] = locale
    if getattr(args, "timezone", "UTC") != "UTC":
        wanted["timezone"] = args.timezone
    if not wanted:
        return
    result, seen = [], set()
    for line in lines:
        match = re.match(r"^\s*([A-Za-z0-9_.-]+)\s*=", line)
        key = match.group(1) if match else None
        if key in wanted:
            if key in seen:
                continue
            seen.add(key)
            result.append(f"{key} = {wanted[key]}")
        elif key == "locale" and "region" in wanted:
            # The old name for the region line; keep region as the single key.
            continue
        else:
            result.append(line)
    for key, value in wanted.items():
        if key not in seen:
            result.append(f"{key} = {value}")
    write_file(root, "etc/skel/.config/tom/language.conf", "\n".join(result) + "\n", 0o644, epoch)


def configure_release_repo(root, epoch):
    """Add the signed [tom] release repository for self-updates.

    The base URL comes from the release build environment so an offline test
    build stays unchanged; the channel is selected later by `tom update channel`.
    """
    base = os.environ.get("TOM_RELEASE_BASE_URL", "").strip().rstrip("/")
    if not base:
        return
    channel = os.environ.get("TOM_RELEASE_CHANNEL", "stable").strip() or "stable"
    if channel not in ("stable", "edge", "dev"):
        raise RootBuildError(f"TOM_RELEASE_CHANNEL must be stable, edge or dev, not {channel!r}")
    if not re.match(r"^https?://[^\s\"']+$", base):
        raise RootBuildError(f"TOM_RELEASE_BASE_URL must be an http(s) URL without spaces or quotes: {base!r}")
    check_parent_safe(root, "etc/pacman.d/tom.conf")
    write_file(
        root,
        "etc/pacman.d/tom.conf",
        "# Generated by tom-root-build: the Tom package repository.\n"
        "# Change the channel with `tom update channel stable|edge|dev` (as root).\n"
        "[tom]\n"
        "SigLevel = Required DatabaseOptional\n"
        f"Server = {base}/{channel}/$arch\n",
        0o644,
        epoch,
    )
    pacman_conf = root / "etc/pacman.conf"
    if not pacman_conf.is_file():
        raise RootBuildError("root has no /etc/pacman.conf to include the Tom repository")
    check_parent_safe(root, "etc/pacman.conf")
    lines = read_lines(pacman_conf)
    include = "Include = /etc/pacman.d/tom.conf"
    if include not in (line.strip() for line in lines):
        lines = [*lines, "", include, ""]
        write_lines(root, "etc/pacman.conf", lines, 0o644, epoch)


def enable_arch_mirror(root, epoch):
    """The Arch base image lists its mirrors as comments: without a server the
    installed system could neither update nor install anything."""
    if not (root / ARCH_MIRRORLIST_REL).is_file():
        return
    lines = read_lines(root / ARCH_MIRRORLIST_REL)
    if not any(line.strip().startswith("Server") for line in lines):
        write_lines(root, ARCH_MIRRORLIST_REL, [
            "# Enabled by tom-root-build: Arch's own mirrors, which choose a server nearby.",
            *(f"Server = {url}" for url in ARCH_MIRRORS), "", *lines], 0o644, epoch)


def read_password_hash(args):
    path_value = args.password_hash_file
    if path_value:
        path = Path(path_value)
        if not path.is_file():
            raise RootBuildError(f"password hash file not found: {path}")
        value = path.read_text(encoding="utf-8").strip("\n")
    else:
        value = ""
    if value == "":
        return "!"
    if ":" in value or "\n" in value or "\r" in value:
        raise RootBuildError("password hash must be a single shadow field without ':' or newlines")
    if not (value.startswith("$") or value.startswith("!") or value.startswith("*")):
        raise RootBuildError(
            "password hash must be a crypt hash starting with '$' or locked '!'/'*'; "
            "plaintext passwords are never accepted"
        )
    return value


def configure_provisioning(root, args, repo, arch, epoch):
    leaves_path = repo / "install/hardware/leaves.list"
    leaves = []
    if args.image_profile == "desktop":
        if not leaves_path.is_file():
            raise RootBuildError(f"hardware leaves list not found: {leaves_path}")
        for raw in leaves_path.read_text(encoding="utf-8").splitlines():
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            if line.startswith("/") or ".." in line:
                raise RootBuildError(f"invalid hardware leaf in leaves.list: {line}")
            leaves.append(f"install/hardware/{line}")
    target = f"format=1\nplatform={args.platform}\nprofile={args.image_profile}\n"
    write_file(root, "var/lib/tom/image/target", target, 0o644, epoch)
    os.chmod(root / "var/lib/tom/image", 0o755)
    write_file(root, "var/lib/tom/image/deferred-steps", "\n".join(leaves) + ("\n" if leaves else ""), 0o644, epoch)
    unit_src = repo / "install/provisioning/tom-provision-hardware.service"
    if not unit_src.is_file():
        raise RootBuildError(f"provisioning unit not found: {unit_src}")
    write_file(
        root, "etc/systemd/system/tom-provision-hardware.service",
        unit_src.read_text(encoding="utf-8"), 0o644, epoch,
    )
    return leaves


def disable_remote_login(root, epoch):
    """Keep sshd installed but off, whatever the base image enabled."""
    units = root / "etc/systemd/system"
    if units.is_dir():
        check_parent_safe(root, "etc/systemd/system/x")
        for directory in [units, *sorted(units.glob("*.wants")), *sorted(units.glob("*.requires"))]:
            for unit in REMOTE_LOGIN_UNITS:
                path = directory / unit
                if path.is_symlink() and not directory.is_symlink():
                    path.unlink()
    write_file(
        root, REMOTE_LOGIN_PRESET_REL,
        "# Generated by tom-root-build: no remote login unless it is enabled by hand.\n"
        + "".join(f"disable {unit}\n" for unit in REMOTE_LOGIN_UNITS), 0o644, epoch)
    check_parent_safe(root, SSH_GENERATOR_REL)
    ensure_dir((root / SSH_GENERATOR_REL).parent, 0o755, epoch)
    write_symlink(root / SSH_GENERATOR_REL, "/dev/null", epoch)


def set_shell_value(lines, key, value):
    """The lines of a KEY=value file with the key set, in its place if it is there."""
    setting = f"{key}={value}"
    result = [setting if line.startswith(f"{key}=") else line for line in lines]
    return result if setting in result else [*result, setting]


def configure_firewall(root, epoch):
    """Nothing comes in unasked, everything goes out. mDNS, DHCP and ping work
    with ufw's own rules."""
    if not (root / UFW_REL).is_file():
        return
    write_lines(root, UFW_REL, set_shell_value(read_lines(root / UFW_REL), "ENABLED", "yes"), 0o644, epoch)
    defaults = read_lines(root / UFW_DEFAULTS_REL)
    for key, value in (("IPV6", "yes"), ("DEFAULT_INPUT_POLICY", '"DROP"'),
                       ("DEFAULT_OUTPUT_POLICY", '"ACCEPT"'), ("DEFAULT_FORWARD_POLICY", '"DROP"')):
        defaults = set_shell_value(defaults, key, value)
    write_lines(root, UFW_DEFAULTS_REL, defaults, 0o644, epoch)
    rules = read_lines(root / UFW_BEFORE_REL)
    if "COMMIT" in rules and not any(line.startswith(UFW_VM_MARK) for line in rules):
        at = rules.index("COMMIT")
        # Before the comment that belongs to COMMIT.
        while at and rules[at - 1].startswith("#"):
            at -= 1
        write_lines(root, UFW_BEFORE_REL, [*rules[:at], *UFW_VM_RULES, *rules[at:]], 0o640, epoch)


def configure_keyring(root, epoch):
    """Open the store for apps' passwords with the login, make it at the first one,
    and keep its password the same as the user's."""
    if not (root / KEYRING_MODULE_REL).is_file():
        return
    for rel, added in KEYRING_PAM.items():
        lines = read_lines(root / rel)
        if lines and not any("pam_gnome_keyring.so" in line for line in lines):
            write_lines(root, rel, [*lines, *added], 0o644, epoch)


def configure_pam_env_path(root, epoch):
    """Give SSH commands and other non-shell logins the user-level tool paths.

    SSH commands run no shell startup files, so on Arch the PAM environment is
    the only place they inherit PATH from. Keep this order in sync with
    default/bash/env-bootstrap and avoid replacing an existing PATH rule.
    """
    check_parent_safe(root, PAM_ENV_REL)
    ensure_dir((root / PAM_ENV_REL).parent, 0o755, epoch)
    lines = read_lines(root / PAM_ENV_REL)
    if any(re.match(r"^PATH[ \t]", line) for line in lines):
        return
    if lines and lines[-1] != "":
        lines.append("")
    lines += [
        "# Tom: give SSH commands and other non-shell logins the user-level tool paths.",
        PAM_ENV_PATH,
    ]
    write_lines(root, PAM_ENV_REL, lines, 0o644, epoch)


def configure_bash_defaults(root, epoch):
    """Source Tom's interactive bash environment from the skel bashrc.

    The bash package owns etc/skel/.bashrc, so the package cannot ship it.
    Append the guarded source line to the base file instead, keeping the base
    aliases and everything a user adds below it.
    """
    path = root / BASH_SKEL_REL
    check_parent_safe(root, BASH_SKEL_REL)
    ensure_dir(path.parent, 0o755, epoch)
    text = path.read_text(encoding="utf-8") if path.is_file() and not path.is_symlink() else ""
    if "default/bash/envs" in text:
        return
    if text and not text.endswith("\n"):
        text += "\n"
    text += (
        "# Tom's defaults for interactive bash. A value you set below wins.\n"
        + BASH_DEFAULTS_LINE + "\n"
    )
    write_file(root, BASH_SKEL_REL, text, 0o644, epoch)


def configure_session_defaults(root, epoch, repo=None):
    """Install UWSM, wayland-session and greetd/PAM files into a built root.

    They are copied from the source tree so fixture, checkout and live-installer
    builds agree, and so the live ISO carries the files it needs.
    """
    root = Path(root)
    repo = Path(repo) if repo is not None else repo_root()
    for src_rel, dest_rel, mode in SESSION_DEFAULT_FILES:
        source = repo / src_rel
        if not source.is_file():
            raise RootBuildError(f"session default source missing: {src_rel}")
        write_file(root, dest_rel, source.read_bytes(), mode, epoch)


def seed_open_keyring(root, user, epoch):
    """A password store without a password for a user who is logged in without one."""
    keyrings = f"home/{user}/.local/share/keyrings"
    check_parent_safe(root, f"{keyrings}/default")
    ensure_dir(root / keyrings, 0o700, epoch)
    write_file(root, f"{keyrings}/Default_keyring.keyring", OPEN_KEYRING, 0o600, epoch)
    write_file(root, f"{keyrings}/default", "Default_keyring", 0o600, epoch)


def configure_power_defaults(root, platform, epoch, repo=None):
    """Write Tom's power and sleep defaults into a built root.

    Generic sleep policy is generated here; ported default/systemd and etc
    drop-ins are copied from the source tree; hardware leaves later add their
    higher-priority sleep.conf.d drop-ins, udev wake/sleep rules and hooks.
    """
    root = Path(root)
    repo = Path(repo) if repo is not None else repo_root()
    lines = [
        "# Generated by tom-root-build: Tom power and sleep defaults.",
        "# Hardware leaves add later, higher-priority drop-ins under /etc/systemd/sleep.conf.d.",
        "[Sleep]",
    ]
    if platform == "aarch64-gb10":
        lines += [
            "# NVIDIA GB10 (DGX Spark / Ascent GX10): match DGX OS and keep sleep off",
            "# until suspend works on this hardware.",
            "AllowSuspend=no",
            "AllowHibernation=no",
            "AllowSuspendThenHibernate=no",
            "AllowHybridSleep=no",
        ]
    else:
        lines.append("AllowSuspend=yes")
        if platform == "aarch64-apple":
            lines += [
                "# Hibernation and suspend-then-hibernate are not supported on Apple Silicon.",
                "AllowHibernation=no",
                "AllowSuspendThenHibernate=no",
                "AllowHybridSleep=no",
            ]
        else:
            lines += [
                "AllowHibernation=yes",
                "AllowSuspendThenHibernate=yes",
                "AllowHybridSleep=yes",
                "# Suspend for half an hour, then hibernate when hibernation is configured.",
                "HibernateDelaySec=30min",
            ]
        if platform in ("aarch64", "aarch64-n1x"):
            lines += [
                "# s2idle where appropriate (N1x firmware deep sleep returns at once;",
                "# generic ARM has only suspend-to-idle). Qualcomm and x86 keep their",
                "# kernel/board choice; board leaves override with deep or a disabled drop-in.",
                "MemorySleepMode=s2idle",
            ]
    write_lines(root, TOM_SLEEP_CONF_REL, lines, 0o644, epoch)
    write_file(root, TOM_POWER_PROFILES_REL, TOM_POWER_PROFILES, 0o644, epoch)
    write_file(root, TOM_INTEL_HWP_BOOST_REL, TOM_INTEL_HWP_BOOST, 0o644, epoch)
    write_file(root, TOM_USB_AUTOSUSPEND_REL, TOM_USB_AUTOSUSPEND, 0o644, epoch)
    write_file(root, TOM_MOTORCOMM_PM_REL, TOM_MOTORCOMM_PM, 0o644, epoch)
    write_file(root, TOM_NVME_TUNING_REL, TOM_NVME_TUNING, 0o644, epoch)
    write_file(root, TOM_WAKEUP_FILTER_REL, TOM_WAKEUP_FILTER, 0o644, epoch)
    for name, body in (
        ("tom-sleep-unmount-fuse", TOM_SLEEP_UNMOUNT_FUSE),
        ("tom-sleep-fprintd-resume", TOM_SLEEP_FPRINTD_RESUME),
        ("tom-sleep-keyboard-backlight", TOM_SLEEP_KEYBOARD_BACKLIGHT),
        ("tom-sleep-force-igpu", TOM_SLEEP_FORCE_IGPU),
    ):
        write_file(root, f"{TOM_SYSTEM_SLEEP_DIR}/{name}", body, 0o755, epoch)
    for src_rel, dest_rel, mode in POWER_DEFAULT_FILES:
        source = repo / src_rel
        if not source.is_file():
            raise RootBuildError(f"power default source missing: {src_rel}")
        write_file(root, dest_rel, source.read_bytes(), mode, epoch)


def configure_snapshots(root, epoch):
    """Set up snapper's `root` configuration, as `snapper create-config` cannot
    here: /.snapshots is the @snapshots subvolume, which the installer mounts."""
    check_parent_safe(root, SNAPPER_CONFIG_REL)
    write_file(root, SNAPPER_CONFIG_REL, SNAPPER_CONFIG, 0o640, epoch)
    # snapperd and the snap-pac hooks only know the configurations named here.
    lines = read_lines(root / SNAPPER_LIST_REL)
    setting = 'SNAPPER_CONFIGS="root"'
    kept = [setting if re.match(r"\s*SNAPPER_CONFIGS=", line) else line for line in lines]
    write_lines(root, SNAPPER_LIST_REL, kept if setting in kept else [*kept, setting], 0o644, epoch)
    check_parent_safe(root, ".snapshots")
    ensure_dir(root / ".snapshots", 0o750, epoch)


def seed_catalog(root, repo, args, arch, epoch):
    """List the apps of the package source in the root's app catalog.

    A catalog that already has apps is kept: a prebuilt root brings the one of
    its own build, and the package may ship one. Returns the number of apps. A
    root without a catalog still works, so problems are only reported.
    """
    index = root / CATALOG_REL / "index.json"
    if not index.is_file():
        return 0
    try:
        apps = json.loads(index.read_text(encoding="utf-8"))["apps"]
        if apps:
            return len(apps)
        # Not part of the installer on the ISO, whose root has its catalog.
        import repo_catalog
    except (OSError, ValueError, KeyError, TypeError, ImportError) as exc:
        print(f"warning: the app catalog stays as it is: {exc}", file=sys.stderr)
        return 0
    try:
        source = (repo_catalog.load_mirror(Path(args.mirror)) if args.mirror
                  else repo_catalog.load_single_repo(Path(args.repo), arch, "tom"))
        repository = source["repositories"][arch]
        # Opening every package takes minutes; the file lists name the few with apps.
        with_apps = {
            name: package for name, package in repository["packages"].items()
            if any(path.startswith("usr/share/applications/") for path in package["files"])
        }
        lists = package_set.lists_dir(repo)
        apps = repo_catalog.build_apps(
            {arch: {**repository, "packages": with_apps}}, repo_catalog.offline_universe(lists), source["name"])
        by_package = {}
        for app in apps:
            by_package.setdefault(app["package"], []).append(app["id"])
        modules = repo_catalog.load_modules(repo / "modules", repos={arch: repository}, apps_map=by_package)
    except (repo_catalog.CatalogError, KeyError) as exc:
        print(f"warning: the app catalog stays empty: {exc}", file=sys.stderr)
        return 0
    write_file(root, f"{CATALOG_REL}/index.json",
               json.dumps({"version": 1, "apps": apps}, indent=2) + "\n", 0o644, epoch)
    write_file(root, f"{CATALOG_REL}/modules.json",
               json.dumps({"version": 1, "modules": modules}, indent=2, sort_keys=True) + "\n", 0o644, epoch)
    return len(apps)


def unit_file(root, unit):
    for directory in UNIT_DIRS:
        path = root / directory / unit
        if path.is_file():
            return path
    return None


def link_unit(root, rel, unit, epoch):
    check_parent_safe(root, f"etc/systemd/system/{rel}")
    path = root / "etc/systemd/system" / rel
    ensure_dir(path.parent, 0o755, epoch)
    directory = "etc" if (root / "etc/systemd/system" / unit).is_file() else "usr/lib"
    write_symlink(path, f"/{directory}/systemd/system/{unit}", epoch)


def enable_unit(root, unit, epoch, seen=None):
    """Do what `systemctl enable` does with the [Install] section of a unit."""
    seen = set() if seen is None else seen
    if unit in seen:
        return
    seen.add(unit)
    if not UNIT_RE.match(unit):
        raise RootBuildError(f"invalid unit name: {unit!r}")
    path = unit_file(root, unit)
    if path is None:
        raise RootBuildError(f"cannot enable {unit}: the unit is not installed")
    section, install = "", {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("["):
            section = line
        elif section == "[Install]" and "=" in line and not line.startswith(("#", ";")):
            key, _, value = line.partition("=")
            install.setdefault(key.strip(), []).extend(value.split())
    for key, suffix in (("WantedBy", "wants"), ("RequiredBy", "requires")):
        for target in install.get(key, []):
            link_unit(root, f"{target}.{suffix}/{unit}", unit, epoch)
    for alias in install.get("Alias", []):
        if alias != unit:
            link_unit(root, alias, unit, epoch)
    for other in install.get("Also", []):
        if unit_file(root, other) is not None:
            enable_unit(root, other, epoch, seen)


def enable_services(root, epoch, installed_units):
    """Enable the base services and return their names.

    A fixture root has no packages that bring units, so there every link is made.
    """
    enabled = []
    for unit, target in ENABLED_UNITS:
        if installed_units and unit_file(root, unit) is None:
            print(f"warning: {unit} is not installed and stays disabled", file=sys.stderr)
            continue
        if installed_units:
            enable_unit(root, unit, epoch)
        link_unit(root, f"{target}.wants/{unit}", unit, epoch)
        enabled.append(unit)
    return enabled


def materialize_modules(root, repo, resolution, epoch, installed_files, services=(), keep=()):
    """Leave the selected modules as `tom module add` would: state, fragment
    links and services. The packages are installed with the rest of the root."""
    if not resolution["modules"]:
        return []
    manifests = installer_profile.load_modules(repo)
    fragments, enabled = [], set()
    for module_id in resolution["modules"]:
        module = manifests[module_id]
        if module["install_hooks"]:
            raise RootBuildError(f"module '{module_id}' has install hooks, which an image build cannot run")
        if module["services"]["disable"]:
            raise RootBuildError(f"module '{module_id}' disables services, which an image build cannot do")
        for fragment in module["fragments"]:
            rel = validate_relative_path(str(fragment), f"fragment of module '{module_id}'")
            if not rel.startswith("fragments/"):
                raise RootBuildError(f"module '{module_id}': invalid fragment path {fragment!r}")
            source = f"{MODULES_REL}/{module_id}/{rel}"
            if installed_files and not (root / source).is_file():
                raise RootBuildError(f"module fragment is not installed: /{source}")
            target = f"etc/tom/fragments/{module_id}/{rel.removeprefix('fragments/')}"
            check_parent_safe(root, target)
            ensure_dir((root / target).parent, 0o755, epoch)
            write_symlink(root / target, f"/{source}", epoch)
            fragments.append(target)
        enabled.update(module["services"]["enable"])
    # The state holds only what the modules changed: removing a module must not
    # turn off a service of the base system, or take the chosen browser along.
    enabled -= set(services)
    if installed_files:
        for unit in sorted(enabled):
            enable_unit(root, unit, epoch)
    state = {
        "version": 2,
        "modules": resolution["selected_modules"],
        "packages": [name for name in resolution["module_packages"] if name not in keep],
        "fragments": sorted(fragments),
        "services": {"enabled": sorted(enabled), "disabled": []},
    }
    write_file(root, MODULE_STATE_REL, json.dumps(state, indent=2) + "\n", 0o644, epoch)
    return sorted(enabled)


def run_in_root(root, command, what):
    """Run a command of the target in its own namespace and return its output."""
    try:
        wrapped = target_chroot.namespace_command(root, ["chroot", str(root), *command])
        proc = subprocess.run(wrapped, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, errors="replace", env=pacman_environment())
    except (OSError, target_chroot.ChrootError) as exc:
        raise RootBuildError(f"cannot run {what} in the target: {exc}")
    if proc.returncode != 0:
        raise RootBuildError(f"{what} failed in the target (exit {proc.returncode}): {proc.stdout.strip()}")
    return proc.stdout


def generate_locale(root, locale, epoch, installed):
    """Compile the chosen locale, which glibc does not ship ready to use."""
    if locale.split(".")[0] in ("C", "POSIX"):
        return
    rel = "etc/locale.gen"
    name, _, charset = locale.partition(".")
    line = f"{locale} {'UTF-8' if charset.lower() in ('utf-8', 'utf8') else charset or 'ISO-8859-1'}"
    lines = read_lines(root / rel)
    if line not in lines:
        write_lines(root, rel, [*lines, line], 0o644, epoch)
    if installed and os.geteuid() == 0:
        run_in_root(root, ["locale-gen"], "locale-gen")


def scan_hardware(root, epoch):
    """Return the packages that the hardware leaves request on this machine."""
    leaves = root / "usr/share/tom/install/hardware/leaves.list"
    if not leaves.is_file():
        raise RootBuildError("--detect-hardware needs a base root with Tom's hardware leaves (tom-hw)")
    remove_path(root, SCAN_REL)
    ensure_dir(root / SCAN_REL / "root", 0o755, epoch)
    queues = {}
    for name in ("packages", "services", "drops"):
        write_file(root, f"{SCAN_REL}/{name}", "", 0o644, epoch)
        queues[name] = f"/{SCAN_REL}/{name}"
    try:
        output = run_in_root(root, [
            "/usr/bin/env", "-i", "PATH=/usr/share/tom/bin:/usr/bin", "LC_ALL=C", "HOME=/root",
            "TOM_ROOT=/usr/share/tom", f"TOM_TARGET_ROOT=/{SCAN_REL}/root", "TOM_PKG_BACKEND=pacman",
            "TOM_PKG_DEFER=1", f"TOM_PKG_QUEUE_FILE={queues['packages']}",
            f"TOM_SERVICE_QUEUE_FILE={queues['services']}", f"TOM_PKG_DROP_QUEUE_FILE={queues['drops']}",
            "bash", "-c", HARDWARE_SCAN,
        ], "hardware detection")
        for line in output.splitlines():
            if line.startswith("scan: "):
                print(f"warning: hardware detection: {line.removeprefix('scan: ')}", file=sys.stderr)
        return list(dict.fromkeys(
            name for line in read_lines(root / SCAN_REL / "packages") for name in line.split()))
    finally:
        remove_path(root, SCAN_REL)


def add_hardware(info, wanted):
    """Extend the selection by hardware packages; return (added, pending).

    One that the mirror lacks, or that does not fit, must not stop the install:
    it stays pending and is reported. The NVIDIA leaf names the kernel module first;
    without it the other packages would only disable the driver that works.
    """
    packages, arch = info["packages"], info["arch"]
    added, pending = [], []
    present = {entry["name"] for entry in info["base_installed"] or ()}
    nvidia = next((name for name in wanted if "nvidia" in name), None)
    for name in wanted:
        if name in info["selected"]:
            info["wanted"].append(name)
            continue
        if "nvidia" in name and nvidia in pending:
            pending.append(name)
            continue
        if name not in packages:
            if name not in present:
                pending.append(name)
            continue
        try:
            selected, unresolved = package_set.resolve(
                packages, arch, [*info["selected"], name], info["base_installed"] or [])
            if unresolved:
                raise RootBuildError("unsatisfied dependencies")
            verify_package_files(info["repo_dir"], packages, [n for n in selected if n not in info["selected"]])
            check_conflicts(packages, selected)
        except (package_set.PackageSetError, RootBuildError) as exc:
            print(f"warning: hardware package {name} is left out: {exc}", file=sys.stderr)
            pending.append(name)
            continue
        info["selected"] = selected
        info["wanted"].append(name)
        added.append(name)
    return sorted(added), sorted(pending)


def finalize_ownership(root, user, uid, gid, chown_enabled):
    """Give the user their home. System files already carry the right owners:
    archive members keep theirs and builder output is created by root."""
    if not chown_enabled:
        return
    home = root / "home" / user
    set_owner(home, uid, gid)
    for dirpath, dirnames, filenames in os.walk(home):
        for name in [*dirnames, *filenames]:
            path = Path(dirpath) / name
            mode = path.lstat().st_mode
            set_owner(path, uid, gid)
            if not stat.S_ISLNK(mode) and mode & 0o6000:
                os.chmod(path, stat.S_IMODE(mode))


# --------------------------------------------------------------------------
# Plan / build
# --------------------------------------------------------------------------

def chosen_arguments(args):
    return {
        "language": args.language, "super_position": args.super_position, "style": args.style,
        "workspace": args.workspace,
        "browser": args.browser, "terminal": args.terminal, "font": args.font,
        "cjk_fonts": args.cjk_fonts,
        "shell": args.shell, "tools": args.tool or None, "preset": args.tool_preset,
    }


def make_inputs(args):
    if bool(args.fixture) == bool(args.base_tar):
        raise RootBuildError("choose exactly one root source: --fixture or --base-tar FILE")
    if bool(args.mirror) == bool(args.repo):
        raise RootBuildError("choose exactly one package source: --mirror DIR or --repo DIR")
    if args.platform not in PLATFORMS:
        raise RootBuildError(f"unknown platform: {args.platform}")
    arch = PLATFORM_ARCH[args.platform]
    validate_plain(args.user, USER_RE, "user name")
    if args.user in ("root", "nobody"):
        raise RootBuildError(f"refusing system account as login user: {args.user}")
    if args.full_name and (":" in args.full_name or "\n" in args.full_name or "\r" in args.full_name):
        raise RootBuildError("invalid full name")
    validate_plain(args.hostname, HOSTNAME_RE, "hostname")
    validate_plain(args.timezone, TIMEZONE_RE, "timezone")
    if ".." in args.timezone:
        raise RootBuildError("invalid timezone")
    validate_plain(args.locale, LOCALE_RE, "locale")
    language_locale(repo_root(), getattr(args, "language", "en"))
    validate_plain(args.keymap, KEYMAP_RE, "keymap")
    check_xkb(args.xkb_layout, args.xkb_variant)
    if args.profile not in PROFILE_IDS:
        raise RootBuildError(f"unknown installer profile: {args.profile}")
    if args.image_profile not in IMAGE_PROFILES:
        raise RootBuildError(f"unknown image profile: {args.image_profile}")
    if args.boot not in boot_chain.BACKENDS:
        raise RootBuildError(f"unknown boot backend: {args.boot}")
    if "\n" in args.cmdline_extra or "\r" in args.cmdline_extra:
        raise RootBuildError("--cmdline-extra must be a single line")
    if args.base_tar and not Path(args.base_tar).is_file():
        raise RootBuildError(f"base tarball not found: {args.base_tar}")
    if args.password_hash_file and not Path(args.password_hash_file).is_file():
        raise RootBuildError(f"password hash file not found: {args.password_hash_file}")
    root_uuid = normalize_uuid(args.root_uuid, "root", FIXTURE_ROOT_UUID if args.fixture else None)
    esp_uuid = normalize_uuid(args.esp_uuid, "esp", FIXTURE_ESP_UUID if args.fixture else None)
    luks_uuid = normalize_uuid(args.luks_uuid, "luks", FIXTURE_LUKS_UUID if args.fixture and args.encrypt else None) if (args.encrypt or args.luks_uuid) else None
    if args.encrypt and not luks_uuid:
        raise RootBuildError("--encrypt requires --luks-uuid")
    if luks_uuid and not args.encrypt:
        raise RootBuildError("--luks-uuid requires --encrypt")
    if args.autologin and not args.encrypt:
        raise RootBuildError("--autologin requires --encrypt")
    if args.luks_tpm2 and not args.encrypt:
        raise RootBuildError("--luks-tpm2 requires --encrypt")
    password_hash = read_password_hash(args)
    package_mode = args.packages_mode or ("fixture" if args.fixture else "pacman")
    if package_mode not in PACKAGE_MODES:
        raise RootBuildError(f"unknown packages mode: {package_mode}")
    if args.detect_hardware and (package_mode != "pacman" or args.fixture):
        raise RootBuildError("--detect-hardware needs --packages-mode pacman and a base tarball")
    if package_mode == "pacman" and not args.dry_run:
        pacman_tool()
        pacman_key_tool()
    root = Path(os.path.abspath(args.root))
    if root == Path("/"):
        raise RootBuildError("refusing to build into the live root /")
    if root.is_symlink():
        raise RootBuildError(f"refusing to build into a symlink: {root}")
    repo = repo_root()
    keyring_dir = tom_keyring_dir(repo, args.keyring_dir)
    if args.keyring_dir and keyring_dir is None:
        raise RootBuildError(f"keyring directory needs tom.gpg and tom-trusted: {args.keyring_dir}")
    placeholders = placeholder_keys(keyring_dir / "tom.gpg") if keyring_dir else []
    if args.require_release_keyring and (keyring_dir is None or placeholders):
        raise RootBuildError(
            "a release keyring is required, but the Tom keyring "
            + (f"holds the placeholder key {placeholders[0]!r}" if placeholders else "was not found")
        )
    repo_dir, packages, signed = resolve_repository({
        "mirror": args.mirror, "repo": args.repo, "platform": args.platform,
    })
    if args.require_release_keyring and package_mode == "pacman" and not signed:
        raise RootBuildError("a release root needs a mirror with a signed database (tom-mirror-build --sign-key)")
    plan = plan_packages(
        repo, packages, platform=args.platform, boot=args.boot, package_mode=package_mode,
        profile=args.profile, modules=args.module,
        installed=base_inventory(args.base_tar) if args.base_tar and package_mode == "pacman" else None,
        tpm2=args.luks_tpm2, choices=chosen_arguments(args),
    )
    verify_package_files(repo_dir, packages, plan["selected"])
    return {
        "arch": arch,
        "repo_dir": repo_dir,
        "packages": packages,
        "selected": plan["selected"],
        "wanted": plan["wanted"],
        "resolution": plan["resolution"],
        "choices": plan["choices"],
        "chosen_packages": plan["chosen_packages"],
        "unwanted": plan["unwanted"],
        "package_set": plan["package_set"],
        "base_installed": plan["installed"],
        "root_uuid": root_uuid,
        "esp_uuid": esp_uuid,
        "luks_uuid": luks_uuid,
        "password_hash": password_hash,
        "package_mode": package_mode,
        "signed_mirror": signed,
        "root": root,
        "repo": repo,
        "keyring_dir": keyring_dir,
        "placeholder_keyring": bool(placeholders),
    }


# Package-owned files that are never used by Tom: Hyprland's sample
# wallpapers (Tom ships its own single wallpaper) and the compressed ARM kernel
# copy (Limine boots /boot/Image).
UNUSED_ROOT_FILES = (
    "usr/share/hypr/wall0.png",
    "usr/share/hypr/wall1.png",
    "usr/share/hypr/wall2.png",
    "boot/Image.gz",
)
CPIO_MAGIC = (b"070701", b"070702")


def prune_unused_root_files(root):
    """Drop unused package payload before archiving the root."""
    root = Path(root)
    for rel in UNUSED_ROOT_FILES:
        remove_path(root, rel)


def compress_initramfs(root, epoch=None):
    """Gzip raw cpio initramfs images left by the base image or packages.

    Installs regenerate the initramfs with mkinitcpio, which is configured with
    COMPRESSION=gzip; compressing the seed image keeps the root archive small
    and deterministic without needing a chroot here.
    """
    boot = Path(root) / "boot"
    if not boot.is_dir() or boot.is_symlink():
        return []
    compressed = []
    for path in sorted(boot.iterdir()):
        if path.is_symlink() or not path.is_file() or "initramfs" not in path.name:
            continue
        with open(path, "rb") as handle:
            if handle.read(6) not in CPIO_MAGIC:
                continue
        temp = path.with_name(f".{path.name}.tom-gzip-{os.getpid()}")
        with open(path, "rb") as source, open(temp, "wb") as target:
            with gzip.GzipFile(filename="", mode="wb", compresslevel=9,
                               fileobj=target, mtime=epoch or 0) as stream:
                shutil.copyfileobj(source, stream, 1024 * 1024)
        os.chmod(temp, stat.S_IMODE(path.stat().st_mode))
        os.replace(temp, path)
        if epoch is not None:
            os.utime(path, (epoch, epoch))
        compressed.append(path.relative_to(root).as_posix())
    return compressed


def build_into(staging, args, info, epoch):
    repo = info["repo"]
    arch = info["arch"]
    chown_enabled = os.geteuid() == 0 and not args.no_chown
    if args.fixture:
        create_fixture_base(staging, arch, epoch)
    else:
        extract_base_tar(staging, args.base_tar, epoch, chown_enabled)
        sanitize_accounts(staging, epoch)
    # A pacman master key from the base image would be shared by every install.
    remove_path(staging, GNUPG_REL)

    real_packages = info["package_mode"] == "pacman"
    hardware, pending = [], []
    if args.detect_hardware:
        hardware, pending = add_hardware(info, scan_hardware(staging, epoch))
        if pending:
            print("warning: not on the install medium, needed by this hardware: " + ", ".join(pending),
                  file=sys.stderr)

    # Packages from the M2e local repo/mirror.
    if info["package_mode"] == "fixture":
        installed = install_packages_fixture(
            staging, info["repo_dir"], info["packages"], info["selected"], epoch,
            chown_enabled,
        )
    else:
        installed = install_packages_pacman(
            staging, info["repo_dir"], info["packages"], info["selected"], epoch,
            wanted=info["wanted"], keyring_dir=info["keyring_dir"], signed_mirror=info["signed_mirror"],
            allow_scriptlet_errors=args.allow_scriptlet_errors, unwanted=info["unwanted"],
        )
    # Package scriptlets may have created an identity, so reset it afterwards.
    reset_identity(staging, epoch)

    ensure_dir(staging / "etc/tom", 0o755, epoch)
    configure_system(staging, args, epoch, repo=repo)
    configure_input_methods(staging, repo, args, epoch)
    generate_locale(staging, language_locale(repo, getattr(args, "language", "en")), epoch, real_packages)
    configure_session_defaults(staging, epoch, repo=repo)
    write_file(staging, "etc/greetd/config.toml", GREETD_CONFIG + (
        GREETD_AUTOLOGIN.format(user=args.user) if args.autologin else ""), 0o644, epoch)
    write_file(staging, GREETD_CONSOLE_REL, GREETD_CONSOLE, 0o644, epoch)
    write_file(staging, "etc/issue", ISSUE, 0o644, epoch)
    disable_remote_login(staging, epoch)
    configure_firewall(staging, epoch)
    configure_keyring(staging, epoch)
    configure_pam_env_path(staging, epoch)
    configure_bash_defaults(staging, epoch)
    configure_snapshots(staging, epoch)
    configure_power_defaults(staging, args.platform, epoch, repo=repo)
    catalog_apps = seed_catalog(staging, repo, args, arch, epoch) if real_packages else 0

    # M2b hardware manifest + first-boot deferred queue.
    leaves = configure_provisioning(staging, args, repo, arch, epoch)
    if pending:
        write_lines(staging, PENDING_REL, pending, 0o644, epoch)
    else:
        remove_path(staging, PENDING_REL)
    services = enable_services(staging, epoch, real_packages)
    module_services = materialize_modules(staging, repo, info["resolution"], epoch, real_packages, services,
                                          keep=info["chosen_packages"])
    configure_choices(staging, repo, info["choices"], epoch)
    configure_region_conf(staging, repo, args, epoch)

    # User + skel (after packages installed /etc/skel additions).
    uid, gid = create_user(
        staging, args.user, args.full_name, info["password_hash"],
        DEFAULT_GROUPS, epoch, chown_enabled,
        shell=install_choices.option(install_choices.load(repo), "shell", info["choices"]["shell"])["path"],
    )

    if args.autologin:
        seed_open_keyring(staging, args.user, epoch)

    write_file(
        staging, "etc/tom/install-profile.json",
        json.dumps(info["resolution"], indent=2, sort_keys=True) + "\n",
        0o644, epoch,
    )

    # M3a boot chain.
    try:
        boot_result = boot_chain.generate(
            staging,
            backend=args.boot,
            platform=args.platform,
            root_uuid=info["root_uuid"],
            esp_uuid=info["esp_uuid"],
            luks_uuid=info["luks_uuid"],
            encrypt=bool(args.encrypt),
            cmdline_extra=args.cmdline_extra,
            dry_run=False,
            epoch=epoch,
            tpm2=args.luks_tpm2,
        )
    except boot_chain.BootChainError as exc:
        raise RootBuildError(str(exc))

    prune_unused_root_files(staging)
    compress_initramfs(staging, epoch)

    manifest = {
        "format": 1,
        "platform": args.platform,
        "arch": arch,
        "image_profile": args.image_profile,
        "installer_profile": info["resolution"],
        "boot_backend": args.boot,
        "encrypted": bool(args.encrypt),
        "autologin": args.autologin,
        "user": args.user,
        "hostname": args.hostname,
        "timezone": args.timezone,
        "locale": args.locale,
        "keymap": args.keymap,
        "choices": info["choices"],
        "ownership": "root" if chown_enabled else "skipped-unprivileged",
        "signed_mirror": info["signed_mirror"],
        "placeholder_keyring": info["placeholder_keyring"],
        "packages_mode": info["package_mode"],
        "package_set": {**info["package_set"], "hardware": hardware, "hardware_pending": pending},
        "packages": installed,
        # The whole package database, so that an installer using this root as its
        # base knows what is there without unpacking it.
        "installed": package_set.installed_in_root(staging),
        "services": services,
        "module_services": module_services,
        "catalog_apps": catalog_apps,
        "deferred_steps": len(leaves),
        "cmdline": boot_result["state"]["cmdline"],
        "boot_files": boot_result["files"],
    }
    write_file(
        staging, "etc/tom/image-build.json",
        json.dumps(manifest, indent=2, sort_keys=True) + "\n",
        0o644, epoch,
    )
    finalize_ownership(staging, args.user, uid, gid, chown_enabled)
    normalize_mtimes(staging, epoch)
    return manifest


def refuse_mounts(path):
    """Deleting a tree with a bind mount in it would delete the host's files."""
    mounts = target_chroot.mounts_below(path)
    if mounts:
        raise RootBuildError(f"unmount these before replacing or deleting {path}: {', '.join(mounts)}")


def build(args):
    info = make_inputs(args)
    root = info["root"]
    resolution = info["resolution"]
    for module_id, names in resolution["skipped_modules"].items():
        print(f"warning: module {module_id} is left out, the mirror lacks: {', '.join(names)}", file=sys.stderr)
    if args.dry_run:
        print(f"dry-run: root {root}")
        print(f"  source: {'fixture base' if args.fixture else 'base tarball ' + str(args.base_tar)}")
        print(f"  platform: {args.platform} ({info['arch']})")
        print(f"  package mode: {info['package_mode']} from {info['repo_dir']}")
        print(f"  packages: {', '.join(sorted(info['selected']))}")
        for name in info["package_set"]["missing"]:
            print(f"  not in this repository: {name}")
        for name, effect in sorted(info["package_set"]["fallbacks"].items()):
            print(f"  not packaged yet: {name} ({effect})")
        print(f"  profile: {args.profile} (modules: {', '.join(resolution['modules']) or 'none'})")
        print(f"  boot: {args.boot}, encrypted: {'yes' if args.encrypt else 'no'}")
        print(f"  user: {args.user}, hostname: {args.hostname}, timezone: {args.timezone}")
        leaves_count = 0
        if args.image_profile == "desktop":
            leaves_file = info["repo"] / "install/hardware/leaves.list"
            if leaves_file.is_file():
                leaves_count = len([
                    line for line in leaves_file.read_text(encoding="utf-8").splitlines()
                    if line.split("#", 1)[0].strip()
                ])
        print(f"  deferred hardware: {leaves_count} steps ({args.image_profile})")
        return 0

    if root.exists():
        if not root.is_dir():
            raise RootBuildError(f"target root exists and is not a directory: {root}")
        if any(root.iterdir()):
            marker = root / "etc/tom/image-build.json"
            if not marker.is_file() or marker.is_symlink():
                raise RootBuildError(
                    f"refusing to overwrite non-empty root without Tom image marker: {root}"
                )
        refuse_mounts(root)
    parent = root.parent
    if not parent.is_dir():
        parent.mkdir(parents=True, exist_ok=True)
    epoch = source_date_epoch(args.source_date_epoch)
    staging = Path(tempfile.mkdtemp(prefix=f".{root.name}.staging-", dir=parent))
    # This becomes /: with mkdtemp's 0700 no service with its own user can start.
    os.chmod(staging, 0o755)
    manifest = None
    try:
        manifest = build_into(staging, args, info, epoch)
        backup = None
        if root.exists():
            backup = parent / f".{root.name}.old-{os.getpid()}"
            if backup.exists():
                shutil.rmtree(backup)
            os.replace(root, backup)
        try:
            os.replace(staging, root)
        except OSError:
            if backup is not None and backup.exists():
                os.replace(backup, root)
            raise
        if backup is not None:
            shutil.rmtree(backup)
    except BaseException:
        if staging.exists():
            refuse_mounts(staging)
            shutil.rmtree(staging, ignore_errors=True)
        raise
    modules = ", ".join(resolution["modules"]) or "none"
    print(
        f"built root {root}: platform {args.platform} ({info['arch']}), "
        f"profile {args.profile} (modules: {modules}), {len(manifest['packages'])} packages, "
        f"{len(manifest['services'])} services, {manifest['deferred_steps']} deferred hardware steps"
    )
    if manifest["placeholder_keyring"]:
        print("warning: this root trusts the Tom development signing key; not for release "
              "(use --require-release-keyring to refuse it)", file=sys.stderr)
    print(f"boot chain: {manifest['boot_backend']}, cmdline: {manifest['cmdline']}")
    print(f"user: {args.user}, hostname: {args.hostname}")
    return 0


def parse_args(argv):
    parser = argparse.ArgumentParser(
        prog="tom-root-build",
        description="Assemble an Arch Linux ARM root with Tom packages, provisioning, "
                    "users/services and boot chain.",
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--fixture", action="store_true", help="deterministic synthetic Arch root")
    source.add_argument("--base-tar", help="Arch Linux ARM base tarball")
    packages = parser.add_mutually_exclusive_group(required=True)
    packages.add_argument("--mirror", help="M2e offline mirror directory with mirror.json")
    packages.add_argument("--repo", help="local pacman repository directory")
    parser.add_argument("--root", required=True, help="target staging root directory")
    parser.add_argument("--platform", required=True, choices=PLATFORMS)
    parser.add_argument("--profile", default="recommended", choices=PROFILE_IDS)
    parser.add_argument("--module", action="append", default=[], help="module id for --profile custom")
    parser.add_argument("--image-profile", default="desktop", choices=IMAGE_PROFILES)
    parser.add_argument("--packages-mode", choices=PACKAGE_MODES)
    parser.add_argument("--keyring-dir", help="directory with tom.gpg/tom-trusted/tom-revoked "
                                              "(default: packages/tom-keyring or the installed keyring)")
    parser.add_argument("--allow-scriptlet-errors", action="store_true",
                        help="pacman mode: keep the root when a package scriptlet or hook fails")
    parser.add_argument("--detect-hardware", action="store_true",
                        help="also install what this machine's hardware needs from the mirror; "
                             "only for an install on this machine, from a prebuilt Tom root")
    parser.add_argument("--require-release-keyring", action="store_true",
                        help="refuse a Tom keyring that still holds the development placeholder key")
    parser.add_argument("--boot", default="systemd-boot", choices=boot_chain.BACKENDS)
    parser.add_argument("--encrypt", action="store_true", help="use LUKS2 (requires --luks-uuid)")
    parser.add_argument("--autologin", action="store_true",
                        help="start the user's desktop without a password (requires --encrypt)")
    parser.add_argument("--root-uuid", help="Btrfs root filesystem UUID")
    parser.add_argument("--esp-uuid", help="EFI system partition GUID (PARTUUID)")
    parser.add_argument("--luks-uuid", help="LUKS2 container UUID")
    parser.add_argument("--luks-tpm2", action="store_true",
                        help="unlock with a TPM2 token if the LUKS2 container has one "
                             "(tom-installer enrolls it)")
    parser.add_argument("--cmdline-extra", default="")
    parser.add_argument("--user", required=True)
    parser.add_argument("--full-name", default="")
    parser.add_argument("--password-hash-file", help="file containing a shadow crypt hash or locked field")
    parser.add_argument("--hostname", default="tom")
    parser.add_argument("--timezone", default="UTC")
    parser.add_argument("--locale", default="en_US.UTF-8")
    parser.add_argument("--keymap", default="us")
    parser.add_argument("--xkb-layout", dest="xkb_layout", default="",
                        help="keyboard layouts of the desktop, such as de or us,ru (default: what fits --keymap)")
    parser.add_argument("--xkb-variant", dest="xkb_variant", default="",
                        help="variants of --xkb-layout, by position")
    choices = parser.add_argument_group("choices of the installer", f"see {install_choices.FILE}")
    install_choices.add_arguments(choices)
    parser.add_argument("--no-chown", action="store_true", help="skip ownership changes (unprivileged fixtures)")
    parser.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    parser.add_argument("--dry-run", action="store_true", help="validate and print plan without writing")
    return parser.parse_args(argv)


def main(argv=None):
    # Clean the staging tree up on SIGTERM too, not only on Ctrl-C.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        args = parse_args(sys.argv[1:] if argv is None else argv)
        return build(args)
    except RootBuildError as exc:
        print(f"tom-root-build: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
