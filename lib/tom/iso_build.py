#!/usr/bin/env python3
"""Build (or verify) an Arch-based Tom install ISO staging tree and image.

The ISO assembles the pieces produced by earlier milestones:

  * the M3a Tom root image (``bin/tom-root-build`` output, verified by its
    ``etc/tom/image-build.json`` marker) archived deterministically as
    ``tom/root/root.tar.xz`` (Python lzma xz; ``root.tar.gz`` remains readable
    from older media);
  * the M2e offline mirror (``mirror.json`` + per-arch repository) copied to
    ``tom/mirror`` and verified against its metadata/checksums;
  * installer profile definitions (Recommended / Custom / Full) and the
    self-contained terminal installer bundle under ``tom/installer``;
  * live UEFI boot files: a systemd-boot loader entry pointing to a UKI (or a
    kernel+initramfs), or a Limine entry for ``--boot limine``;
  * the live system built by ``bin/tom-live-build`` (``--live DIR``): its kernel
    and initramfs become the boot entry and ``tom/live/root.sfs`` its root;
  * ``tom/manifest.json`` (deterministic metadata, no secrets) and
    ``tom/checksums.sha256`` covering every regular payload file.

``--fixture`` supplies deterministic stub boot payloads so the whole flow works
offline on macOS without an Arch live root; real inputs come from ``--live``, or
from ``--kernel`` + ``--initramfs`` or ``--uki``, plus ``--efi-stub``. ``--iso FILE`` additionally
builds a UEFI El Torito ISO with mtools + xorriso. ``--dry-run`` validates and
prints the plan without writing. ``--verify DIR`` and ``--verify-iso FILE``
check staging checksums and pinned ISO checksums (T9).
"""

import argparse
import gzip
import hashlib
import json
import lzma
import os
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import boot_chain  # noqa: E402
import installer_profile  # noqa: E402
import live_build  # noqa: E402
import package_set  # noqa: E402
import preflight  # noqa: E402
import repo_builder  # noqa: E402
import posix_acl  # noqa: E402
import root_build  # noqa: E402

FORMAT = 1
KIND = "tom-arch-iso"
LABEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$")
SHA_LINE_RE = re.compile(r"^([0-9a-f]{64})  (.+)$")
INSTALLER_BIN = (
    "tom-installer", "tom-root-build", "tom-boot-chain", "tom-installer-profile",
    "tom-hw-preflight", "tom-hw-platform",
)
INSTALLER_LIBS = (
    "installer.py", "installer_tui.py", "installer_profile.py", "root_build.py", "boot_chain.py",
    "choices.py", "vercmp.py", "package_set.py", "pacman_keyring.py", "posix_acl.py", "target_chroot.py",
    "repo_builder.py", "i18n.py", "preflight.py", "hw-preflight.sh",
)
# The installer reads its palette from Tom's default dark theme when bundled.
INSTALLER_THEMES = ("themes/tom-dark/theme.json",)
I18N_FILES = ("en.json", "vi.json", "schema/catalog.schema.json")
# What tom-root-build reads from its own tree when the live installer runs it.
PROVISION_FILES = (
    "install/hardware/leaves.list", "install/provisioning/tom-provision-hardware.service",
    *(f"install/{name}" for name in package_set.LIST_FILES),
    "install/installer/languages.json",
    "config/i18n/regions.json", "config/i18n/keyboards.json",
    *root_build.POWER_DEFAULT_SOURCES,
)
# Never the ISO label: the live system looks its medium up by that.
ESP_LABEL = "TOM_BOOT"
EFI_PARTITION_TYPE = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
ESP_STAGING_NAME = ".esp.img"
PROFILE_FILES = ("recommended.json", "custom.json", "full.json", "README.md")
ROOT_ARCHIVE_NAME = "root.tar.xz"
ROOT_ARCHIVE_REL = f"tom/root/{ROOT_ARCHIVE_NAME}"
# Fixed xz preset (no timestamps or environment inputs) keeps the archive
# deterministic; level 6 keeps the multi-gigabyte build time reasonable.
ROOT_ARCHIVE_XZ_PRESET = 6


class IsoBuildError(Exception):
    pass


def repo_root():
    return Path(__file__).resolve().parents[2]


def parse_epoch(value=None):
    if value is not None:
        raw = value
    else:
        raw = os.environ.get("SOURCE_DATE_EPOCH")
    if raw is None or raw == "":
        return int(time.time())
    try:
        epoch = int(raw)
    except ValueError:
        raise IsoBuildError(f"invalid SOURCE_DATE_EPOCH: {raw}")
    if epoch < 0:
        raise IsoBuildError("SOURCE_DATE_EPOCH must be non-negative")
    return epoch


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def write_bytes(base, rel, data, mode=0o644, epoch=None):
    target = base / rel
    if target.is_symlink() or target.is_dir():
        raise IsoBuildError(f"refusing to replace non-regular path: {rel}")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
    os.chmod(target, mode)
    if epoch is not None:
        os.utime(target, (epoch, epoch))


def copy_source(base, src, rel, mode, epoch=None):
    src = Path(src)
    if not src.is_file():
        raise IsoBuildError(f"required source file missing: {src}")
    target = base / rel
    if target.is_symlink() or target.is_dir():
        raise IsoBuildError(f"refusing to replace non-regular path: {rel}")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, target)
    os.chmod(target, mode)
    if epoch is not None:
        os.utime(target, (epoch, epoch))


def normalize_mtimes(path, epoch):
    if epoch is None or not path.exists():
        return
    # Files first, then directories bottom-up, so setting directory mtimes last
    # keeps the whole tree deterministic.
    entries = sorted(path.rglob("*"), key=lambda p: (p.is_dir(), str(p)), reverse=True)
    for entry in entries:
        try:
            os.utime(entry, (epoch, epoch), follow_symlinks=False)
        except (OSError, NotImplementedError):
            pass
    try:
        os.utime(path, (epoch, epoch))
    except OSError:
        pass


def load_root_manifest(root_dir):
    root = Path(root_dir)
    if not root.is_dir():
        raise IsoBuildError(f"root image directory not found: {root}")
    if root.resolve() == Path("/"):
        raise IsoBuildError("refusing to package the live root /")
    marker = root / "etc/tom/image-build.json"
    if marker.is_symlink() or not marker.is_file():
        raise IsoBuildError(
            f"root image is missing the Tom marker etc/tom/image-build.json: {root}"
        )
    try:
        manifest = json.loads(marker.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise IsoBuildError(f"cannot parse {marker}: {exc}")
    if not isinstance(manifest, dict) or manifest.get("format") != 1:
        raise IsoBuildError("root image-build.json format must be 1")
    platform = manifest.get("platform")
    if platform not in repo_builder.PLATFORMS:
        raise IsoBuildError(f"root manifest has unknown platform: {platform!r}")
    arch = manifest.get("arch")
    if arch != repo_builder.PLATFORMS[platform]:
        raise IsoBuildError(f"root manifest arch {arch!r} does not match platform {platform}")
    if manifest.get("boot_backend") not in boot_chain.BACKENDS:
        raise IsoBuildError("root manifest has an invalid boot_backend")
    profile = manifest.get("installer_profile")
    if not isinstance(profile, dict) or profile.get("profile") not in root_build.PROFILE_IDS:
        raise IsoBuildError("root manifest has an invalid installer_profile")
    if not isinstance(manifest.get("encrypted"), bool):
        raise IsoBuildError("root manifest encrypted flag must be boolean")
    if not isinstance(manifest.get("packages"), list):
        raise IsoBuildError("root manifest packages must be a list")
    for rel in ("etc/fstab", "etc/crypttab", "etc/kernel/cmdline",
                "etc/tom/install-profile.json"):
        if not (root / rel).is_file():
            raise IsoBuildError(f"root image is missing required file: {rel}")
    if manifest["boot_backend"] == "systemd-boot":
        required = ("etc/kernel/uki.conf", "boot/loader/loader.conf")
    else:
        required = ("boot/limine.conf", "etc/default/limine")
    for rel in required:
        if not (root / rel).is_file():
            raise IsoBuildError(f"root image is missing required boot file: {rel}")
    for rel in manifest.get("boot_files") or []:
        if not isinstance(rel, str) or not rel:
            raise IsoBuildError("root manifest boot_files must be relative paths")
        if rel.startswith("/") or ".." in Path(rel).parts:
            raise IsoBuildError(f"unsafe root boot_files entry: {rel!r}")
        if not (root / rel).exists():
            raise IsoBuildError(f"root image boot file listed in manifest is missing: {rel}")
    return manifest


def load_mirror(repo, mirror_dir, platform, arch, root_manifest):
    mirror = Path(mirror_dir)
    try:
        repo_dir, packages, signed = root_build.resolve_repository({
            "mirror": str(mirror), "platform": platform,
        })
        # A root of real packages needs a mirror that can install every profile on
        # top of it; test fixtures only hold the Tom packages.
        plans = [root_build.plan_packages(
            repo, packages, platform=platform, boot=root_manifest["boot_backend"],
            package_mode=root_manifest.get("packages_mode", "fixture"), profile=profile,
            installed=root_manifest.get("installed"),
        ) for profile in ("recommended", "full")]
        root_build.verify_package_files(
            repo_dir, packages, sorted({name for plan in plans for name in plan["selected"]}))
    except root_build.RootBuildError as exc:
        raise IsoBuildError(str(exc))
    # Every package recorded in the root image must come from this mirror.
    for pkg in root_manifest.get("packages") or []:
        name = pkg.get("name") if isinstance(pkg, dict) else None
        if not name or name not in packages:
            raise IsoBuildError(f"root package missing from mirror: {name!r}")
        if pkg.get("sha256") and packages[name].get("sha256") and pkg["sha256"] != packages[name]["sha256"]:
            raise IsoBuildError(f"root package checksum does not match mirror: {name}")
    manifest_path = mirror / "mirror.json"
    try:
        mirror_manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise IsoBuildError(f"cannot parse {manifest_path}: {exc}")
    entry = (mirror_manifest.get("repositories") or {}).get(arch)
    if not isinstance(entry, dict):
        raise IsoBuildError(f"mirror has no {arch} repository entry")
    return {
        "path": mirror,
        "repo_dir": repo_dir,
        "packages": packages,
        "signed": signed,
        "manifest_sha256": sha256_file(manifest_path),
        "name": mirror_manifest.get("name"),
        "db_sha256": entry.get("db_sha256"),
        "files_sha256": entry.get("files_sha256"),
        "modules": plans[1]["resolution"]["modules"],
        "missing_modules": plans[1]["module_gaps"],
        "package_count": len(packages),
        "package_names": sorted(packages.keys()),
    }


def copy_tree_normalized(src, dest, epoch=None):
    src = Path(src)
    dest = Path(dest)
    if not src.is_dir():
        raise IsoBuildError(f"directory not found: {src}")
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(src, dest, symlinks=True)
    if epoch is not None:
        normalize_mtimes(dest, epoch)


def archive_owner(root, root_manifest):
    """Return a function mapping (rel, stat) to the archived uid and gid.

    A root assembled as root carries its real owners. An unprivileged build
    has everything owned by the builder, so only the home owner is known.
    """
    if (root_manifest or {}).get("ownership") == "root":
        return lambda rel, info: (info.st_uid, info.st_gid)
    homes = []
    passwd = root / "etc/passwd"
    for line in passwd.read_text(encoding="utf-8").splitlines() if passwd.is_file() else []:
        parts = line.split(":")
        if len(parts) >= 6 and parts[5].startswith("/home/") and parts[2].isdigit() and parts[3].isdigit():
            homes.append((parts[5].strip("/"), int(parts[2]), int(parts[3])))

    def owner(rel, _info):
        for home, uid, gid in homes:
            if rel == home or rel.startswith(home + "/"):
                return uid, gid
        return 0, 0
    return owner


def write_root_archive(root_dir, out_path, epoch, root_manifest=None):
    """Archive the root with owners, special mode bits, hardlinks and xattrs.

    ``.xz`` (the ISO format) uses Python lzma with CHECK_CRC64 and a fixed
    preset; ``.gz`` is kept only for readability of old fixtures/callers.
    """
    root = Path(root_dir)
    out_path = Path(out_path)
    if out_path.suffix not in (".xz", ".gz"):
        raise IsoBuildError(f"root archive must end in .xz or .gz: {out_path}")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    owner = archive_owner(root, root_manifest)
    entries = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        filenames.sort()
        current = Path(dirpath)
        rel_dir = current.relative_to(root).as_posix()
        if rel_dir != ".":
            entries.append((rel_dir, "dir", current))
        for name in filenames + [d for d in dirnames if (current / d).is_symlink()]:
            path = current / name
            rel = path.relative_to(root).as_posix()
            if path.is_symlink():
                entries.append((rel, "sym", path))
            elif path.is_file():
                entries.append((rel, "file", path))
            else:
                raise IsoBuildError(f"unsupported special file in root image: {rel}")
    entries.sort(key=lambda item: item[0])
    archived_inodes = {}
    # A real root has gigabytes, so nothing here holds more than one block.
    with open(out_path, "wb") as out:
        if out_path.suffix == ".xz":
            preset = int(os.environ.get("TOM_ROOT_ARCHIVE_XZ_PRESET", ROOT_ARCHIVE_XZ_PRESET))
            compressor = lzma.LZMAFile(
                out, mode="wb", format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC64,
                preset=preset,
            )
        else:
            compressor = gzip.GzipFile(
                filename="", mode="wb", compresslevel=9, fileobj=out, mtime=epoch
            )
        with compressor, tarfile.open(
            fileobj=compressor, mode="w", format=tarfile.PAX_FORMAT
        ) as tar:
            for rel, kind, path in entries:
                status = path.lstat()
                info = tarfile.TarInfo(rel)
                info.uid, info.gid = owner(rel, status)
                info.uname = "root" if info.uid == 0 else ""
                info.gname = "root" if info.gid == 0 else ""
                info.mtime = epoch
                info.mode = 0o777 if kind == "sym" else stat.S_IMODE(status.st_mode)
                if kind != "sym":
                    info.pax_headers = {
                        f"SCHILY.xattr.{name}": value.decode("utf-8", "surrogateescape")
                        for name, value in sorted(root_build.read_xattrs(path).items())
                    }
                    try:
                        info.pax_headers.update(root_build.read_acls(path))
                    except posix_acl.AclError as exc:
                        raise IsoBuildError(f"cannot archive ACL of {rel}: {exc}")
                if kind == "dir":
                    info.type = tarfile.DIRTYPE
                    tar.addfile(info)
                elif kind == "sym":
                    info.type = tarfile.SYMTYPE
                    info.linkname = os.readlink(path)
                    tar.addfile(info)
                elif (status.st_dev, status.st_ino) in archived_inodes:
                    info.type = tarfile.LNKTYPE
                    info.linkname = archived_inodes[(status.st_dev, status.st_ino)]
                    info.pax_headers = {}
                    tar.addfile(info)
                else:
                    info.type = tarfile.REGTYPE
                    info.size = status.st_size
                    if status.st_nlink > 1:
                        archived_inodes[(status.st_dev, status.st_ino)] = rel
                    with open(path, "rb") as handle:
                        tar.addfile(info, handle)
    os.chmod(out_path, 0o644)
    if epoch is not None:
        os.utime(out_path, (epoch, epoch))
    return {"sha256": sha256_file(out_path), "size": out_path.stat().st_size}


def write_boot_files(iso_tree, args, root_manifest, epoch):
    arch = root_manifest["arch"]
    platform = root_manifest["platform"]
    boot = args.boot or root_manifest["boot_backend"]
    if boot not in boot_chain.BACKENDS:
        raise IsoBuildError(f"unknown boot backend: {boot!r}")
    if boot != root_manifest["boot_backend"]:
        raise IsoBuildError(
            f"boot backend {boot!r} does not match root image boot backend "
            f"{root_manifest['boot_backend']!r}"
        )
    efi_name = "BOOTX64.EFI" if arch == "x86_64" else "BOOTAA64.EFI"
    cmdline = "quiet loglevel=3 " + ("console=ttyS0" if arch == "x86_64" else "console=ttyAMA0")
    if args.live:
        # The last console is /dev/console: messages belong on the screen.
        cmdline = (f"tom_live={args.label or 'TOM_ARCH'} {cmdline} "
                   f"{' '.join(boot_chain.SPLASH_TOKENS)} console=tty0")
        if arch == "x86_64":
            # The live system has no graphics firmware. Without it some drivers take
            # the screen and leave it black; the firmware's own picture always works.
            cmdline += " nomodeset"
    boot_files = {}

    def put(rel, data, mode=0o644):
        write_bytes(iso_tree, rel, data, mode, epoch)
        boot_files[rel] = data if isinstance(data, bytes) else data.encode("utf-8")

    # EFI stub
    if args.efi_stub:
        stub_path = Path(args.efi_stub)
        if not stub_path.is_file():
            raise IsoBuildError(f"EFI stub not found: {stub_path}")
        efi_data = stub_path.read_bytes()
    elif args.fixture:
        efi_data = f"MZ fixture Tom EFI stub {arch} {platform}\n".encode("utf-8")
    else:
        raise IsoBuildError("--efi-stub FILE is required for a real Arch ISO (or use --fixture)")
    put(f"EFI/BOOT/{efi_name}", efi_data, 0o644)

    kind = None
    if args.uki:
        if boot != "systemd-boot":
            raise IsoBuildError("Limine live boot uses --kernel and --initramfs, not --uki")
        if args.kernel or args.initramfs:
            raise IsoBuildError("--uki cannot be combined with --kernel/--initramfs")
        src = Path(args.uki)
        if not src.is_file():
            raise IsoBuildError(f"UKI not found: {src}")
        put("EFI/Linux/tom-live.efi", src.read_bytes(), 0o644)
        kind = "uki"
    elif args.kernel or args.initramfs:
        if not (args.kernel and args.initramfs):
            raise IsoBuildError("--kernel and --initramfs must be provided together")
        for label, src_value, rel in (
            ("kernel", args.kernel, "boot/vmlinuz-tom"),
            ("initramfs", args.initramfs, "boot/initramfs-tom.img"),
        ):
            src = Path(src_value)
            if not src.is_file():
                raise IsoBuildError(f"{label} not found: {src}")
            put(rel, src.read_bytes(), 0o644)
        kind = "kernel-initramfs"
    elif args.fixture:
        if boot == "systemd-boot":
            put("EFI/Linux/tom-live.efi", f"fixture Tom UKI {arch} {platform}\n".encode("utf-8"), 0o644)
            kind = "uki"
        else:
            put("boot/vmlinuz-tom", f"fixture Tom kernel {arch} {platform}\n".encode("utf-8"), 0o644)
            put("boot/initramfs-tom.img", f"fixture Tom initramfs {arch} {platform}\n".encode("utf-8"), 0o644)
            kind = "kernel-initramfs"
    else:
        raise IsoBuildError("provide --uki FILE or both --kernel FILE and --initramfs FILE (or use --fixture)")

    entry_path = None
    if boot == "systemd-boot":
        put(
            "loader/loader.conf",
            "# Generated by tom-iso-build.\n"
            "default tom-live.conf\n"
            "timeout 5\n"
            "console-mode max\n"
            "editor no\n",
        )
        if kind == "uki":
            entry = (
                "title Tom Live Installer\n"
                "linux /EFI/Linux/tom-live.efi\n"
            )
        else:
            entry = (
                "title Tom Live Installer\n"
                "linux /boot/vmlinuz-tom\n"
                "initrd /boot/initramfs-tom.img\n"
                f"options {cmdline}\n"
            )
        entry_path = "loader/entries/tom-live.conf"
        put(entry_path, entry)
    else:
        if kind == "uki":
            raise IsoBuildError("Limine live boot does not support --uki; use --kernel/--initramfs")
        entry_path = "boot/limine.conf"
        put(
            entry_path,
            "# Generated by tom-iso-build.\n"
            "timeout: 5\n"
            "default_entry: 1\n"
            "editor_enabled: no\n"
            "\n"
            "/Tom Live Installer\n"
            "    protocol: linux\n"
            "    path: boot():/boot/vmlinuz-tom\n"
            f"    kernel_cmdline: {cmdline}\n"
            "    module_path: boot():/boot/initramfs-tom.img\n",
        )

    return {
        "backend": boot,
        "kind": kind,
        "efi": f"EFI/BOOT/{efi_name}",
        "uki": "EFI/Linux/tom-live.efi" if kind == "uki" else None,
        "kernel": "boot/vmlinuz-tom" if kind == "kernel-initramfs" else None,
        "initramfs": "boot/initramfs-tom.img" if kind == "kernel-initramfs" else None,
        "entry": entry_path,
        "files": sorted(boot_files.keys()),
    }, boot_files


def build_esp_image(boot_tree, boot_files, label, size_mb, epoch, image_path):
    tools = {}
    for tool in ("mformat", "mmd", "mcopy"):
        path = shutil.which(tool)
        if not path:
            raise IsoBuildError(f"{tool} not found (install mtools to build the ISO ESP image)")
        tools[tool] = path
    content_size = sum(len(data) for data in boot_files.values())
    if size_mb is None:
        # FAT32 needs room for its tables and cluster rounding; 64 MiB is the
        # minimum (enough for fixtures), and larger payloads get 3% + 4 MiB.
        size_mb = max(64, content_size * 103 // 100 // (1024 * 1024) + 4)
    size = size_mb * 1024 * 1024
    if content_size + 1024 * 1024 > size:
        raise IsoBuildError(
            f"ESP image size {size_mb} MiB is too small for {content_size} bytes of boot files "
            "(increase --esp-size-mb)"
        )
    image_path = Path(image_path)
    image_path.parent.mkdir(parents=True, exist_ok=True)
    with open(image_path, "wb") as handle:
        handle.truncate(size)
    serial = int(sha256_bytes(f"{label}:{size_mb}".encode())[:8], 16) & 0x7FFFFFFF
    serial = serial or 1
    commands = [
        [tools["mformat"], "-i", str(image_path), "-F", "-N", f"0x{serial:08x}", "-v", ESP_LABEL, "::"],
    ]
    dirs = sorted({str(Path(rel).parent) for rel in boot_files} | set(
        str(parent) for rel in boot_files for parent in Path(rel).parents if str(parent) != "."
    ))
    # Create directory hierarchy shallow-to-deep (mformat already creates root).
    unique_dirs = sorted({d for d in dirs if d not in ("", ".")}, key=lambda p: (len(Path(p).parts), p))
    created = set()
    for rel_dir in unique_dirs:
        parts = Path(rel_dir).parts
        for depth in range(1, len(parts) + 1):
            sub = "/".join(parts[:depth])
            if sub in created:
                continue
            created.add(sub)
            commands.append([tools["mmd"], "-i", str(image_path), f"::/{sub}"])
    for rel in sorted(boot_files):
        local = Path(boot_tree) / rel
        commands.append([tools["mcopy"], "-o", "-i", str(image_path), str(local), f"::/{rel}"])
    for command in commands:
        proc = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if proc.returncode != 0:
            raise IsoBuildError(
                f"{Path(command[0]).name} failed while building the ESP image: "
                + (proc.stderr.strip() or proc.stdout.strip() or f"exit {proc.returncode}")
            )
    if epoch is not None:
        try:
            os.utime(image_path, (epoch, epoch))
        except OSError:
            pass
    return sha256_file(image_path), size_mb


def checksum_tree(iso_tree):
    iso_tree = Path(iso_tree)
    lines = []
    for path in sorted(iso_tree.rglob("*"), key=lambda p: p.relative_to(iso_tree).as_posix()):
        if path.is_symlink() or not path.is_file():
            continue
        rel = path.relative_to(iso_tree).as_posix()
        if rel == "tom/checksums.sha256":
            continue
        lines.append(f"{sha256_file(path)}  {rel}")
    return "\n".join(lines) + ("\n" if lines else "")


def build_iso_image(iso_tree, iso_out, label, epoch=None, esp_image=None):
    xorriso = shutil.which("xorriso")
    if not xorriso:
        raise IsoBuildError("xorriso not found (install xorriso to build the ISO image)")
    if not esp_image or not Path(esp_image).is_file():
        raise IsoBuildError("--iso needs the ESP image built outside the ISO tree")
    iso_out = Path(iso_out)
    iso_out.parent.mkdir(parents=True, exist_ok=True)
    tmp_iso = iso_out.parent / f".{iso_out.name}.staging-{os.getpid()}"
    if tmp_iso.exists():
        tmp_iso.unlink()
    # El Torito starts the ISO from optical drives and virtual machines. The same
    # ESP as a GPT partition starts it from a USB stick it was written to.
    command = [
        xorriso, "-as", "mkisofs", "-iso-level", "3", "-r", "-J", "-V", label,
        "-partition_offset", "16",
        "-append_partition", "2", EFI_PARTITION_TYPE, str(esp_image),
        "-appended_part_as_gpt",
        "-e", "--interval:appended_partition_2:all::", "-no-emul-boot",
        "-o", str(tmp_iso), str(iso_tree),
    ]
    env = dict(os.environ)
    if epoch is not None:
        env["SOURCE_DATE_EPOCH"] = str(epoch)  # volume dates and GPT GUIDs
    try:
        proc = subprocess.run(
            command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
        if proc.returncode != 0:
            raise IsoBuildError(
                "xorriso failed to build the ISO: "
                + (proc.stderr.strip() or proc.stdout.strip() or f"exit {proc.returncode}")
            )
        check = subprocess.run(
            [xorriso, "-indev", str(tmp_iso), "-report_el_torito", "plain"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        if check.returncode != 0 or "UEFI" not in check.stdout:
            raise IsoBuildError("generated ISO is not UEFI El Torito bootable")
        os.replace(tmp_iso, iso_out)
        if epoch is not None:
            try:
                os.utime(iso_out, (epoch, epoch))
            except OSError:
                pass
        digest = sha256_file(iso_out)
        sidecar = Path(str(iso_out) + ".sha256")
        sidecar.write_text(f"{digest}  {iso_out.name}\n", encoding="utf-8")
        os.chmod(sidecar, 0o644)
        if epoch is not None:
            os.utime(sidecar, (epoch, epoch))
        return {"path": str(iso_out), "sha256": digest, "sidecar": str(sidecar)}
    finally:
        if tmp_iso.exists():
            tmp_iso.unlink()


def use_live_image(args, root, root_manifest):
    """Take the boot payload from a tom-live-build directory."""
    if args.fixture or args.uki or args.kernel or args.initramfs:
        raise IsoBuildError("--live cannot be combined with --fixture, --uki, --kernel or --initramfs")
    try:
        live = live_build.load(args.live)
    except live_build.LiveBuildError as exc:
        raise IsoBuildError(str(exc))
    if live["arch"] != root_manifest["arch"]:
        raise IsoBuildError(f"live image is {live['arch']}, root image is {root_manifest['arch']}")
    label = args.label or "TOM_ARCH"
    if live["label"] != label:
        raise IsoBuildError(f"live image was built for the label {live['label']!r}, the ISO has {label!r}")
    directory = Path(args.live)
    args.kernel = str(directory / live_build.FILES["kernel"])
    args.initramfs = str(directory / live_build.FILES["initramfs"])
    if not args.efi_stub:
        source = boot_chain.bootloader_files(root_manifest["boot_backend"], root_manifest["arch"])[0][0]
        path = Path(root) / source
        if path.is_symlink() or not path.is_file():
            raise IsoBuildError(f"boot loader missing in the root image: /{source} (use --efi-stub FILE)")
        args.efi_stub = str(path)
    return live


def validate_installer_assets(repo):
    profiles = installer_profile.list_profiles(repo)
    profile_ids = sorted(p["id"] for p in profiles)
    for required in root_build.PROFILE_IDS:
        if required not in profile_ids:
            raise IsoBuildError(f"installer profile missing: {required}")
    defaults = [p["id"] for p in profiles if p.get("default")]
    if defaults != ["recommended"]:
        raise IsoBuildError("recommended must be the single default installer profile")
    profiles_src = repo / "install/profiles"
    for name in PROFILE_FILES:
        if not (profiles_src / name).is_file():
            raise IsoBuildError(f"installer profile asset missing: install/profiles/{name}")
    installer_src = repo / "install/installer"
    if not (installer_src / "tom-installer.service").is_file():
        raise IsoBuildError("installer service missing: install/installer/tom-installer.service")
    for rel in [f"bin/{name}" for name in INSTALLER_BIN]:
        if not (repo / rel).is_file():
            raise IsoBuildError(f"installer bundle source missing: {rel}")
    for rel in [f"lib/tom/{name}" for name in INSTALLER_LIBS]:
        if not (repo / rel).is_file():
            raise IsoBuildError(f"installer bundle source missing: {rel}")
    for rel in [f"i18n/{name}" for name in I18N_FILES]:
        if not (repo / rel).is_file():
            raise IsoBuildError(f"installer bundle source missing: {rel}")
    for rel in PROVISION_FILES:
        if not (repo / rel).is_file():
            raise IsoBuildError(f"installer bundle source missing: {rel}")
    return profiles, profile_ids, profiles_src, installer_src


def prepare_info(args):
    repo = repo_root()
    root = Path(args.root)
    root_manifest = load_root_manifest(root)
    platform = args.platform or root_manifest["platform"]
    if platform not in repo_builder.PLATFORMS:
        raise IsoBuildError(f"unknown platform: {platform!r}")
    if platform != root_manifest["platform"]:
        raise IsoBuildError(
            f"platform {platform!r} does not match root image platform {root_manifest['platform']!r}"
        )
    arch = repo_builder.PLATFORMS[platform]
    if arch != root_manifest["arch"]:
        raise IsoBuildError(f"platform {platform} maps to {arch}, root image is {root_manifest['arch']}")
    boot = args.boot or root_manifest["boot_backend"]
    if boot not in boot_chain.BACKENDS:
        raise IsoBuildError(f"unknown boot backend: {boot!r}")
    if boot != root_manifest["boot_backend"]:
        raise IsoBuildError(
            f"boot backend {boot!r} does not match root image boot backend "
            f"{root_manifest['boot_backend']!r}"
        )
    label = args.label or "TOM_ARCH"
    if not LABEL_RE.match(label) or label == ESP_LABEL:
        raise IsoBuildError(f"invalid ISO label: {label!r}")
    if args.esp_size_mb is not None and args.esp_size_mb <= 0:
        raise IsoBuildError("--esp-size-mb must be positive")
    mirror_info = load_mirror(repo, args.mirror, platform, arch, root_manifest)
    profiles, profile_ids, profiles_src, installer_src = validate_installer_assets(repo)
    live = use_live_image(args, root, root_manifest) if args.live else None
    # Validate real inputs early (also for --dry-run) unless fixture supplies stubs.
    if not args.fixture:
        if not args.efi_stub or not Path(args.efi_stub).is_file():
            raise IsoBuildError("--efi-stub FILE is required for a real Arch ISO (or use --fixture)")
        if args.uki:
            if boot != "systemd-boot":
                raise IsoBuildError("Limine live boot uses --kernel and --initramfs, not --uki")
            if args.kernel or args.initramfs:
                raise IsoBuildError("--uki cannot be combined with --kernel/--initramfs")
            if not Path(args.uki).is_file():
                raise IsoBuildError(f"UKI not found: {args.uki}")
        elif args.kernel or args.initramfs:
            if not (args.kernel and args.initramfs):
                raise IsoBuildError("--kernel and --initramfs must be provided together")
            for label_name, value in (("kernel", args.kernel), ("initramfs", args.initramfs)):
                if not Path(value).is_file():
                    raise IsoBuildError(f"{label_name} not found: {value}")
        else:
            raise IsoBuildError("provide --uki FILE or both --kernel FILE and --initramfs FILE (or use --fixture)")
    return {
        "repo": repo,
        "root": root,
        "root_manifest": root_manifest,
        "platform": platform,
        "arch": arch,
        "boot": boot,
        "label": label,
        "epoch": parse_epoch(args.source_date_epoch),
        "mirror_info": mirror_info,
        "profiles": profiles,
        "profile_ids": profile_ids,
        "profiles_src": profiles_src,
        "installer_src": installer_src,
        "live": live,
    }


def populate_tree(stage, args, info):
    iso = stage / "iso"
    epoch = info["epoch"]
    arch = info["arch"]
    root_manifest = info["root_manifest"]
    mirror_info = info["mirror_info"]
    iso.mkdir(parents=True, exist_ok=True)

    # Root image archive + copy of its build manifest.
    root_archive = write_root_archive(
        info["root"], iso / ROOT_ARCHIVE_REL, epoch, root_manifest
    )
    root_manifest_bytes = (
        json.dumps(root_manifest, indent=2, sort_keys=True) + "\n"
    ).encode("utf-8")
    write_bytes(iso, "tom/root/image-build.json", root_manifest_bytes, 0o644, epoch)

    # Offline mirror payload.
    copy_tree_normalized(mirror_info["path"], iso / "tom/mirror", epoch)

    # Profile definitions (top-level copy for inspection and installer bundle).
    for name in PROFILE_FILES:
        copy_source(iso, info["profiles_src"] / name, f"tom/profiles/{name}", 0o644, epoch)

    # Self-contained installer bundle (same layout as the repo checkout).
    for name in INSTALLER_BIN:
        copy_source(iso, info["repo"] / "bin" / name, f"tom/installer/bin/{name}", 0o755, epoch)
    for name in INSTALLER_LIBS:
        copy_source(iso, info["repo"] / "lib/tom" / name, f"tom/installer/lib/tom/{name}", 0o644, epoch)
    for rel in INSTALLER_THEMES:
        copy_source(iso, info["repo"] / rel, f"tom/installer/{rel}", 0o644, epoch)
    # The live installer initializes the target's pacman keyring from these.
    keyring_dir = root_build.tom_keyring_dir(info["repo"], args.keyring_dir)
    if keyring_dir is None:
        raise IsoBuildError(f"Tom pacman keyring not found: {args.keyring_dir or 'packages/tom-keyring'}")
    for name in root_build.KEYRING_FILES:
        if (keyring_dir / name).is_file():
            copy_source(
                iso, keyring_dir / name,
                f"tom/installer/packages/tom-keyring/{name}", 0o644, epoch,
            )
    for name in I18N_FILES:
        copy_source(iso, info["repo"] / "i18n" / name, f"tom/installer/i18n/{name}", 0o644, epoch)
    for name in PROFILE_FILES:
        copy_source(
            iso, info["profiles_src"] / name,
            f"tom/installer/install/profiles/{name}", 0o644, epoch,
        )
    for rel in PROVISION_FILES:
        copy_source(iso, info["repo"] / rel, f"tom/installer/{rel}", 0o644, epoch)
    for path in sorted((info["repo"] / "modules").glob("*/module.json")):
        copy_source(iso, path, f"tom/installer/modules/{path.parent.name}/module.json", 0o644, epoch)
    for path in sorted(info["installer_src"].iterdir(), key=lambda p: p.name):
        if path.is_file():
            mode = 0o755 if os.access(path, os.X_OK) else 0o644
            copy_source(iso, path, f"tom/installer/install/installer/{path.name}", mode, epoch)
    copy_source(
        iso, info["installer_src"] / "tom-installer.service",
        "etc/systemd/system/tom-installer.service", 0o644, epoch,
    )
    wants = iso / "etc/systemd/system/multi-user.target.wants"
    wants.mkdir(parents=True, exist_ok=True)
    link = wants / "tom-installer.service"
    if link.exists() or link.is_symlink():
        link.unlink()
    os.symlink("/etc/systemd/system/tom-installer.service", link)
    if epoch is not None:
        try:
            os.utime(link, (epoch, epoch), follow_symlinks=False)
        except (OSError, NotImplementedError):
            pass

    if info["live"]:
        copy_source(iso, Path(args.live) / live_build.FILES["image"], "tom/live/root.sfs", 0o644, epoch)

    # Boot payload + entries/UKI. The boot payload is staged separately so the
    # appended ESP image is never stored inside the ISO filesystem.
    boot_stage = stage / ".boot"
    boot_info, boot_files = write_boot_files(boot_stage, args, root_manifest, epoch)
    iso_boot_files = sorted(boot_files)
    if args.iso:
        efi_sha, esp_size_mb = build_esp_image(
            boot_stage, boot_files, info["label"], args.esp_size_mb, epoch,
            stage / ESP_STAGING_NAME,
        )
        boot_info["efi_image"] = None
        boot_info["efi_image_sha256"] = efi_sha
        boot_info["esp_size_mb"] = esp_size_mb
        if boot_info["kind"] == "kernel-initramfs":
            # El Torito boots the appended ESP; the large kernel/initramfs do
            # not need a second copy in the ISO root.
            omit = {boot_info["kernel"], boot_info["initramfs"]}
            iso_boot_files = [rel for rel in iso_boot_files if rel not in omit]
    boot_info["iso_files"] = iso_boot_files
    for rel in iso_boot_files:
        write_bytes(iso, rel, boot_files[rel], 0o644, epoch)
    shutil.rmtree(boot_stage, ignore_errors=True)

    manifest = {
        "format": FORMAT,
        "kind": KIND,
        "label": info["label"],
        "generated_at": epoch,
        "platform": info["platform"],
        "arch": arch,
        "boot_backend": info["boot"],
        "encrypted": root_manifest["encrypted"],
        "root": {
            "archive": ROOT_ARCHIVE_REL,
            "sha256": root_archive["sha256"],
            "size": root_archive["size"],
            "manifest": "tom/root/image-build.json",
            "manifest_sha256": sha256_bytes(root_manifest_bytes),
            "platform": root_manifest["platform"],
            "arch": root_manifest["arch"],
            "image_profile": root_manifest.get("image_profile"),
            "installer_profile": root_manifest["installer_profile"],
            "packages": sorted(
                p.get("name") for p in root_manifest.get("packages", []) if isinstance(p, dict)
            ),
            "deferred_steps": root_manifest.get("deferred_steps", 0),
        },
        "mirror": {
            "path": "tom/mirror",
            "name": mirror_info["name"],
            "platform": info["platform"],
            "arch": arch,
            "db_sha256": mirror_info["db_sha256"],
            "files_sha256": mirror_info["files_sha256"],
            "signed": mirror_info["signed"],
            "packages": mirror_info["package_count"],
            "package_names": mirror_info["package_names"],
            "mirror_sha256": mirror_info["manifest_sha256"],
        },
        "profiles": {
            "path": "tom/profiles",
            "ids": info["profile_ids"],
            "default": "recommended",
            # What the installer can offer from this medium's mirror.
            "modules": mirror_info["modules"],
            "missing_modules": mirror_info["missing_modules"],
        },
        "installer": {
            "path": "tom/installer/bin/tom-installer",
            "service": "etc/systemd/system/tom-installer.service",
            "kmscon": True,
            "config_example": "tom/installer/install/installer/install-config.example.json",
        },
        "boot": boot_info,
        "checksums": "tom/checksums.sha256",
    }
    if info["live"]:
        manifest["live"] = {
            "image": "tom/live/root.sfs",
            "sha256": info["live"]["files"]["image"]["sha256"],
            "size": info["live"]["files"]["image"]["size"],
            "kernel": info["live"]["kernel"],
        }
    write_bytes(iso, "tom/manifest.json", json.dumps(manifest, indent=2, sort_keys=True) + "\n", 0o644, epoch)
    checksums = checksum_tree(iso)
    write_bytes(iso, "tom/checksums.sha256", checksums, 0o644, epoch)
    normalize_mtimes(iso, epoch)
    return iso, manifest


def print_plan(args, info):
    print(f"dry-run: Tom Arch ISO {info['label']} for {info['platform']} ({info['arch']})")
    profile = info["root_manifest"]["installer_profile"]
    print(
        f"  root: {info['root']} (profile {profile.get('profile')}, "
        f"{len(info['root_manifest'].get('packages', []))} packages, "
        f"encrypted: {'yes' if info['root_manifest']['encrypted'] else 'no'})"
    )
    mirror = info["mirror_info"]
    print(
        f"  mirror: {mirror['path']} ({mirror['package_count']} packages, "
        f"signed: {'yes' if mirror['signed'] else 'no'})"
    )
    print(f"  modules: {', '.join(mirror['modules']) or 'none'}")
    for module_id, names in mirror["missing_modules"].items():
        print(f"  module left out: {module_id} (the mirror lacks {', '.join(names)})")
    print(f"  boot: {info['boot']} (fixture: {'yes' if args.fixture else 'no'})")
    print(f"  profiles: {', '.join(info['profile_ids'])} (default recommended)")
    print(f"  output: {Path(args.output).resolve()}/iso")
    print(f"  iso: {args.iso or 'no (staging tree only)'}")
    print(
        "  payload: root archive, offline mirror, profiles, terminal installer, "
        "EFI stub and live boot entry"
    )


def check_output_path(out_dir):
    if out_dir.resolve() == Path("/"):
        raise IsoBuildError("refusing to write ISO output into /")
    if out_dir.exists():
        if not out_dir.is_dir():
            raise IsoBuildError(f"output exists and is not a directory: {out_dir}")
        if any(out_dir.iterdir()):
            marker = out_dir / "iso/tom/manifest.json"
            if marker.is_symlink() or not marker.is_file():
                raise IsoBuildError(
                    f"refusing to overwrite non-empty output without Tom ISO marker: {out_dir}"
                )


def cmd_build(args):
    if not args.root:
        raise IsoBuildError("--root DIR is required")
    if not args.mirror:
        raise IsoBuildError("--mirror DIR is required")
    if not args.output:
        raise IsoBuildError("--output DIR is required")
    info = prepare_info(args)
    if args.dry_run:
        print_plan(args, info)
        return 0
    out_dir = Path(os.path.abspath(args.output))
    check_output_path(out_dir)
    parent = out_dir.parent
    parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix=f".{out_dir.name}.staging-", dir=parent))
    iso_out = Path(args.iso) if args.iso else None
    if iso_out is not None and iso_out.resolve() == Path("/"):
        raise IsoBuildError("refusing to write ISO image into /")
    backup = None
    try:
        iso_tree, manifest = populate_tree(stage, args, info)
        iso_result = None
        if iso_out is not None:
            iso_result = build_iso_image(
                iso_tree, iso_out, info["label"], info["epoch"], stage / ESP_STAGING_NAME
            )
            (stage / ESP_STAGING_NAME).unlink(missing_ok=True)
        if out_dir.exists():
            backup = parent / f".{out_dir.name}.old-{os.getpid()}"
            if backup.exists():
                shutil.rmtree(backup)
            os.replace(out_dir, backup)
        try:
            os.replace(stage, out_dir)
        except OSError:
            if backup is not None and backup.exists():
                os.replace(backup, out_dir)
            raise
        if backup is not None:
            shutil.rmtree(backup)
    except Exception:
        if stage.exists():
            shutil.rmtree(stage, ignore_errors=True)
        raise
    print(f"built ISO staging tree {out_dir / 'iso'} ({manifest['platform']}/{manifest['arch']})")
    print(
        f"  boot: {manifest['boot']['backend']} ({manifest['boot']['kind']}), "
        f"entry {manifest['boot']['entry']}"
    )
    print(
        f"  root: {manifest['root']['archive']} sha256 {manifest['root']['sha256'][:12]}..., "
        f"mirror: {manifest['mirror']['packages']} packages"
    )
    if iso_result is not None:
        print(f"  iso: {iso_result['path']} sha256 {iso_result['sha256']}")
    return 0


def safe_rel_path(rel):
    if not rel or rel.startswith("/") or "\\" in rel or "\x00" in rel:
        raise IsoBuildError(f"unsafe checksum path: {rel!r}")
    parts = Path(rel).parts
    if not parts or any(part in ("", ".", "..") for part in parts):
        raise IsoBuildError(f"unsafe checksum path: {rel!r}")
    return rel


def verify_stage(stage_dir):
    stage = Path(stage_dir)
    iso = stage / "iso"
    if not iso.is_dir():
        iso = stage
    manifest_path = iso / "tom/manifest.json"
    checksums_path = iso / "tom/checksums.sha256"
    if not manifest_path.is_file() or not checksums_path.is_file():
        raise IsoBuildError(f"not a Tom ISO staging tree: {stage}")
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise IsoBuildError(f"cannot parse manifest: {exc}")
    if manifest.get("format") != FORMAT or manifest.get("kind") != KIND:
        raise IsoBuildError("manifest format/kind mismatch")
    verified = set()
    for line in checksums_path.read_text(encoding="utf-8").splitlines():
        if not line:
            continue
        match = SHA_LINE_RE.match(line)
        if not match:
            raise IsoBuildError(f"malformed checksum line: {line!r}")
        expected, rel_raw = match.groups()
        rel = safe_rel_path(rel_raw)
        if rel in verified:
            raise IsoBuildError(f"duplicate checksum entry: {rel}")
        target = iso / rel
        if target.is_symlink() or not target.is_file():
            raise IsoBuildError(f"checksummed file missing or not regular: {rel}")
        actual = sha256_file(target)
        if actual != expected:
            raise IsoBuildError(f"checksum mismatch for {rel}")
        verified.add(rel)
    actual_files = set()
    for path in sorted(iso.rglob("*")):
        rel = path.relative_to(iso).as_posix()
        if path.is_symlink():
            target = os.readlink(path)
            if os.path.isabs(target):
                normalized = os.path.normpath(target.lstrip("/"))
            else:
                normalized = os.path.normpath(os.path.join(str(Path(rel).parent), target))
            if normalized == ".." or normalized.startswith("../"):
                raise IsoBuildError(f"unsafe symlink in ISO tree: {rel} -> {target}")
            continue
        if path.is_file():
            if rel == "tom/checksums.sha256":
                continue
            actual_files.add(rel)
    missing = sorted(actual_files - verified)
    if missing:
        raise IsoBuildError("unlisted file(s) in ISO tree: " + ", ".join(missing[:5]))
    extra = sorted(verified - actual_files - {"tom/checksums.sha256"})
    if extra:
        raise IsoBuildError("checksummed file(s) not present: " + ", ".join(extra[:5]))
    print(f"ok - verified {iso} ({len(verified)} files)")
    return 0


def verify_iso(iso_value):
    iso_path = Path(iso_value)
    if not iso_path.is_file():
        raise IsoBuildError(f"ISO not found: {iso_path}")
    sidecar = Path(str(iso_path) + ".sha256")
    if not sidecar.is_file():
        raise IsoBuildError(f"ISO checksum sidecar missing: {sidecar}")
    lines = [line for line in sidecar.read_text(encoding="utf-8").splitlines() if line.strip()]
    if len(lines) != 1:
        raise IsoBuildError(f"malformed ISO checksum sidecar: {sidecar}")
    parts = lines[0].split(None, 1)
    if len(parts) != 2 or not re.fullmatch(r"[0-9a-f]{64}", parts[0]):
        raise IsoBuildError(f"malformed ISO checksum sidecar: {sidecar}")
    expected = parts[0]
    actual = sha256_file(iso_path)
    if actual != expected:
        raise IsoBuildError(f"checksum mismatch for {iso_path} (expected {expected}, got {actual})")
    xorriso = shutil.which("xorriso")
    if xorriso:
        proc = subprocess.run(
            [xorriso, "-indev", str(iso_path), "-report_el_torito", "plain"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        if proc.returncode != 0 or "UEFI" not in proc.stdout:
            raise IsoBuildError(f"ISO is not UEFI El Torito bootable: {iso_path}")
    print(f"ok - verified ISO {iso_path} sha256 {actual}")
    return 0


def preflight_input_hints(message):
    text = message.lower()
    hints = []
    if "profile" in text or "installer" in text:
        hints.append(
            "Keep install/profiles/{recommended,custom,full}.json and the "
            "installer bundle sources in the repository/installed tree."
        )
    if "mirror" in text:
        hints.append(
            "Provide a valid --mirror DIR (mirror.json + per-arch repository) "
            "whose packages match the root image."
        )
    if "platform" in text:
        hints.append(
            "Match --platform with the root image platform or omit --platform."
        )
    elif "boot" in text:
        hints.append(
            "Match --boot with the root image boot backend or omit --boot."
        )
    elif any(word in text for word in ("efi-stub", "uki", "kernel", "initramfs", "payload")):
        hints.append(
            "Provide --efi-stub with --uki or --kernel/--initramfs, or use "
            "--fixture for deterministic fixture payloads."
        )
    elif "root image" in text or "root package" in text or "root manifest" in text:
        hints.append(
            "Build a Tom root with tom-root-build and pass --root DIR containing "
            "etc/tom/image-build.json."
        )
    if "label" in text:
        hints.append(
            "Use an ISO label of 1-32 characters [A-Za-z0-9._-] starting "
            "alphanumeric."
        )
    if "esp-size-mb" in text:
        hints.append("Use a positive --esp-size-mb value.")
    if "source_date_epoch" in text or "source-date-epoch" in text:
        hints.append("Use a non-negative integer SOURCE_DATE_EPOCH.")
    if not hints:
        hints.append(
            "Fix the ISO build/profile input validation error and re-run --preflight."
        )
    return hints


def collect_preflight_inputs(args):
    errors = []
    hints = []
    details = {}
    try:
        if bool(args.root) != bool(args.mirror):
            raise IsoBuildError(
                "--preflight input validation requires both --root DIR and "
                "--mirror DIR (or neither for profile/assets checks)"
            )
        if args.root and args.mirror:
            info = prepare_info(args)
            details = {
                "mode": "full",
                "root": str(info["root"]),
                "mirror": str(info["mirror_info"]["path"]),
                "platform": info["platform"],
                "arch": info["arch"],
                "boot": info["boot"],
                "label": info["label"],
                "profiles": list(info["profile_ids"]),
                "mirror_packages": info["mirror_info"]["package_count"],
                "mirror_signed": bool(info["mirror_info"]["signed"]),
                "fixture": bool(args.fixture),
                "root_profile": info["root_manifest"]["installer_profile"].get("profile"),
                "root_encrypted": bool(info["root_manifest"]["encrypted"]),
            }
        else:
            repo = repo_root()
            _profiles, profile_ids, _profiles_src, _installer_src = (
                validate_installer_assets(repo)
            )
            platform = args.platform
            if platform is not None and platform not in repo_builder.PLATFORMS:
                raise IsoBuildError(f"unknown platform: {platform!r}")
            boot = args.boot
            if boot is not None and boot not in boot_chain.BACKENDS:
                raise IsoBuildError(f"unknown boot backend: {boot!r}")
            label = args.label or "TOM_ARCH"
            if not LABEL_RE.match(label):
                raise IsoBuildError(f"invalid ISO label: {label!r}")
            if args.esp_size_mb is not None and args.esp_size_mb <= 0:
                raise IsoBuildError("--esp-size-mb must be positive")
            if args.source_date_epoch is not None:
                parse_epoch(args.source_date_epoch)
            details = {
                "mode": "profiles",
                "root": None,
                "mirror": None,
                "platform": platform,
                "arch": repo_builder.PLATFORMS[platform] if platform else None,
                "boot": boot,
                "label": label,
                "profiles": list(profile_ids),
                "mirror_packages": None,
                "mirror_signed": None,
                "fixture": bool(args.fixture),
                "root_profile": None,
                "root_encrypted": None,
            }
    except IsoBuildError as exc:
        message = str(exc)
        errors.append(message)
        hints.extend(preflight_input_hints(message))
    return errors, preflight.unique(hints), details


def run_preflight(args):
    return preflight.run_flow_preflight(
        "tom-arch-iso-preflight",
        "ISO build",
        lambda: collect_preflight_inputs(args),
        json_mode=args.json,
        min_free_gb=args.min_free_gb,
        err_prefix="tom-iso-build",
    )


def build_parser():
    parser = argparse.ArgumentParser(
        prog="tom-iso-build",
        description="Assemble a Tom Arch install ISO staging tree/image from a Tom root, "
                    "offline mirror, installer profiles and live boot payload.",
    )
    parser.add_argument("--preflight", action="store_true",
                        help="read-only host and ISO/profile input preflight (no writes)")
    parser.add_argument("--json", action="store_true",
                        help="emit JSON for --preflight")
    parser.add_argument("--min-free-gb", dest="min_free_gb",
                        help="minimum free disk space for --preflight (GiB)")
    parser.add_argument("--root", help="Tom root image directory built by tom-root-build")
    parser.add_argument("--mirror", help="M2e offline mirror directory (mirror.json)")
    parser.add_argument("--output", help="output directory (contains iso/)")
    parser.add_argument("--platform", help="target platform (default: root manifest)")
    parser.add_argument("--boot", help="boot backend (default: root manifest boot_backend)")
    parser.add_argument("--label", default="TOM_ARCH", help="ISO volume label")
    parser.add_argument("--fixture", action="store_true",
                        help="use deterministic fixture kernel/initramfs/UKI/EFI stubs")
    parser.add_argument("--live", metavar="DIR",
                        help="live system built by tom-live-build (kernel, initramfs, squashfs root)")
    parser.add_argument("--keyring-dir", help="Tom keyring the installer trusts (default: packages/tom-keyring)")
    parser.add_argument("--efi-stub", help="UEFI boot stub (BOOTAA64.EFI / BOOTX64.EFI; "
                                           "default with --live: the root image's boot loader)")
    parser.add_argument("--uki", help="live unified kernel image")
    parser.add_argument("--kernel", help="live kernel image")
    parser.add_argument("--initramfs", help="live initramfs image")
    parser.add_argument("--esp-size-mb", type=int,
                        help="FAT ESP image size for --iso (default: fits the boot files, at least 64)")
    parser.add_argument("--iso", metavar="FILE", help="also build a UEFI El Torito ISO at FILE")
    parser.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    parser.add_argument("--dry-run", action="store_true", help="validate and print the plan only")
    parser.add_argument("--verify", metavar="DIR", help="verify a Tom ISO staging tree checksums")
    parser.add_argument("--verify-iso", metavar="FILE", help="verify an ISO against its .sha256 sidecar")
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    if not args.preflight:
        if args.json:
            parser.error("--json requires --preflight")
        if args.min_free_gb is not None:
            parser.error("--min-free-gb requires --preflight")
    else:
        if args.verify or args.verify_iso:
            parser.error("--preflight cannot be combined with --verify/--verify-iso")
        if args.dry_run:
            parser.error("--preflight cannot be combined with --dry-run")
    try:
        if args.preflight:
            return run_preflight(args)
        if args.verify:
            return verify_stage(args.verify)
        if args.verify_iso:
            return verify_iso(args.verify_iso)
        return cmd_build(args)
    except IsoBuildError as exc:
        print(f"tom-iso-build: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
