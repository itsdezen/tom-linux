#!/usr/bin/env python3
"""Run a command with /dev, /proc, /sys, /run and /tmp mounted in a target root.

Everything is mounted inside a private mount and PID namespace created by
util-linux `unshare`. The host never sees the mounts, and the kernel drops them
and kills leftover processes when the command ends, however it ends, so there
is no unmount step that could be skipped.

By default the target gets a minimal /dev (no disks) and an empty /run, which is
what package scriptlets need. `--host-devices` binds the host's /dev and a
read-only /run instead, for mkinitcpio on the machine being installed.

This file doubles as the helper that runs inside the namespace, so it only
imports the standard library.
"""

import argparse
import os
import re
import shutil
import stat
import subprocess
import sys
from pathlib import Path

MOUNT_POINTS = (("proc", 0o555), ("sys", 0o555), ("dev", 0o755), ("run", 0o755), ("tmp", 0o1777))
# A terminal type the target root can resolve from ncurses' terminfo. The
# caller's TERM may come from kmscon, which exports TERM=kmscon and is not
# installed in the target; retaining it makes mkinitcpio's tput fail.
SAFE_TERM = "linux"
DEVICE_NODES = ("null", "zero", "full", "random", "urandom", "tty")
DEVICE_LINKS = (
    ("fd", "/proc/self/fd"), ("stdin", "/proc/self/fd/0"),
    ("stdout", "/proc/self/fd/1"), ("stderr", "/proc/self/fd/2"), ("ptmx", "pts/ptmx"),
)


class ChrootError(Exception):
    pass


def safe_environment(env=None):
    """Environment for commands in a target root with a safe terminal type.

    Keep `dumb` (a caller asking for no colour); replace anything else,
    including kmscon's TERM, with linux.
    """
    result = dict(os.environ if env is None else env)
    if result.get("TERM") != "dumb":
        result["TERM"] = SAFE_TERM
    return result


def mount_namespace():
    try:
        return os.readlink("/proc/self/ns/mnt")
    except OSError:
        raise ChrootError("mount namespaces are not available (Linux with /proc is required)")


def prepare_mount_points(root):
    """Create the mount points; a symlink there would mount over the host."""
    root = Path(root)
    if root.resolve() == Path("/"):
        raise ChrootError("refusing to mount over the running system")
    for name, mode in MOUNT_POINTS:
        path = root / name
        try:
            current = path.lstat().st_mode
        except FileNotFoundError:
            path.mkdir()
            os.chmod(path, mode)
            continue
        if not stat.S_ISDIR(current):
            raise ChrootError(f"mount point is not a directory in the target root: /{name}")


def mount_commands(root, host_devices=False):
    """Mounts to make, in order, as `mount` arguments."""
    root = str(root)
    commands = [
        ["-t", "proc", "-o", "nosuid,noexec,nodev", "proc", f"{root}/proc"],
        ["-t", "sysfs", "-o", "nosuid,noexec,nodev,ro", "sysfs", f"{root}/sys"],
    ]
    if host_devices:
        commands += [
            ["--rbind", "/dev", f"{root}/dev"],
            ["--bind", "/run", f"{root}/run"],
            ["-o", "remount,bind,ro,nosuid,nodev", f"{root}/run"],
        ]
    else:
        commands += [
            ["-t", "tmpfs", "-o", "mode=0755,nosuid,noexec", "tmpfs", f"{root}/dev"],
            ["-t", "tmpfs", "-o", "mode=0755,nosuid,nodev", "tmpfs", f"{root}/run"],
        ]
    commands.append(["-t", "tmpfs", "-o", "mode=1777,nosuid,nodev", "tmpfs", f"{root}/tmp"])
    return commands


def populate_dev(root, mount):
    dev = Path(root) / "dev"
    for name in DEVICE_NODES:
        if Path("/dev", name).exists():
            (dev / name).touch()
            mount(["--bind", f"/dev/{name}", str(dev / name)])
    for name in ("pts", "shm"):
        (dev / name).mkdir()
    mount(["-t", "devpts", "-o", "newinstance,nosuid,noexec,ptmxmode=0666,mode=0620",
           "devpts", str(dev / "pts")])
    mount(["-t", "tmpfs", "-o", "mode=1777,nosuid,nodev", "tmpfs", str(dev / "shm")])
    for name, target in DEVICE_LINKS:
        os.symlink(target, dev / name)


def namespace_command(root, command, host_devices=False):
    """Wrap a command so that it runs with the target's API filesystems mounted."""
    unshare = shutil.which("unshare")
    if not unshare or not shutil.which("mount"):
        raise ChrootError("unshare and mount (util-linux) are required to run commands in the target root")
    prepare_mount_points(root)
    return [
        unshare, "--mount", "--propagation", "private", "--pid", "--fork", "--kill-child", "--",
        # Empty when Python was started without PATH, as from a bare console.
        sys.executable or "/usr/bin/python3", "-I", str(Path(__file__).resolve()),
        "--root", str(Path(root).resolve()), "--outer-namespace", mount_namespace(),
        *(["--host-devices"] if host_devices else []), "--", *command,
    ]


def mounts_below(path, mountinfo="/proc/self/mountinfo"):
    """Mount points at or below a directory. Deleting such a tree would delete
    the files of whatever is mounted there."""
    try:
        text = Path(mountinfo).read_text(encoding="utf-8", errors="surrogateescape")
    except OSError:
        return []
    base = os.path.realpath(path)
    found = []
    for line in text.splitlines():
        fields = line.split(" ")
        if len(fields) < 5:
            continue
        target = re.sub(r"\\([0-7]{3})", lambda match: chr(int(match.group(1), 8)), fields[4])
        if target == base or target.startswith(base.rstrip("/") + "/"):
            found.append(target)
    return sorted(set(found))


def main(argv=None):
    parser = argparse.ArgumentParser(prog="target_chroot")
    parser.add_argument("--root", required=True)
    parser.add_argument("--outer-namespace", required=True)
    parser.add_argument("--host-devices", action="store_true")
    parser.add_argument("command", nargs="+")
    args = parser.parse_args(argv)

    def mount(arguments):
        proc = subprocess.run(["mount", *arguments], stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True)
        if proc.returncode != 0:
            raise ChrootError(f"cannot mount {arguments[-1]}: {proc.stdout.strip() or proc.returncode}")

    try:
        # Never mount anything when the namespace was not really created.
        if mount_namespace() == args.outer_namespace:
            raise ChrootError("refusing to mount outside a private mount namespace")
        prepare_mount_points(args.root)
        for command in mount_commands(args.root, args.host_devices):
            mount(command)
        if not args.host_devices:
            populate_dev(args.root, mount)
        status = subprocess.run(args.command, env=safe_environment()).returncode
        return status if status >= 0 else 128 - status
    except (ChrootError, OSError) as exc:
        print(f"target chroot: {exc}", file=sys.stderr)
        return 125


if __name__ == "__main__":
    sys.exit(main())
