#!/usr/bin/env python3
"""Go back to a snapper snapshot of a system installed by Tom.

Such a system always starts the Btrfs subvolume `@`, named on the kernel command
line, in /etc/fstab and inside every UKI, and its kernels are on the ESP, which
no snapshot contains. `snapper rollback` only changes the default subvolume, so
it cannot work here. This tool replaces `@` itself:

  1. check that a kernel for the modules in the snapshot can be started
  2. take a snapshot of the present state, so that going back can be undone
  3. make a writable copy of the snapshot, `@rollback`
  4. put its kernel on the ESP, after saving the present one, and make it the
     default
  5. exchange `@rollback` and `@` in one step

Until step 5 the present system stays complete, and a failure restores the
present kernel. The running system keeps its old root, now `@old-<number>`, until
the restart. Then `--finish` (tom-boot-rollback.service) removes it, after moving
subvolumes that no snapshot contains, such as machine images, to the new root.
"""

import argparse
import contextlib
import ctypes
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import boot_chain  # noqa: E402
import target_chroot  # noqa: E402

ROOT_SUBVOLUME = "@"
NEW_SUBVOLUME = "@rollback"
OLD_PREFIX = "@old-"
OLD_RE = re.compile(r"^@old-[1-9][0-9]*$")
MARKER_REL = "var/lib/tom/boot/rollback.json"
STAGE_REL = "var/lib/tom/boot/rollback-images"
# A snapshot that snap-pac takes in a pacman transaction contains its lock.
PACMAN_LOCK_REL = "var/lib/pacman/db.lck"
RENAME_EXCHANGE = 2


class RollbackError(Exception):
    pass


def say(message):
    print(message, file=sys.stderr, flush=True)


def run(command, capture=False):
    """Run a tool. Its output goes to stderr, stdout is for this tool's result."""
    try:
        proc = subprocess.run(
            command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if capture else sys.stderr,
            stderr=subprocess.PIPE, text=True, errors="replace",
            env=target_chroot.safe_environment({**os.environ, "LC_ALL": "C"}))
    except OSError as exc:
        raise RollbackError(f"cannot run {command[0]}: {exc}")
    if proc.returncode != 0:
        detail = next((line for line in proc.stderr.splitlines() if line.strip()), f"exit {proc.returncode}")
        raise RollbackError(f"{command[0]} failed: {detail}")
    return proc.stdout if capture else ""


# --- the live system; tests replace these ------------------------------------------


def live_root():
    return Path("/")


def runtime_flag():
    """Exists from the exchange until the restart."""
    return boot_chain.ROLLBACK_FLAG


def root_mount():
    """Return (device, subvolume path) of the running root file system."""
    data = json.loads(run(["findmnt", "--json", "--nofsroot", "-o", "SOURCE,FSROOT,FSTYPE", "/"], capture=True))
    entry = data["filesystems"][-1]
    if entry["fstype"] != "btrfs":
        raise RollbackError("the root file system is not Btrfs")
    return entry["source"], entry["fsroot"].lstrip("/")


@contextlib.contextmanager
def mounted(device, options, bind=False):
    """Mount in this process's private namespace and unmount at the end."""
    target = tempfile.mkdtemp(prefix="tom-rollback-", dir="/run")
    try:
        run(["mount", *(["--bind"] if bind else ["-t", "btrfs", "-o", options]), device, target])
        try:
            yield Path(target)
        finally:
            run(["umount", "-R", target])
    finally:
        with contextlib.suppress(OSError):
            os.rmdir(target)


def top_level(device):
    """The top of the file system, which holds `@`, `@home` and the others."""
    return mounted(device, "subvolid=5")


@contextlib.contextmanager
def target_root(top, device):
    """The new root as a mount of its own, with the ESP on /boot."""
    with mounted(device, f"subvol={NEW_SUBVOLUME}") as root:
        run(["mount", "--bind", "/boot", str(root / "boot")])
        yield root


def build_images(root):
    command = target_chroot.namespace_command(root, ["chroot", str(root), "mkinitcpio", "-P"], host_devices=True)
    run(command)


def exchange(first, second):
    """Swap two names in one step, so that `@` exists at any time."""
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renameat2(-100, os.fsencode(first), -100, os.fsencode(second), RENAME_EXCHANGE) != 0:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code), str(first))


def take_snapshot(config, description):
    out = run(["snapper", "-c", config, "create", "-d", description, "--print-number",
               "--cleanup-algorithm", "number", "--userdata", "important=yes"], capture=True).strip()
    if not re.match(r"^[1-9][0-9]*$", out):
        raise RollbackError("snapper did not name the snapshot of the present system")
    return int(out)


def nested_subvolumes(top, name):
    """Subvolumes directly in the tree of another one, as paths inside it."""
    out = run(["btrfs", "subvolume", "list", "-o", str(top / name)], capture=True)
    paths = [line.split(" path ", 1)[1] for line in out.splitlines() if " path " in line]
    return sorted(path.removeprefix(f"{name}/") for path in paths if path.startswith(f"{name}/"))


# --- kernels -----------------------------------------------------------------------


def snapshot_state(snapshot, live):
    """The boot chain state in the snapshot, if this disk's chain wrote it."""
    if not (snapshot / boot_chain.STATE_PATH).is_file():
        raise RollbackError("the snapshot has no boot chain state of tom-boot-chain")
    state = boot_chain.load_state(snapshot)
    for key in ("backend", "root_uuid", "esp_uuid", "luks_uuid"):
        if state.get(key) != live.get(key):
            raise RollbackError(f"the snapshot belongs to another installation ({key} differs)")
    if not state["kernels"]:
        raise RollbackError("the snapshot has no kernel")
    for kernel in state["kernels"]:
        if not (snapshot / "usr/lib/modules" / kernel["kver"]).is_dir():
            raise RollbackError(
                f"the snapshot has no modules for its kernel {kernel['kver']}; "
                "it was taken while a kernel was being replaced")
    return state


def plan_kernels(root, snapshot, live, state):
    """Find an image for every kernel of the snapshot before anything changes.

    Each step has the kernel, its `image` and `initramfs` as files to copy (None:
    already on the ESP) and `build`, when the initramfs or UKI has to be built.
    """
    limine = state["backend"] == "limine"
    saved = {(item["pkgbase"], item["kver"]): item for item in boot_chain.load_previous(root)}
    present = {(item["pkgbase"], item["kver"]): item for item in live["kernels"]}
    steps = []
    for kernel in state["kernels"]:
        key = (kernel["pkgbase"], kernel["kver"])
        step = {"kernel": kernel, "image": None, "initramfs": None, "build": False, "from": "present"}
        steps.append(step)
        current = present.get(key)
        same_files = current and all(current[name] == kernel[name] for name in ("image", "initramfs"))
        if same_files and boot_chain.kernel_problem(root, live, current) is None and (
                limine or boot_chain.image_problem(root, current) is None):
            continue
        old = saved.get(key)
        if old and any(old[name] and boot_chain.file_sha256(root / old[name]) != old["sha256"].get(name)
                       for name in ("image", "initramfs")):
            old = None
        packaged = snapshot / "usr/lib/modules" / kernel["kver"] / "vmlinuz"
        kept = snapshot / boot_chain.kernel_copy_rel(kernel)
        if old:
            step.update({"image": root / old["image"], "from": "saved"})
            if limine and old["initramfs"]:
                step["initramfs"] = root / old["initramfs"]
        elif boot_chain.nonempty(packaged):
            step.update({"image": packaged, "from": "snapshot"})
        elif boot_chain.nonempty(kept) and boot_chain.kernel_banner(kept) in (None, kernel["kver"]):
            step.update({"image": kept, "from": "snapshot"})
        else:
            raise RollbackError(
                f"kernel {kernel['kver']} of the snapshot is neither on the EFI system partition nor in the "
                "snapshot; choose a newer snapshot")
        if limine:
            step["build"] = step["initramfs"] is None
        else:
            step["build"] = not boot_chain.nonempty(root / boot_chain.uki_rel(kernel))
    return steps


def stage_images(new, steps):
    """Copy images off the ESP first: saving the present kernel replaces them."""
    stage = new / STAGE_REL
    if stage.is_dir() and not stage.is_symlink():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    for number, step in enumerate(steps):
        for name in ("image", "initramfs"):
            if step[name]:
                step[name] = shutil.copyfile(step[name], stage / f"{number}-{name}")


def prepare_state(new, live, state, root):
    """Let the new root's boot chain clean up what only the present one knows."""
    own = {boot_chain.uki_rel(kernel) for kernel in state["kernels"]}
    if state["backend"] == "systemd-boot":
        newer = {boot_chain.uki_rel(kernel) for kernel in live["kernels"]} - own
        state["retired_ukis"] = sorted(rel for rel in newer if boot_chain.nonempty(root / rel))
        state["expiring_ukis"] = sorted(
            {rel for item in (live, state) for key in ("retired_ukis", "expiring_ukis")
             for rel in item.get(key) or [] if isinstance(rel, str)} - own - newer)
    entries = {rel for rel in live.get("files") or [] if str(rel).startswith("boot/loader/entries/")}
    state["files"] = sorted(set(state.get("files") or []) | entries)
    state["stale_initramfs"] = {}
    boot_chain.write_file(new, boot_chain.STATE_PATH, boot_chain.dump_state(state), 0o644, None)


def install_images(target, steps, live):
    trusted = set()
    if any(step["build"] for step in steps):
        # Room for one more UKI. Only the present one is needed if this fails.
        needed = {boot_chain.uki_rel(kernel) for kernel in [*live["kernels"], *(step["kernel"] for step in steps)]}
        for rel in {*(live.get("retired_ukis") or []), *(live.get("expiring_ukis") or [])} - needed:
            if boot_chain.UKI_RE.match(rel):
                (target / rel).unlink(missing_ok=True)
    for step in steps:
        kernel = step["kernel"]
        for name in ("image", "initramfs"):
            if step[name]:
                boot_chain.replace_file(target, kernel[name], step[name], 0o644, None)
        trusted.add(kernel["initramfs"])
    if any(step["build"] for step in steps):
        say("building boot images for the restored system")
        build_images(target)
    boot_chain.refresh(target, trusted=trusted)
    boot_chain.finalize(target)


def loader_entries(root):
    return set((root / "boot/loader/entries").glob("tom-*.conf"))


def restore_boot(root, live, entries):
    """Make the present system's kernel the default again."""
    saved = {(item["pkgbase"], item["kver"]) for item in boot_chain.load_previous(root)}
    if saved and saved == {(item["pkgbase"], item["kver"]) for item in live["kernels"]}:
        boot_chain.rollback(root)
    else:
        boot_chain.refresh(root)
        boot_chain.finalize(root)
    for path in loader_entries(root) - entries:
        path.unlink()


# --- commands ------------------------------------------------------------------------


def rollback(number, config="root", dry_run=False):
    root = live_root()
    if runtime_flag().exists():
        raise RollbackError("the system already went back to a snapshot; restart the computer first")
    if not (root / boot_chain.STATE_PATH).is_file():
        raise RollbackError("this system was not set up by tom-boot-chain")
    if (root / PACMAN_LOCK_REL).exists():
        raise RollbackError(f"a package change is running or was interrupted (/{PACMAN_LOCK_REL})")
    live = boot_chain.load_state(root)
    boot_chain.require_esp(root)
    device, subvolume = root_mount()
    if subvolume != ROOT_SUBVOLUME:
        raise RollbackError(f"the running system is subvolume /{subvolume}, not /{ROOT_SUBVOLUME}")
    with top_level(device) as top:
        snapshot = top / "@snapshots" / str(number) / "snapshot"
        if not snapshot.is_dir():
            raise RollbackError(f"snapshot {number} is not in the subvolume @snapshots")
        state = snapshot_state(snapshot, live)
        steps = plan_kernels(root, snapshot, live, state)
        plan = [{"kver": step["kernel"]["kver"], "from": step["from"], "build": step["build"]} for step in steps]
        if dry_run:
            return {"snapshot": number, "undo": None, "kernels": plan}

        undo = take_snapshot(config, f"Tom: before going back to {number}")
        new, old = top / NEW_SUBVOLUME, top / f"{OLD_PREFIX}{undo}"
        if old.exists():
            raise RollbackError(f"/{old.name} already exists on the disk")
        if new.exists():
            run(["btrfs", "subvolume", "delete", str(new)])
        run(["btrfs", "subvolume", "snapshot", str(snapshot), str(new)])
        entries = loader_entries(root)
        touched = False
        try:
            (new / PACMAN_LOCK_REL).unlink(missing_ok=True)
            stage_images(new, steps)
            prepare_state(new, live, state, root)
            boot_chain.write_file(
                new, MARKER_REL, json.dumps({"old": old.name, "snapshot": number, "undo": undo}) + "\n", 0o644, None)
            touched = True
            if any(step["image"] or step["build"] for step in steps):
                _state, message = boot_chain.save_previous(root)
                say(f"boot chain: {message}")
            with target_root(top, device) as target:
                install_images(target, steps, live)
                shutil.rmtree(target / STAGE_REL)
            os.sync()
            exchange(new, top / ROOT_SUBVOLUME)
        except BaseException:
            if touched:
                try:
                    restore_boot(root, live, entries)
                except (boot_chain.BootChainError, OSError) as exc:
                    say(f"warning: the present kernel could not be made the default again: {exc}")
            with contextlib.suppress(RollbackError):
                run(["btrfs", "subvolume", "delete", str(new)])
            raise
        # From here on the next start uses the restored system.
        runtime_flag().parent.mkdir(parents=True, exist_ok=True)
        runtime_flag().write_text(f"{number}\n", encoding="utf-8")
        os.rename(new, old)
        # A package change now would rebuild boot images from the replaced root,
        # over those of the restored one. The lock disappears with that root.
        with contextlib.suppress(OSError):
            (live_root() / PACMAN_LOCK_REL).touch()
        os.sync()
    return {"snapshot": number, "undo": undo, "kernels": plan}


def move_nested(top, old, rel):
    """Bring a subvolume of the old root to the new one; False when it must stay."""
    source, target = top / old / rel, top / ROOT_SUBVOLUME / rel
    if not any(source.iterdir()):
        run(["btrfs", "subvolume", "delete", str(source)])
        return True
    parent = target.parent
    if not parent.is_dir() or parent.resolve() != (top / ROOT_SUBVOLUME).resolve() / Path(rel).parent:
        return False
    if target.is_symlink() or target.exists():
        # A snapshot has an empty directory in place of each subvolume.
        if target.is_symlink() or not target.is_dir() or any(target.iterdir()):
            return False
        target.rmdir()
    os.rename(source, target)
    return True


def finish():
    """Remove the root that a rollback replaced. Runs early in the next start."""
    root = live_root()
    marker = root / MARKER_REL
    if not marker.is_file():
        return []
    try:
        old = json.loads(marker.read_text(encoding="utf-8"))["old"]
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise RollbackError(f"cannot read /{MARKER_REL}: {exc}")
    if not isinstance(old, str) or not OLD_RE.match(old):
        raise RollbackError(f"invalid subvolume in /{MARKER_REL}")
    device, subvolume = root_mount()
    if subvolume != ROOT_SUBVOLUME:
        raise RollbackError("the restored system was not started yet")
    kept = []
    with top_level(device) as top:
        if not (top / old).exists() and (top / NEW_SUBVOLUME).is_dir():
            # The power went between the exchange and the renaming.
            os.rename(top / NEW_SUBVOLUME, top / old)
        if (top / old).is_dir():
            kept = [rel for rel in nested_subvolumes(top, old) if not move_nested(top, old, rel)]
            if kept:
                say(f"warning: keeping the subvolume {old}, which still has: {', '.join(kept)}")
            else:
                run(["btrfs", "subvolume", "delete", str(top / old)])
    marker.unlink()
    return kept


def private_namespace(argv):
    """Start again where mounts are invisible to, and outlived by, the system."""
    outer = os.environ.pop("TOM_ROLLBACK_NAMESPACE", None)
    if outer is not None:
        if outer == target_chroot.mount_namespace():
            raise RollbackError("could not enter a private mount namespace")
        return
    unshare = shutil.which("unshare")
    if not unshare:
        raise RollbackError("unshare (util-linux) is required")
    os.environ["TOM_ROLLBACK_NAMESPACE"] = target_chroot.mount_namespace()
    os.execv(unshare, [unshare, "--mount", "--propagation", "private", "--",
                       sys.executable or "/usr/bin/python3", str(Path(__file__).resolve()), *argv])


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    parser = argparse.ArgumentParser(
        prog="tom-boot-rollback",
        description="Replace the root subvolume by a snapshot, with the kernel that belongs to it.")
    parser.add_argument("number", nargs="?", type=int, help="snapper snapshot to go back to")
    parser.add_argument("--config", default="root", help="snapper configuration (default: root)")
    parser.add_argument("--dry-run", action="store_true", help="only check whether it would work")
    parser.add_argument("--finish", action="store_true", help="remove the replaced root after the restart")
    args = parser.parse_args(argv)
    if args.finish == (args.number is not None) or (args.finish and args.dry_run):
        parser.error("give either a snapshot number or --finish")
    if args.number is not None and args.number < 1:
        parser.error("the snapshot number must be positive")
    try:
        if os.geteuid() != 0:
            raise RollbackError("administrator rights are needed (use sudo)")
        private_namespace(argv)
        if args.finish:
            finish()
        else:
            print(json.dumps(rollback(args.number, args.config, args.dry_run), sort_keys=True))
    except (RollbackError, boot_chain.BootChainError, target_chroot.ChrootError, OSError) as exc:
        print(f"tom-boot-rollback: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
