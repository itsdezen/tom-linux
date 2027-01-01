#!/bin/bash
# S0 (boot rollback) — going back to a snapshot on the layout Tom installs: the
# root subvolume @ is replaced in one step together with the kernel on the ESP,
# failures leave the present system bootable, the replaced root is removed at the
# next start without losing subvolumes that no snapshot has, and `tom update
# rollback` uses all this. Subvolumes are directories here; btrfs, mount and
# snapper are replaced, so there is no root, no mount and no host mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1

python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import contextlib, io, json, os, shutil, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import boot_chain as b
import boot_rollback as r

TMP = Path(sys.argv[2]).resolve()
UUIDS = {"root_uuid": "11111111-1111-4111-8111-111111111111", "esp_uuid": "22222222-2222-4222-8222-222222222222"}
K1, K2, K3 = "7.1.6-1-ARCH", "7.2.0-1-ARCH", "7.3.0-1-ARCH"


class Disk:
    """A Btrfs file system as a directory. The ESP is the `boot` of the live root."""

    def __init__(self, name, backend, arm):
        self.top, self.backend, self.arm = TMP / name, backend, arm
        self.live, self.number, self.nested, self.calls = "@", 0, set(), []
        self.fail_build = self.fail_exchange = False
        self.root = self.top / "@"
        (self.root / "boot").mkdir(parents=True)
        (self.top / "@snapshots").mkdir()
        for directory in ("usr/share/limine", "usr/lib/systemd/boot/efi", "etc", "var/lib/pacman"):
            (self.root / directory).mkdir(parents=True)
        (self.root / "usr/share/limine/BOOTAA64.EFI").write_bytes(b"MZ Limine 1")
        (self.root / "usr/lib/systemd/boot/efi/systemd-bootaa64.efi").write_bytes(
            b"MZ #### LoaderInfo: systemd-boot 1 ####")
        self.kernel(K1)
        b.generate(self.root, backend=backend, **UUIDS)
        self.build(self.root)
        b.finalize(self.root)
        self.use()

    def use(self):
        """Point the tool at this disk."""
        r.live_root = lambda: self.top / self.live
        r.root_mount = lambda: ("/dev/fake", self.live)
        r.top_level = lambda _device: contextlib.nullcontext(self.top)
        r.target_root, r.build_images = self.target_root, self.build
        r.exchange, r.run, r.take_snapshot = self.exchange, self.run, self.take_snapshot
        b.ROLLBACK_FLAG = self.top / "flag"

    def kernel(self, kver):
        """What a kernel package leaves behind."""
        root = self.top / self.live
        shutil.rmtree(root / "usr/lib/modules", ignore_errors=True)
        modules = root / "usr/lib/modules" / kver
        modules.mkdir(parents=True)
        (modules / "modules.dep").write_text("modules\n")
        image = f"MZ\0Linux version {kver} (builder)\0".encode()
        if self.arm:
            (root / "boot/Image").write_bytes(image)
            (root / "etc/mkinitcpio.d").mkdir(exist_ok=True)
            (root / "etc/mkinitcpio.d/linux.preset").write_text(
                f'ALL_kver="{kver}"\nPRESETS=("default")\ndefault_image="/boot/initramfs-linux.img"\n')
        else:
            (modules / "vmlinuz").write_bytes(image)
            (modules / "pkgbase").write_text("linux\n")

    def build(self, root):
        self.calls.append("build")
        for kernel in b.load_state(root)["kernels"]:
            assert len(list(root.glob("boot/EFI/Linux/*.efi"))) <= 2, "the ESP has room for three UKIs at most"
            if self.fail_build:
                (root / kernel["initramfs"]).write_text("broken")
                raise r.RollbackError("chroot failed: mkinitcpio broke")
            (root / kernel["initramfs"]).write_text(f"initramfs {kernel['kver']}")
            if self.backend == "systemd-boot":
                (root / b.uki_rel(kernel)).write_bytes(f"MZ uki {kernel['kver']}".encode())

    def upgrade(self, kver, build=True):
        root = self.top / self.live
        b.save_previous(root)
        self.kernel(kver)
        b.refresh(root)
        if build:
            self.build(root)
            b.finalize(root)

    def take_snapshot(self, _config="root", description=""):
        self.number += 1
        target = self.top / "@snapshots" / str(self.number) / "snapshot"
        nested = {str(self.top / self.live / rel) for name, rel in self.nested if name == self.live}
        # Mounts and other subvolumes are empty directories in a snapshot.
        shutil.copytree(self.top / self.live, target, symlinks=True, ignore=lambda path, names: (
            names if path in nested or path == str(self.top / self.live / "boot") else []))
        self.description = description
        return self.number

    def run(self, command, capture=False):
        self.calls.append(" ".join(command[:3]))
        assert command[:2] == ["btrfs", "subvolume"], command
        if command[2] == "snapshot":
            shutil.copytree(command[3], command[4], symlinks=True)
        elif command[2] == "delete":
            path = Path(command[3])
            inside = [rel for name, rel in self.nested if name == path.name and (path / rel).is_dir()]
            assert not inside, f"btrfs refuses to delete {path.name} with {inside}"
            shutil.rmtree(path)
        elif command[2] == "list":
            name = Path(command[4]).name
            return "".join(f"ID 9 gen 9 top level 9 path {n}/{rel}\n" for n, rel in sorted(self.nested) if n == name)
        return ""

    @contextlib.contextmanager
    def target_root(self, _top, _device):
        esp, target = self.top / self.live / "boot", self.top / r.NEW_SUBVOLUME
        os.rmdir(target / "boot")
        os.rename(esp, target / "boot")
        try:
            yield target
        finally:
            os.rename(target / "boot", esp)
            (target / "boot").mkdir()

    def exchange(self, first, second):
        if self.fail_exchange:
            raise OSError(22, "Invalid argument")
        os.rename(first, self.top / "swap")
        os.rename(second, first)
        os.rename(self.top / "swap", second)
        self.nested = {(first.name if name == second.name else name, rel) for name, rel in self.nested}
        # The running system keeps its root; its new name follows.
        self.live = f"{r.OLD_PREFIX}{self.number}"
        self.nested = {(self.live if name == first.name else name, rel) for name, rel in self.nested}

    def restart(self):
        """The ESP is mounted in whatever root is now called @."""
        old, self.live = self.live, "@"
        if old != "@":
            os.rmdir(self.top / "@/boot")
            os.rename(self.top / old / "boot", self.top / "@/boot")
            (self.top / old / "boot").mkdir()
        self.root = self.top / "@"
        b.ROLLBACK_FLAG.unlink(missing_ok=True)

    def boots(self):
        """The kernel that the default entry starts, checked against the root."""
        root = self.top / "@"
        esp = self.top / self.live / "boot"
        if self.backend == "limine":
            text = (esp / "limine.conf").read_text()
            entry = text.split("\n/")[int(text.split("default_entry: ")[1].split()[0])]
            image, initramfs = (esp / entry.split(f"{key}: boot():/")[1].split()[0] for key in (" path", "module_path"))
            kver = b.kernel_banner(image)
            assert initramfs.read_text() == f"initramfs {kver}", (kver, initramfs.read_text())
        else:
            entry = (esp / "loader/loader.conf").read_text().split("default ")[1].split()[0]
            uki = (esp / "loader/entries" / entry).read_text().split("linux /")[1].split()[0]
            kver = (esp / uki).read_text().removeprefix("MZ uki ")
        assert (root / "usr/lib/modules" / kver).is_dir(), f"no modules for {kver}"
        return kver


def go(number, **options):
    with contextlib.redirect_stderr(io.StringIO()) as log:
        try:
            result = r.rollback(number, **options)
        finally:
            go.log = log.getvalue()
    return result


def refused(text, number, **options):
    try:
        go(number, **options)
    except (r.RollbackError, b.BootChainError, OSError) as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(f"must be refused: {text}")


def tree(path):
    return {str(p.relative_to(path)): p.read_bytes() for p in sorted(path.rglob("*")) if p.is_file()}


def finish():
    with contextlib.redirect_stderr(io.StringIO()) as log:
        return r.finish(), log.getvalue()


# Every backend and kernel layout: an update with a new kernel, back, and forth again.
for backend in ("limine", "systemd-boot"):
    for arm in (True, False):
        disk = Disk(f"{backend}-{arm}", backend, arm)
        root = disk.root
        (root / "etc/setting").write_text("before")
        (root / r.PACMAN_LOCK_REL).write_text("")  # as in a snapshot by snap-pac
        base = disk.take_snapshot()
        (root / r.PACMAN_LOCK_REL).unlink()
        disk.upgrade(K2)
        (root / "etc/setting").write_text("after")
        assert disk.boots() == K2
        before = tree(disk.top)
        plan = go(base, dry_run=True)
        assert plan["kernels"][0]["kver"] == K1 and tree(disk.top) == before, "a dry run changes nothing"

        result = go(base)
        assert result == {**plan, "undo": base + 1} and disk.description == f"Tom: before going back to {base}"
        assert disk.boots() == K1 and disk.live == f"@old-{base + 1}"
        assert (disk.top / "@/etc/setting").read_text() == "before"
        assert not (disk.top / "@" / r.PACMAN_LOCK_REL).exists(), "pacman must not be locked"
        assert not (disk.top / "@" / r.STAGE_REL).exists() and not (disk.top / "@rollback").exists()
        assert (r.live_root() / r.PACMAN_LOCK_REL).exists(), "the replaced root must not build boot images"
        refused("restart the computer first", base)
        disk.restart()
        assert finish() == ([], "") and not (disk.top / f"@old-{base + 1}").exists()
        assert not (root / r.MARKER_REL).exists() and finish() == ([], ""), "nothing left to do"
        state = b.load_state(root)
        assert state["pending"] is False and [k["kver"] for k in state["kernels"]] == [K1]
        if backend == "systemd-boot":
            entries = [path.name for path in (root / "boot/loader/entries").iterdir()]
            assert entries == [f"tom-linux-{K1}.conf"], entries
            assert state["retired_ukis"] == [f"boot/EFI/Linux/tom-linux-{K2}.efi"]

        # The snapshot of the replaced system undoes it.
        go(result["undo"])
        assert disk.boots() == K2 and (disk.top / "@/etc/setting").read_text() == "after"
        disk.restart()
        finish()
        # Upgrades work as before, and old UKIs do not pile up.
        for kver in (K3, K1, K2, K3):
            disk.upgrade(kver)
            assert disk.boots() == kver
        assert len(list((root / "boot").glob("EFI/Linux/*.efi"))) == (2 if backend == "systemd-boot" else 0)

        # Two upgrades later the ESP has no copy of K1 any more; the snapshot has.
        shutil.rmtree(root / "boot/tom-previous", ignore_errors=True)
        disk.calls.clear()
        plan = go(base)
        assert plan["kernels"] == [{"kver": K1, "from": "snapshot", "build": True}], plan
        assert "build" in disk.calls and disk.boots() == K1
print("ok - every backend goes back, forth and back to an older kernel, with matching modules")

# The same kernel: nothing is copied or built.
disk = Disk("same", "limine", True)
base = disk.take_snapshot()
disk.calls.clear()
esp = tree(disk.root / "boot")
assert go(base)["kernels"] == [{"kver": K1, "from": "present", "build": False}]
assert "build" not in disk.calls and tree(disk.top / disk.live / "boot") == esp
print("ok - a snapshot with the present kernel leaves the ESP alone")

# An upgrade that did not complete is what a rollback is for.
disk = Disk("unfinished", "limine", True)
base = disk.take_snapshot()
disk.upgrade(K2, build=False)
assert go(base)["kernels"][0]["from"] == "saved" and disk.boots() == K1
print("ok - an unfinished kernel upgrade can be rolled back")

# Failures at each stage keep the present system and its kernel.
for backend in ("limine", "systemd-boot"):
    for arm in (True, False):
        for failure in ("build", "exchange"):
            disk = Disk(f"fail-{backend}-{arm}-{failure}", backend, arm)
            base = disk.take_snapshot()
            disk.upgrade(K2)
            shutil.rmtree(disk.root / "boot/tom-previous", ignore_errors=True)
            for uki in disk.root.glob(f"boot/EFI/Linux/*{K1}.efi"):
                uki.unlink()
            entries = set((disk.root / "boot/loader/entries").glob("*"))
            setattr(disk, f"fail_{failure}", True)
            refused("mkinitcpio broke" if failure == "build" else "Invalid argument", base)
            assert "warning" not in go.log, go.log
            assert disk.boots() == K2 and disk.live == "@" and not (disk.top / "@rollback").exists()
            assert b.load_state(disk.root)["pending"] is False and not r.runtime_flag().exists()
            assert set((disk.root / "boot/loader/entries").glob("*")) == entries
            disk.fail_build = disk.fail_exchange = False
            go(base)
            assert disk.boots() == K1, "a second try works"
print("ok - a failure restores the present kernel and leaves nothing behind")

# Everything that can be known beforehand is refused before the first change.
disk = Disk("refuse", "limine", True)
root = disk.root
base = disk.take_snapshot()
disk.upgrade(K2)
snapshot = disk.top / "@snapshots/1/snapshot"
state = json.loads((snapshot / b.STATE_PATH).read_text())


def refuse(text, number=1):
    before, count = tree(disk.top), disk.number
    refused(text, number)
    assert tree(disk.top) == before and disk.number == count, text


refuse("snapshot 7 is not in the subvolume", 7)
(root / r.PACMAN_LOCK_REL).write_text("")
refuse("package change is running")
(root / r.PACMAN_LOCK_REL).unlink()
(snapshot / b.STATE_PATH).write_text(json.dumps({**state, "root_uuid": UUIDS["esp_uuid"]}))
refuse("another installation (root_uuid differs)")
(snapshot / b.STATE_PATH).write_text(json.dumps(state))
os.rename(snapshot / "usr/lib/modules" / K1, snapshot / "usr/lib/modules/other")
refuse("no modules for its kernel")
os.rename(snapshot / "usr/lib/modules/other", snapshot / "usr/lib/modules" / K1)
shutil.rmtree(snapshot / b.KERNEL_COPIES)
(root / "boot/tom-previous/linux/initramfs").write_text("damaged")
refuse("neither on the EFI system partition nor in the snapshot")
(snapshot / b.STATE_PATH).unlink()
refuse("no boot chain state")
r.root_mount = lambda: ("/dev/fake", "@snapshots/3/snapshot")
refuse("running system is subvolume /@snapshots/3/snapshot")
(root / b.STATE_PATH).unlink()
refuse("not set up by tom-boot-chain")
print("ok - a rollback that cannot work is refused before anything changes")

# Subvolumes inside the root are in no snapshot: they move to the new root.
disk = Disk("nested", "limine", True)
root = disk.root
for rel in ("var/lib/machines", "var/lib/portables", "var/lib/taken", "srv/gone/data"):
    (root / rel).mkdir(parents=True)
    disk.nested.add(("@", rel))
base = disk.take_snapshot()
shutil.rmtree(disk.top / "@snapshots/1/snapshot/srv/gone")
(disk.top / "@snapshots/1/snapshot/var/lib/taken/other").write_text("x")
for rel in ("var/lib/machines", "var/lib/taken", "srv/gone/data"):
    (root / rel / "disk").write_text(rel)
go(base)
disk.restart()
kept, log = finish()
assert kept == ["srv/gone/data", "var/lib/taken"] and "keeping the subvolume @old-2" in log, (kept, log)
assert (root / "var/lib/machines/disk").read_text() == "var/lib/machines"
assert (disk.top / "@old-2/srv/gone/data/disk").is_file(), "data without a place is kept"
assert not (root / r.MARKER_REL).exists()

# A power cut right after the exchange leaves the old root under its first name.
disk = Disk("cut", "limine", True)
root = disk.root
base = disk.take_snapshot()
(root / "var/lib/machines").mkdir(parents=True)
disk.nested.add(("@", "var/lib/machines"))
(root / "var/lib/machines/disk").write_text("data")
go(base)
disk.restart()
os.rename(disk.top / "@old-2", disk.top / "@rollback")
disk.nested = {("@old-2", rel) for _name, rel in disk.nested}
assert finish() == ([], "") and (root / "var/lib/machines/disk").read_text() == "data"
assert not (disk.top / "@rollback").exists() and not (disk.top / "@old-2").exists()
print("ok - an interrupted exchange is completed at the next start")

# A marker cannot name any other subvolume.
for old in ("@home", "@old-../@home", "../x", 5):
    (root / r.MARKER_REL).write_text(json.dumps({"old": old}))
    try:
        r.finish()
    except r.RollbackError:
        continue
    raise AssertionError(old)
(root / r.MARKER_REL).write_text(json.dumps({"old": "@old-2"}))
disk.live = "@old-2"
r.live_root = lambda: root
try:
    r.finish()
except r.RollbackError as exc:
    assert "not started yet" in str(exc)
else:
    raise AssertionError("the running root must not be removed")
print("ok - data in nested subvolumes survives, and only the replaced root is removed")
PY
pass "the root and its kernel are exchanged together"

# --- command line ---------------------------------------------------------------------
tool="$PROJECT_ROOT/bin/tom-boot-rollback"
for args in "" "--finish 3" "--finish --dry-run" "0" "x"; do
  # shellcheck disable=SC2086
  if "$tool" $args >/dev/null 2>&1; then fail "must be a usage error: $args"; fi
done
if ((EUID != 0)); then
  if out=$("$tool" 3 2>&1); then fail "must need root"; fi
  assert_contains "$out" "administrator rights are needed" "without root"
fi

# --- package --------------------------------------------------------------------------
"$PROJECT_ROOT/packages/install-files.sh" tom-boot "$TMP/pkg" "$PROJECT_ROOT"
assert_file "$TMP/pkg/usr/share/tom/lib/tom/boot_rollback.py"
assert_file "$TMP/pkg/usr/bin/tom-boot-rollback"
units="$TMP/pkg/usr/lib/systemd/system"
assert_file "$units/sysinit.target.wants/tom-boot-rollback.service"
unit=$(cat "$units/tom-boot-rollback.service")
assert_contains "$unit" "ConditionPathExists=/var/lib/tom/boot/rollback.json" "only after a rollback"
assert_contains "$unit" "Before=systemd-tmpfiles-setup.service sysinit.target" "before anything uses nested subvolumes"

# --- tom update rollback ------------------------------------------------------------------
mkdir -p "$TMP/bin" "$TMP/home"
cat >"$TMP/bin/snapper" <<EOF
#!/bin/bash
echo "snapper \$*" >>"$TMP/calls"
echo '{"root": [{"number": 42, "date": "2026-12-28", "description": "x", "type": "single"}]}'
EOF
cat >"$TMP/bin/rollback" <<EOF
#!/bin/bash
echo "rollback \$*" >>"$TMP/calls"
echo "==> Building image" >&2
if [[ -e $TMP/broken ]]; then
  echo "warning: the present kernel needs attention" >&2
  echo "tom-boot-rollback: no space" >&2
  exit 1
fi
echo '{"kernels": [], "snapshot": 42, "undo": 43}'
EOF
chmod +x "$TMP/bin/snapper" "$TMP/bin/rollback"
echo '{}' >"$TMP/state.json"
update() {
  env HOME="$TMP/home" XDG_STATE_HOME="$TMP/home/state" XDG_CONFIG_HOME="$TMP/home/config" PATH="$TMP/bin:$PATH" \
    TOM_LOCALE=en LANG=C LC_ALL=C TOM_UPDATE_BOOT_STATE="$TMP/state.json" \
    TOM_UPDATE_ROLLBACK_TOOL="$TMP/bin/rollback" "$PROJECT_ROOT/bin/tom" update rollback "$@" 2>&1
}
out=$(update --yes 42)
assert_contains "$out" "Restart the computer to finish." "rollback message"
assert_contains "$out" "The system as it was is snapshot 43." "how to undo it"
assert_contains "$(cat "$TMP/calls")" "rollback --config root 42" "Tom's layout uses its own tool"
assert_not_contains "$(cat "$TMP/calls")" "snapper -c root rollback" "snapper only lists"
assert_eq "$(update --yes --json 42 | jq -c .)" '{"ok":true,"snapshot":42,"undo":43,"reboot_required":true}' "JSON"
: >"$TMP/broken"
if out=$(update --yes 42); then fail "a failed rollback must fail"; fi
assert_contains "$out" "Rolling back to snapshot 42 failed: no space" "the reason, not the build output"
assert_contains "$out" "the present kernel needs attention" "warnings are shown"
assert_eq "$(jq -c '[.status, .error]' "$TMP/home/state/tom/update-rollback.json")" '["failed","no space"]' "record"
pass "tom update rollback replaces the root on systems that Tom installed"

printf '\nS0 boot rollback checks passed.\n'
