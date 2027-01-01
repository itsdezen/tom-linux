#!/usr/bin/env python3
"""Build the live system of the Tom ISO: kernel, initramfs and squashfs root.

The live system is the Arch base image plus the packages the installer needs
(``install/live/tom-live.packages``), taken from the same offline mirror as the
installed system. It is not the installed system: that one is the root archive
``tom/root/root.tar.xz`` on the ISO (old gzip bundles still work).

The output directory holds ``vmlinuz``, ``initramfs.img``, ``root.sfs`` and
``live.json`` and is the input of ``tom-iso-build --live DIR``. The initramfs
finds the medium by its volume label, so the label is fixed here.

Building needs root on Linux of the target architecture, pacman, mkinitcpio in
the base image and mksquashfs. It never uses the network.
"""

import argparse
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
import package_set  # noqa: E402
import root_build  # noqa: E402
import target_chroot  # noqa: E402

FORMAT = 1
KIND = "tom-live-image"
FILES = {"kernel": "vmlinuz", "initramfs": "initramfs.img", "image": "root.sfs"}
LABEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$")
# Every architecture's Arch kernel can read gzip and xz; Arch Linux ARM's has no zstd.
COMPRESSIONS = ("gzip", "xz", "lz4", "zstd")
INITRAMFS_REL = "boot/initramfs-tom-live.img"
CONFIG_REL = "etc/mkinitcpio-tom-live.conf"
# Services of the base image that have no use in the installer or would open the
# machine to the network.
DISABLED_UNITS = ("sshd.service", "sshd.socket", "systemd-networkd-wait-online.service")


# Live-only documentation, headers and translations: the installer ships its
# own i18n catalogs and the live system keeps C, POSIX, English and the
# languages that have a shipped catalog.
LIVE_PRUNE = (
    "usr/share/doc", "usr/share/man", "usr/share/info", "usr/share/gtk-doc",
    "usr/share/vala", "usr/share/gir-1.0", "usr/share/help", "usr/include",
)
LIVE_BASE_LOCALES = ("C", "POSIX", "en")


class LiveBuildError(Exception):
    pass


def shipped_locales(repo=None):
    """Languages with a runtime catalog in the source tree, plus the base."""
    locales = set(LIVE_BASE_LOCALES)
    if repo:
        for path in sorted((Path(repo) / "i18n").glob("*.json")):
            if path.is_file() and path.stem:
                locales.add(path.stem)
    return locales


def prune_live_root(root, repo=None):
    """Remove content that exists only to document or translate a full system."""
    root = Path(root)
    for rel in LIVE_PRUNE:
        root_build.remove_path(root, rel)
    locales = shipped_locales(repo)
    locale_dir = root / "usr/share/locale"
    if locale_dir.is_dir() and not locale_dir.is_symlink():
        for entry in sorted(locale_dir.iterdir()):
            if not (entry.is_dir() or entry.is_symlink()):
                continue
            language = re.split(r"[_.@]", entry.name, maxsplit=1)[0]
            if language not in locales:
                root_build.remove_path(root, entry.relative_to(root).as_posix())


def read_package_list(path):
    names = []
    for raw in Path(path).read_text(encoding="utf-8").splitlines():
        name = raw.split("#", 1)[0].strip()
        if name:
            names.append(name)
    if not names:
        raise LiveBuildError(f"no live packages listed in {path}")
    return names


def make_inputs(args):
    if not LABEL_RE.match(args.label):
        raise LiveBuildError(f"invalid ISO label: {args.label!r}")
    if not Path(args.base_tar).is_file():
        raise LiveBuildError(f"base tarball not found: {args.base_tar}")
    repo = root_build.repo_root()
    source = repo / "install/live"
    output = Path(os.path.abspath(args.output))
    if output.is_symlink() or (output.exists() and not output.is_dir()):
        raise LiveBuildError(f"output is not a directory: {output}")
    if output.is_dir() and any(output.iterdir()) and not (output / "live.json").is_file():
        raise LiveBuildError(f"refusing to replace a directory that is not a live image: {output}")
    arch = root_build.PLATFORM_ARCH[args.platform]
    repo_dir, packages, signed = root_build.resolve_repository({
        "mirror": args.mirror, "platform": args.platform,
    })
    wanted = read_package_list(source / "tom-live.packages")
    if arch == "x86_64":
        try:
            installed = package_set.installed_in_tar(args.base_tar)
            wanted += ["mkinitcpio", *(["linux-tom"] if "linux-tom" in packages else
                                       package_set.missing_kernel(packages, arch, installed))]
        except package_set.PackageSetError as exc:
            raise LiveBuildError(str(exc))
    selected = root_build.resolve_packages(packages, arch, [name for name in wanted if name in packages])
    root_build.verify_package_files(repo_dir, packages, selected)
    keyring_dir = root_build.tom_keyring_dir(repo, args.keyring_dir)
    if args.keyring_dir and keyring_dir is None:
        raise LiveBuildError(f"keyring directory needs tom.gpg and tom-trusted: {args.keyring_dir}")
    return {
        "repo": repo, "source": source, "output": output, "arch": arch,
        "repo_dir": repo_dir, "packages": packages, "signed": signed,
        "selected": selected, "from_base": [name for name in wanted if name not in packages],
        "keyring_dir": keyring_dir,
        "epoch": root_build.source_date_epoch(args.source_date_epoch),
    }


def check_base_packages(root, names):
    """The base image may already carry a live package that the mirror lacks."""
    installed = set()
    for desc in (root / "var/lib/pacman/local").glob("*/desc"):
        installed.add(root_build.parse_desc(desc.read_text(encoding="utf-8")).get("NAME", [""])[0])
    missing = [name for name in names if name not in installed]
    if missing:
        raise LiveBuildError(
            "live package(s) neither in the mirror nor in the base image: " + ", ".join(missing))


def configure(root, info):
    """Turn the base image into the installer system."""
    epoch, source = info["epoch"], info["source"]

    def install(src, rel, mode):
        root_build.write_file(root, rel, src.read_text(encoding="utf-8"), mode, epoch)

    for kind in ("hooks", "install"):
        install(source / "initcpio" / kind / "tom-live", f"usr/lib/initcpio/{kind}/tom-live", 0o644)
    install(source / "mkinitcpio.conf", CONFIG_REL, 0o644)
    for name in ("tom-installer-session", "tom-installer-console"):
        install(source / name, f"usr/lib/tom-live/{name}", 0o755)
    install(info["repo"] / "install/installer/tom-installer.service",
            "etc/systemd/system/tom-installer.service", 0o644)

    def link(rel, target):
        root_build.check_parent_safe(root, rel)
        root_build.ensure_dir((root / rel).parent, 0o755, epoch)
        root_build.write_symlink(root / rel, target, epoch)

    link("etc/systemd/system/multi-user.target.wants/tom-installer.service",
         "/etc/systemd/system/tom-installer.service")
    link("etc/systemd/system/default.target", "/usr/lib/systemd/system/multi-user.target")
    # The installer owns the first console; the others are root shells. The live
    # system holds no data and its accounts have no password to log in with.
    link("etc/systemd/system/getty@tty1.service", "/dev/null")
    for unit, options in (("getty@", "--noclear - $TERM"), ("serial-getty@", "--keep-baud 115200,57600,38400,9600 - $TERM")):
        root_build.write_file(
            root, f"etc/systemd/system/{unit}.service.d/tom-live.conf",
            f"[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin root {options}\n", 0o644, epoch)
    for unit in DISABLED_UNITS:
        link(f"etc/systemd/system/{unit}", "/dev/null")
    # Not a symlink: the installer finds its library next to its own path.
    root_build.write_file(root, "usr/local/bin/tom-installer",
                          '#!/bin/sh\nexec /tom/installer/bin/tom-installer "$@"\n', 0o755, epoch)

    root_build.write_file(root, "etc/hostname", "tom-live\n", 0o644, epoch)
    root_build.write_file(root, "etc/locale.conf", "LANG=C.UTF-8\n", 0o644, epoch)
    root_build.write_file(root, "etc/fstab", "# The live system mounts its own root.\n", 0o644, epoch)
    root_build.write_file(
        root, "etc/motd",
        "Tom live system. Run tom-installer --help to install from this shell.\n", 0o644, epoch)
    root_build.write_file(root, boot_chain.SPLASH_CONFIG, boot_chain.splash_config(live=True), 0o644, epoch)
    root_build.ensure_dir(root / "tom", 0o755, epoch)


def run(command, what, env=None):
    try:
        proc = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, errors="replace", env=env)
    except OSError as exc:
        raise LiveBuildError(f"cannot run {what}: {exc}")
    if proc.returncode != 0:
        raise LiveBuildError(f"{what} failed (exit {proc.returncode}):\n{(proc.stdout or '').strip()}")
    return proc.stdout


def build_initramfs(root, kernel, epoch):
    """Run the base image's mkinitcpio for its own kernel."""
    arguments = ["-k", kernel["kver"], "-c", f"/{CONFIG_REL}", "-g", f"/{INITRAMFS_REL}"]
    env = target_chroot.safe_environment(
        dict(root_build.pacman_environment(), SOURCE_DATE_EPOCH=str(epoch)))
    if os.geteuid() == 0:
        command = target_chroot.namespace_command(root, ["chroot", str(root), "mkinitcpio", *arguments])
    else:  # hermetic tests only
        env["TOM_LIVE_ROOT"] = str(root)
        command = [root_build.arch_tool("mkinitcpio", "TOM_LIVE_MKINITCPIO"), *arguments]
    output = run(command, "mkinitcpio", env)
    # mkinitcpio also exits 0 with an image that lacks modules it was told to add.
    errors = [line for line in output.splitlines() if "ERROR:" in line]
    if errors:
        raise LiveBuildError("mkinitcpio reported errors:\n" + "\n".join(errors))
    path = root / INITRAMFS_REL
    if not path.is_file() or not path.stat().st_size:
        raise LiveBuildError("mkinitcpio produced no initramfs")
    return path


def build(args):
    info = make_inputs(args)
    output, epoch = info["output"], info["epoch"]
    if args.dry_run:
        print(f"dry-run: live system {args.label} for {args.platform} ({info['arch']}) in {output}")
        print(f"  packages: {', '.join(sorted(info['selected']))}")
        if info["from_base"]:
            print(f"  expected in the base image: {', '.join(sorted(info['from_base']))}")
        return 0
    mksquashfs = root_build.arch_tool("mksquashfs", "TOM_LIVE_MKSQUASHFS")
    output.parent.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix=f".{output.name}.staging-", dir=output.parent))
    try:
        root, result = work / "root", work / "result"
        root.mkdir(mode=0o755)
        result.mkdir(mode=0o755)
        root_build.extract_base_tar(root, args.base_tar, epoch, os.geteuid() == 0)
        check_base_packages(root, info["from_base"])
        root_build.sanitize_accounts(root, epoch)
        root_build.remove_path(root, root_build.GNUPG_REL)
        installed = root_build.install_packages_pacman(
            root, info["repo_dir"], info["packages"], info["selected"], epoch,
            keyring_dir=info["keyring_dir"], signed_mirror=info["signed"],
        )
        root_build.reset_identity(root, epoch)
        configure(root, info)
        kernel = boot_chain.discover_kernels(root)[0]
        kernel_file = root / (kernel["source"] or kernel["image"])
        if not kernel_file.is_file():
            raise LiveBuildError(f"kernel image missing in the base image: {kernel_file.relative_to(root)}")
        shutil.copyfile(kernel_file, result / FILES["kernel"])
        shutil.copyfile(build_initramfs(root, kernel, epoch), result / FILES["initramfs"])
        # The medium's own ESP carries the boot files.
        shutil.rmtree(root / "boot")
        (root / "boot").mkdir(mode=0o755)
        prune_live_root(root, info["repo"])
        root_build.normalize_mtimes(root, epoch)
        # mksquashfs refuses its time options together with SOURCE_DATE_EPOCH.
        env = {key: value for key, value in os.environ.items() if key != "SOURCE_DATE_EPOCH"}
        run([mksquashfs, str(root), str(result / FILES["image"]), "-noappend", "-no-progress",
             "-comp", args.compression, "-mkfs-time", str(epoch), "-all-time", str(epoch)],
            "mksquashfs", env)
        manifest = {
            "format": FORMAT, "kind": KIND, "label": args.label, "platform": args.platform,
            "arch": info["arch"], "kernel": kernel["kver"], "generated_at": epoch,
            "compression": args.compression, "signed_mirror": info["signed"], "packages": installed,
            "files": {},
        }
        for key, name in FILES.items():
            path = result / name
            os.chmod(path, 0o644)
            os.utime(path, (epoch, epoch))
            manifest["files"][key] = {
                "name": name, "size": path.stat().st_size, "sha256": root_build.sha256_file(path)}
        root_build.write_file(result, "live.json", json.dumps(manifest, indent=2, sort_keys=True) + "\n", 0o644, epoch)
        if output.exists():
            shutil.rmtree(output)
        os.replace(result, output)
    finally:
        root_build.refuse_mounts(work)
        shutil.rmtree(work, ignore_errors=True)
    size = manifest["files"]["image"]["size"] / (1 << 20)
    print(f"built live system {output}: label {args.label}, {args.platform} ({info['arch']}), "
          f"kernel {kernel['kver']}, {len(installed)} packages, image {size:.0f} MiB")
    return 0


def load(directory):
    """Read and check a live image directory for tom-iso-build."""
    directory = Path(directory)
    try:
        manifest = json.loads((directory / "live.json").read_text(encoding="utf-8"))
        if manifest["format"] != FORMAT or manifest["kind"] != KIND:
            raise LiveBuildError(f"not a Tom live image: {directory}")
        for key, name in FILES.items():
            entry = manifest["files"][key]
            path = directory / name
            if entry["name"] != name or path.is_symlink() or not path.is_file():
                raise LiveBuildError(f"live image file missing: {path}")
            if root_build.sha256_file(path) != entry["sha256"]:
                raise LiveBuildError(f"live image checksum mismatch: {path}")
        for key in ("label", "arch", "platform", "kernel"):
            if not isinstance(manifest[key], str):
                raise LiveBuildError(f"live image manifest has no {key}")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise LiveBuildError(f"cannot read the live image {directory}: {exc!r}")
    return manifest


def parse_args(argv):
    parser = argparse.ArgumentParser(
        prog="tom-live-build",
        description="Build the live installer system of the Tom ISO: kernel, initramfs and squashfs root.",
    )
    parser.add_argument("--base-tar", required=True, help="Arch base tarball with a kernel and mkinitcpio")
    parser.add_argument("--mirror", required=True, help="offline mirror directory with mirror.json")
    parser.add_argument("--platform", required=True, choices=root_build.PLATFORMS)
    parser.add_argument("--output", required=True, help="output directory, the input of tom-iso-build --live")
    parser.add_argument("--label", default="TOM_ARCH", help="volume label of the ISO")
    parser.add_argument("--keyring-dir", help="directory with tom.gpg/tom-trusted/tom-revoked")
    parser.add_argument("--compression", default="xz", choices=COMPRESSIONS,
                        help="squashfs compression the live kernel supports (default: xz)")
    parser.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    parser.add_argument("--dry-run", action="store_true", help="validate and print the plan only")
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    try:
        return build(args)
    except (LiveBuildError, root_build.RootBuildError, boot_chain.BootChainError,
            target_chroot.ChrootError) as exc:
        print(f"tom-live-build: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
