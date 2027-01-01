#!/usr/bin/env python3
"""Plan and execute the macOS-side Tom installer flow for Apple Silicon.

On a macOS Apple Silicon host this prepares an install path for Tom without
pretending macOS is Linux: it detects the Apple hardware, resolves a cached
or fetched aarch64 Tom ISO (or a deterministic fixture input), plans one of
three targets (a local VM, a raw disk image file, or an external USB device),
and hands the install off to Tom's existing root-builder / terminal installer
tools.

Default behaviour is a read-only plan. Nothing writes to a disk or runs
``dd``/``asr`` unless ``--execute --disk`` is given explicitly. USB targets
additionally require root, must be a whole external disk, and must not be the
system disk. Tests use ``--fixture``/``--fixture-host`` fixtures and stubbed
host tools; real Apple hardware boot remains an M4 bare-metal validation gap.
"""

import argparse
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import urllib.parse
from pathlib import Path

FORMAT = 1
KIND = "tom-macos-install-plan"
PLATFORM = "aarch64-apple"
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
DISK_RE = re.compile(r"^/dev/disk[0-9]+$")
FIXTURE_IMAGE_BYTES = b"TOM-MACOS-INSTALLER-FIXTURE-IMAGE\n"

BUILTIN_FIXTURE = {
    "host": {
        "system": "Darwin",
        "machine": "arm64",
        "model": "Mac16,10",
        "chip": "Apple M4",
        "os_version": "15.2",
        "hv_support": True,
        "apple_silicon": True,
    },
    "disks": [
        {
            "identifier": "disk0",
            "internal": True,
            "whole_disk": True,
            "system": True,
            "removable": False,
            "external": False,
            "size_bytes": 1000204886016,
        },
        {
            "identifier": "disk9",
            "internal": False,
            "whole_disk": True,
            "system": False,
            "removable": True,
            "external": True,
            "size_bytes": 64000000000,
            "mount_point": None,
        },
        {
            "identifier": "disk9s1",
            "internal": False,
            "whole_disk": False,
            "system": False,
            "removable": True,
            "external": True,
            "size_bytes": 63999934464,
        },
    ],
}


class MacosInstallerError(Exception):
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


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def parse_sha256(value, label="sha256"):
    if not isinstance(value, str) or not SHA_RE.match(value.lower()):
        raise MacosInstallerError(f"{label} must be a 64-character hexadecimal digest")
    return value.lower()


def run_host_command(argv):
    try:
        proc = subprocess.run(argv, text=True, capture_output=True)
    except FileNotFoundError:
        raise MacosInstallerError(f"required host tool not found: {argv[0]}")
    except OSError as exc:
        raise MacosInstallerError(f"cannot run {argv[0]}: {exc}")
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise MacosInstallerError(
            f"{argv[0]} failed ({proc.returncode})" + (f": {detail}" if detail else "")
        )
    return proc.stdout


def load_fixture_file(path):
    path = Path(path).expanduser()
    if not path.is_file() or path.is_symlink():
        raise MacosInstallerError(f"fixture host file not found or not a regular file: {path}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise MacosInstallerError(f"cannot parse fixture host file {path}: {exc}")
    if not isinstance(data, dict):
        raise MacosInstallerError(f"fixture host file must be a JSON object: {path}")
    return data


def validate_fixture_host(data, source):
    host = data.get("host")
    if not isinstance(host, dict):
        raise MacosInstallerError("fixture host file needs a 'host' object")
    required = ("system", "machine", "model", "chip", "os_version", "hv_support")
    for key in required:
        if key not in host:
            raise MacosInstallerError(f"fixture host is missing '{key}'")
    disks = data.get("disks", [])
    if not isinstance(disks, list) or any(not isinstance(d, dict) for d in disks):
        raise MacosInstallerError("fixture host 'disks' must be an array of objects")
    for entry in disks:
        identifier = entry.get("identifier")
        if not isinstance(identifier, str) or not re.match(r"^disk[0-9]+s?[0-9]*$", identifier):
            raise MacosInstallerError(f"fixture disk entry has an invalid identifier: {identifier!r}")
    return host, disks, source


def detect_host(fixture_host_path, builtin_fixture):
    if fixture_host_path:
        return validate_fixture_host(load_fixture_file(fixture_host_path), "fixture")
    if builtin_fixture:
        return validate_fixture_host(BUILTIN_FIXTURE, "fixture")
    if platform.system() != "Darwin":
        raise MacosInstallerError(
            "this installer runs on macOS; on another host use --fixture or --fixture-host"
        )
    machine = platform.machine()
    if machine != "arm64":
        raise MacosInstallerError(
            f"only Apple Silicon (arm64) Macs are supported by this flow; this host is {machine}"
        )
    model = run_host_command(["sysctl", "-n", "hw.model"]).strip()
    chip = run_host_command(["sysctl", "-n", "machdep.cpu.brand_string"]).strip()
    hv_raw = run_host_command(["sysctl", "-n", "kern.hv_support"]).strip()
    os_version = run_host_command(["sw_vers", "-productVersion"]).strip()
    if not model.startswith("Mac"):
        raise MacosInstallerError(f"host model {model!r} is not an Apple Mac")
    if "Apple" not in chip:
        raise MacosInstallerError(f"host chip {chip!r} is not Apple Silicon")
    host = {
        "system": "Darwin",
        "machine": "arm64",
        "model": model,
        "chip": chip,
        "os_version": os_version,
        "hv_support": hv_raw == "1",
        "apple_silicon": True,
    }
    return host, None, "live"


def validate_host(host):
    system = host.get("system")
    machine = host.get("machine")
    model = host.get("model")
    chip = host.get("chip")
    os_version = host.get("os_version")
    hv_support = host.get("hv_support")
    apple = host.get("apple_silicon", True)
    if system != "Darwin":
        raise MacosInstallerError(f"host system must be Darwin for the macOS flow, got {system!r}")
    if machine != "arm64":
        raise MacosInstallerError(
            f"only Apple Silicon (arm64) Macs are supported; host machine is {machine!r}"
        )
    if not isinstance(model, str) or not model.startswith("Mac"):
        raise MacosInstallerError(f"host model {model!r} is not an Apple Mac")
    if not isinstance(chip, str) or "Apple" not in chip:
        raise MacosInstallerError(f"host chip {chip!r} is not Apple Silicon")
    if not isinstance(os_version, str) or not os_version:
        raise MacosInstallerError("host macOS version is missing")
    if not isinstance(hv_support, bool):
        raise MacosInstallerError("host hv_support must be a boolean")
    if apple is not True:
        raise MacosInstallerError("host is not Apple Silicon")
    return {
        "system": system,
        "machine": machine,
        "model": model,
        "chip": chip,
        "os_version": os_version,
        "hv_support": hv_support,
        "apple_silicon": True,
    }


def parse_sidecar(path):
    sidecar = Path(str(path) + ".sha256")
    if not sidecar.is_file():
        return None
    text = sidecar.read_text(encoding="utf-8").strip().splitlines()
    if not text:
        raise MacosInstallerError(f"empty checksum sidecar: {sidecar}")
    expected = text[0].split()[0].lower() if text[0].split() else ""
    return parse_sha256(expected, f"checksum sidecar {sidecar}")


def resolve_input(args, cache_dir):
    if args.fixture:
        if args.iso or args.fetch_url or args.sha256:
            raise MacosInstallerError("--fixture cannot be combined with --iso/--fetch-url/--sha256")
        return {
            "kind": "fixture",
            "path": "fixture://tom-arch-aarch64.iso",
            "sha256": None,
            "size": len(FIXTURE_IMAGE_BYTES),
            "cache_hit": False,
            "url": None,
        }
    if args.iso:
        path = Path(args.iso).expanduser()
        if not path.is_absolute():
            path = (Path.cwd() / path).resolve()
        if path.is_symlink() or not path.is_file():
            raise MacosInstallerError(f"ISO input not found or not a regular file: {path}")
        digest = sha256_file(path)
        if args.sha256:
            expected = parse_sha256(args.sha256)
            if digest != expected:
                raise MacosInstallerError(
                    f"ISO checksum mismatch for {path}: expected {expected}, got {digest}"
                )
        sidecar = parse_sidecar(path)
        if sidecar is not None and digest != sidecar:
            raise MacosInstallerError(
                f"ISO checksum does not match sidecar {path}.sha256: expected {sidecar}, got {digest}"
            )
        return {
            "kind": "iso",
            "path": str(path),
            "sha256": digest,
            "size": path.stat().st_size,
            "cache_hit": False,
            "url": None,
        }
    if args.fetch_url or args.sha256:
        if not args.fetch_url or not args.sha256:
            raise MacosInstallerError("--fetch-url and --sha256 must be given together")
        parsed = urllib.parse.urlparse(args.fetch_url)
        if parsed.scheme not in ("https", "http") or not parsed.netloc:
            raise MacosInstallerError("--fetch-url must be an http(s) URL")
        expected = parse_sha256(args.sha256)
        basename = Path(urllib.parse.unquote(parsed.path)).name or "tom-arch-aarch64.iso"
        if not re.match(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.iso$", basename):
            raise MacosInstallerError(f"fetch URL must end in a safe .iso filename, got {basename!r}")
        cached = cache_dir / basename
        if cached.is_file() and not cached.is_symlink():
            digest = sha256_file(cached)
            if digest != expected:
                raise MacosInstallerError(
                    f"cached input checksum mismatch for {cached}: expected {expected}, got {digest}"
                )
            return {
                "kind": "cached",
                "path": str(cached),
                "sha256": digest,
                "size": cached.stat().st_size,
                "cache_hit": True,
                "url": args.fetch_url,
            }
        return {
            "kind": "fetch",
            "path": str(cached),
            "sha256": expected,
            "size": None,
            "cache_hit": False,
            "url": args.fetch_url,
            "temp_path": str(cached.with_name(f".{cached.name}.part")),
        }
    default = cache_dir / "tom-arch-aarch64.iso"
    if default.is_symlink() or not default.is_file():
        raise MacosInstallerError(
            f"no cached Tom aarch64 ISO at {default}; pass --iso FILE, "
            "--fetch-url URL --sha256 DIGEST, or --fixture"
        )
    digest = sha256_file(default)
    sidecar = parse_sidecar(default)
    if sidecar is not None and digest != sidecar:
        raise MacosInstallerError(
            f"cached ISO checksum does not match sidecar {default}.sha256: expected {sidecar}, got {digest}"
        )
    return {
        "kind": "cached",
        "path": str(default),
        "sha256": digest,
        "size": default.stat().st_size,
        "cache_hit": True,
        "url": None,
    }


def diskutil_info(device):
    raw = run_host_command(["diskutil", "info", "-plist", device])
    try:
        data = plistlib.loads(raw.encode("utf-8"))
    except Exception as exc:
        raise MacosInstallerError(f"cannot parse diskutil info for {device}: {exc}")
    if not isinstance(data, dict):
        raise MacosInstallerError(f"diskutil info for {device} is not a dictionary")
    return data


def usb_disk_info(disk_arg, fixture_disks):
    if not isinstance(disk_arg, str) or not DISK_RE.match(disk_arg):
        raise MacosInstallerError(
            "USB --disk must name a whole disk such as /dev/disk9 (not a partition or file)"
        )
    identifier = disk_arg[len("/dev/"):]
    device = f"/dev/{identifier}"
    raw_device = f"/dev/r{identifier}"
    if fixture_disks is not None:
        entry = None
        for candidate in fixture_disks:
            if candidate.get("identifier") == identifier or candidate.get("device") == device:
                entry = candidate
                break
        if entry is None:
            raise MacosInstallerError(
                f"disk {device} is not present in the fixture host disk table"
            )
        whole = bool(entry.get("whole_disk", True))
        internal = bool(entry.get("internal", True))
        system = bool(entry.get("system", False))
        removable = bool(entry.get("removable", False))
        external = bool(entry.get("external", not internal))
        size_bytes = int(entry.get("size_bytes", 0) or 0)
        mount_point = entry.get("mount_point")
    else:
        if not Path(device).exists():
            raise MacosInstallerError(f"disk device does not exist: {device}")
        info = diskutil_info(device)
        whole = bool(info.get("WholeDisk", True))
        parent = info.get("ParentWholeDisk")
        if parent:
            whole = False
        internal = bool(info.get("Internal", True))
        removable = bool(info.get("RemovableMedia", False))
        ejectable = bool(info.get("Ejectable", False))
        external = not internal or removable or ejectable
        root_info = diskutil_info("/")
        root_id = root_info.get("ParentWholeDisk") or root_info.get("DeviceIdentifier") or ""
        system = identifier in (root_id, root_info.get("DeviceIdentifier"))
        size_bytes = int(info.get("TotalSize", 0) or 0)
        mount_point = info.get("MountPoint")
    checks = []
    checks.append("whole-disk" if whole else "not-whole-disk")
    checks.append("external" if (not internal and external) else "internal-or-not-external")
    checks.append("not-system-disk" if not system else "system-disk")
    diag = {
        "path": device,
        "device": device,
        "raw_device": raw_device,
        "identifier": identifier,
        "whole_disk": whole,
        "internal": internal,
        "external": external,
        "removable": removable,
        "system": system,
        "size_bytes": size_bytes,
        "mount_point": mount_point,
        "checks": checks,
    }
    if not whole:
        raise MacosInstallerError(f"refusing {device}: not a whole disk")
    if internal or not external:
        raise MacosInstallerError(f"refusing {device}: internal or non-external disk")
    if system:
        raise MacosInstallerError(f"refusing {device}: this is the Mac system disk")
    if mount_point:
        diag["unmount_required"] = True
    return diag


def regular_target_path(raw, cache_dir, label):
    if raw is None:
        path = cache_dir / ("tom-vm-disk.img" if label == "vm" else "tom-arch-aarch64.img")
    else:
        path = Path(raw).expanduser()
        if not path.is_absolute():
            raise MacosInstallerError(f"--disk {raw!r} must be an absolute path")
    text = str(path)
    if text == "/":
        raise MacosInstallerError("refusing to use / as a disk path")
    if text.startswith("/dev/"):
        raise MacosInstallerError(
            f"{label} target needs a regular file path, not a device node ({text}); use --target usb for /dev/diskN"
        )
    if path.is_symlink():
        raise MacosInstallerError(f"refusing symlinked disk path: {path}")
    if path.exists() and not path.is_file():
        raise MacosInstallerError(f"disk path exists and is not a regular file: {path}")
    if raw is not None and not path.parent.is_dir():
        raise MacosInstallerError(f"disk parent directory does not exist: {path.parent}")
    return path


def build_handoff(args, cache_dir, guest_disk):
    profile = args.profile
    boot = args.boot
    user = args.user
    hostname = args.hostname
    encrypt = args.encrypt
    staging = args.staging_root or str(cache_dir / "tom-root")
    root_build = [
        "tom-root-build", "--root", staging, "--platform", PLATFORM,
        "--profile", profile, "--boot", boot, "--user", user,
        "--hostname", hostname,
    ]
    if encrypt:
        root_build.append("--encrypt")
    if args.mirror:
        root_build += ["--mirror", args.mirror]
    if args.base_tar:
        root_build += ["--base-tar", args.base_tar]
    installer = [
        "tom-installer", "--plan", "--platform", PLATFORM, "--profile", profile,
        "--boot", boot, "--user", user, "--hostname", hostname, "--disk", guest_disk,
        "--encrypt" if encrypt else "--no-encrypt",
    ]
    if args.mirror:
        installer += ["--mirror", args.mirror]
    handoff = {
        "root_build": root_build,
        "installer": installer,
        "iso_build": None,
    }
    if args.root and args.mirror:
        iso_build = [
            "tom-iso-build", "--root", args.root, "--mirror", args.mirror,
            "--platform", PLATFORM, "--boot", boot,
            "--output", str(cache_dir / "tom-arch-iso"),
        ]
        if args.fixture:
            iso_build.append("--fixture")
        iso_build += ["--iso", str(cache_dir / "tom-arch-aarch64.iso")]
        handoff["iso_build"] = iso_build
    return handoff


def build_plan(args, host, disks, input_info, cache_dir):
    target = args.target
    profile = args.profile
    boot = args.boot
    warnings = []
    steps = []
    disk_info = None
    fixture_disks = disks if disks is not None else None
    disk_flag_provided = args.disk is not None

    if args.fixture and target == "usb":
        raise MacosInstallerError("--fixture input is synthetic and cannot be written to a USB device")

    if input_info["kind"] == "fetch":
        steps.append({
            "id": "fetch-input",
            "description": f"Download Tom ISO into cache and verify SHA-256 {input_info['sha256']}",
            "command": [
                "curl", "-fL", "--retry", "3", "--retry-delay", "2",
                "-o", input_info["temp_path"], input_info["url"],
            ],
            "verify_sha256": input_info["sha256"],
            "destination": input_info["path"],
        })
    if args.fixture:
        warnings.append("fixture input is synthetic and only for plan/tests; it is not a bootable ISO")

    guest_disk = "/dev/vda"
    if target == "vm":
        disk = regular_target_path(args.disk, cache_dir, "vm")
        size_bytes = args.vm_size_gb * 1024 * 1024 * 1024
        firmware_dir = Path(args.firmware_dir or "/opt/homebrew/share/qemu")
        code = firmware_dir / "edk2-aarch64-code.fd"
        vars_template = firmware_dir / "edk2-aarch64-vars.fd"
        vars_copy = Path(str(disk) + ".vars.fd")
        if vars_copy.is_symlink():
            raise MacosInstallerError(f"refusing symlinked VM firmware vars path: {vars_copy}")
        if not code.is_file() or not vars_template.is_file():
            warnings.append(
                f"QEMU EDK2 aarch64 firmware not found in {firmware_dir}; pass --firmware-dir or install qemu"
            )
        input_path = input_info["path"]
        if input_info["kind"] == "fixture":
            input_path = "fixture://tom-arch-aarch64.iso"
        qemu = [
            "qemu-system-aarch64", "-M", "virt", "-cpu", "host", "-accel", "hvf",
            "-smp", "4", "-m", "4096",
            "-drive", f"if=pflash,format=raw,unit=0,readonly=on,file={code}",
            "-drive", f"if=pflash,format=raw,unit=1,file={vars_copy}",
            "-drive", f"if=none,id=cd0,format=raw,media=cdrom,readonly=on,file={input_path}",
            "-device", "virtio-scsi-pci,id=scsi0",
            "-device", "scsi-cd,drive=cd0,bootindex=0",
            "-drive", f"if=none,id=hd0,format=raw,file={disk}",
            "-device", "virtio-blk-pci,drive=hd0,bootindex=1",
            "-device", "virtio-rng-pci", "-device", "virtio-gpu-pci",
            "-display", "cocoa", "-serial", "mon:stdio", "-nic", "none",
        ]
        disk_info = {
            "path": str(disk), "kind": "regular", "size_bytes": size_bytes,
            "exists": disk.exists(), "format": "raw", "firmware_vars": str(vars_copy),
        }
        steps.append({
            "id": "create-vm-disk",
            "description": f"Create sparse raw VM disk {disk} ({args.vm_size_gb} GiB)",
            "path": str(disk),
            "size_bytes": size_bytes,
        })
        steps.append({
            "id": "copy-efi-vars",
            "description": f"Copy writable EDK2 vars from {vars_template} to {vars_copy}",
            "source": str(vars_template),
            "destination": str(vars_copy),
        })
        steps.append({
            "id": "launch-vm",
            "description": "Boot QEMU (offline, HVF) with the Tom ISO and install through the Tom terminal installer",
            "command": qemu,
        })
        warnings.append("VM uses QEMU virt/EDK2, not the Apple Silicon m1n1/U-Boot boot chain")
        warnings.append("VM runs offline (-nic none); attach an install source offline or install from the ISO mirror")
    elif target == "disk-image":
        disk = regular_target_path(args.disk, cache_dir, "disk-image")
        if input_info["kind"] == "iso" and Path(input_info["path"]) == disk:
            raise MacosInstallerError("--disk must not overwrite the input ISO")
        disk_info = {"path": str(disk), "kind": "regular", "exists": disk.exists(), "format": "raw"}
        if input_info["kind"] == "fixture":
            steps.append({
                "id": "write-fixture-image",
                "description": f"Write deterministic fixture image to {disk}",
                "path": str(disk),
                "size_bytes": len(FIXTURE_IMAGE_BYTES),
            })
        else:
            steps.append({
                "id": "write-disk-image",
                "description": f"Write Tom ISO to disk image {disk} with dd",
                "command": ["dd", f"if={input_info['path']}", f"of={disk}", "bs=4m"],
            })
        warnings.append("disk-image output is a raw image file; writing it to a real disk erases that disk")
    elif target == "usb":
        if not disk_flag_provided:
            raise MacosInstallerError("USB target needs --disk /dev/diskN naming an external whole disk")
        disk_info = usb_disk_info(args.disk, fixture_disks)
        disk = Path(disk_info["path"])
        method = args.method
        if method == "asr":
            write_cmd = [
                "asr", "restore", "--source", input_info["path"],
                "--target", disk_info["device"], "--erase", "--noverify", "--noprompt",
            ]
        else:
            write_cmd = [
                "dd", f"if={input_info['path']}", f"of={disk_info['raw_device']}", "bs=4m",
            ]
        steps.append({
            "id": "unmount-disk",
            "description": f"Unmount {disk_info['device']} before writing",
            "command": ["diskutil", "unmountDisk", "force", disk_info["device"]],
        })
        steps.append({
            "id": "write-usb",
            "description": f"Write Tom ISO to {disk_info['device']} with {method}",
            "command": write_cmd,
        })
        warnings.append(f"Writing to {disk_info['device']} erases the entire disk and all data on it")
        warnings.append("Back up the disk first; USB writing requires root (sudo) and is refused unprivileged")
        warnings.append("On Apple Silicon this creates an Arch-ARM/Tom boot medium; real Mac boot needs m1n1/U-Boot")
    else:
        raise MacosInstallerError(f"unknown target: {target}")

    warnings.append(
        "Apple Silicon bare-metal boot (m1n1 -> U-Boot -> Limine) and device support remain an M4 hardware validation gap"
    )
    handoff = build_handoff(args, cache_dir, guest_disk)
    plan = {
        "format": FORMAT,
        "kind": KIND,
        "platform": PLATFORM,
        "host": host,
        "input": {
            "kind": input_info["kind"],
            "path": input_info["path"],
            "sha256": input_info["sha256"],
            "size": input_info["size"],
            "cache_hit": input_info["cache_hit"],
            "url": input_info["url"],
        },
        "target": target,
        "disk": disk_info,
        "profile": profile,
        "boot": boot,
        "encrypt": bool(args.encrypt),
        "user": args.user,
        "hostname": args.hostname,
        "steps": steps,
        "handoff": handoff,
        "warnings": warnings,
        "execute": bool(args.execute),
    }
    if args.method != "dd" and target == "usb":
        plan["method"] = args.method
    return plan


def execute_fetch(step):
    temp = Path(step["command"][step["command"].index("-o") + 1])
    dest = Path(step["destination"])
    temp.parent.mkdir(parents=True, exist_ok=True)
    if shutil.which("curl") is None:
        raise MacosInstallerError("curl not found for --fetch-url")
    try:
        proc = subprocess.run(step["command"], text=True, capture_output=True)
    except OSError as exc:
        raise MacosInstallerError(f"cannot run curl: {exc}")
    if proc.returncode != 0:
        temp.unlink(missing_ok=True)
        detail = (proc.stderr or proc.stdout).strip()
        raise MacosInstallerError("curl failed" + (f": {detail}" if detail else ""))
    if not temp.is_file():
        raise MacosInstallerError("curl finished without creating the cache file")
    digest = sha256_file(temp)
    if digest != step["verify_sha256"]:
        temp.unlink(missing_ok=True)
        raise MacosInstallerError(
            f"downloaded input checksum mismatch: expected {step['verify_sha256']}, got {digest}"
        )
    os.replace(temp, dest)


def execute_plan(plan, args, host_fixture, disks):
    if args.execute:
        if args.fixture and plan["target"] == "usb":
            raise MacosInstallerError("--fixture input cannot be written to a USB disk")
        if args.disk is None:
            raise MacosInstallerError("--execute requires an explicit --disk path for confirmation")
        if plan["target"] in ("disk-image", "vm"):
            target_path = Path(plan["disk"]["path"])
            if target_path.exists() and not args.force:
                raise MacosInstallerError(
                    f"refusing to overwrite existing {target_path}; pass --force to replace it"
                )
            if not target_path.parent.is_dir():
                try:
                    target_path.parent.mkdir(parents=True, exist_ok=True)
                except OSError as exc:
                    raise MacosInstallerError(f"cannot create {target_path.parent}: {exc}")
        if plan["target"] == "usb":
            if os.geteuid() != 0:
                raise MacosInstallerError(
                    f"writing {plan['disk']['device']} erases it and requires root; run with sudo or use --plan"
                )
            if plan["input"]["kind"] == "fixture":
                raise MacosInstallerError("fixture input is not a bootable ISO and cannot be written to USB")

    for step in plan["steps"]:
        sid = step["id"]
        if not args.execute:
            break
        if sid == "fetch-input":
            execute_fetch(step)
        elif sid == "create-vm-disk":
            disk = Path(step["path"])
            size = step["size_bytes"]
            flags = "wb" if args.force else "xb"
            try:
                with open(disk, flags) as handle:
                    if size > 0:
                        handle.seek(size - 1)
                        handle.write(b"\0")
            except FileExistsError:
                raise MacosInstallerError(f"refusing to overwrite existing {disk}; pass --force to replace it")
        elif sid == "copy-efi-vars":
            source = Path(step["source"])
            dest = Path(step["destination"])
            if not source.is_file():
                raise MacosInstallerError(f"EDK2 vars firmware not found: {source}")
            if dest.exists() and not args.force:
                raise MacosInstallerError(f"refusing to overwrite existing {dest}; pass --force to replace it")
            if dest.is_symlink():
                raise MacosInstallerError(f"refusing symlinked firmware vars path: {dest}")
            shutil.copyfile(source, dest)
        elif sid == "launch-vm":
            if args.launch:
                if shutil.which(step["command"][0]) is None:
                    raise MacosInstallerError(f"{step['command'][0]} not found; install qemu")
                subprocess.run(step["command"], check=False)
            else:
                print("tom-macos-installer: VM disk prepared; pass --launch to start QEMU", file=sys.stderr)
        elif sid == "write-fixture-image":
            dest = Path(step["path"])
            flags = "wb" if args.force else "xb"
            try:
                with open(dest, flags) as handle:
                    handle.write(FIXTURE_IMAGE_BYTES)
            except FileExistsError:
                raise MacosInstallerError(f"refusing to overwrite existing {dest}; pass --force to replace it")
        elif sid in ("write-disk-image", "write-usb"):
            cmd = step["command"]
            if shutil.which(cmd[0]) is None:
                raise MacosInstallerError(f"{cmd[0]} not found")
            proc = subprocess.run(cmd, text=True, capture_output=True)
            if proc.returncode != 0:
                detail = (proc.stderr or proc.stdout).strip()
                raise MacosInstallerError(
                    f"{cmd[0]} failed ({proc.returncode})" + (f": {detail}" if detail else "")
                )
        elif sid == "unmount-disk":
            cmd = step["command"]
            if shutil.which(cmd[0]) is None:
                raise MacosInstallerError(f"{cmd[0]} not found")
            proc = subprocess.run(cmd, text=True, capture_output=True)
            if proc.returncode != 0:
                detail = (proc.stderr or proc.stdout).strip()
                raise MacosInstallerError(
                    f"{cmd[0]} failed ({proc.returncode})" + (f": {detail}" if detail else "")
                )


def print_human(plan):
    host = plan["host"]
    print("Tom macOS installer plan")
    print(
        f"host: {host['model']} ({host['chip']}) macOS {host['os_version']} "
        f"{host['machine']} hvf={'yes' if host['hv_support'] else 'no'}"
    )
    print(f"target: {plan['target']}")
    disk = plan.get("disk") or {}
    if disk:
        print(f"disk: {disk.get('path')} ({disk.get('kind', 'device')})")
    inp = plan["input"]
    print(f"input: {inp['kind']} {inp['path']}" + (f" sha256={inp['sha256']}" if inp["sha256"] else ""))
    print(
        f"profile: {plan['profile']} | boot: {plan['boot']} | "
        f"encrypted: {'yes' if plan['encrypt'] else 'no'}"
    )
    print("steps:")
    for index, step in enumerate(plan["steps"], 1):
        print(f"  {index}. {step['description']}")
        if "command" in step:
            print("     " + " ".join(str(x) for x in step["command"]))
    handoff = plan["handoff"]
    print("handoff:")
    print("  root build: " + " ".join(handoff["root_build"]))
    print("  installer:  " + " ".join(handoff["installer"]))
    if handoff.get("iso_build"):
        print("  iso build:  " + " ".join(handoff["iso_build"]))
    print("warnings:")
    for warning in plan["warnings"]:
        print(f"  - {warning}")
    if plan["execute"]:
        print("execute: completed")
    else:
        print("dry-run: no changes made (pass --execute --disk PATH to write)")


def build_parser():
    parser = argparse.ArgumentParser(
        prog="tom-macos-installer",
        description="Plan or execute a Tom aarch64 Apple Silicon install flow from macOS "
                    "(VM, disk image or USB). Default is a read-only plan.",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--plan", "--dry-run", dest="plan", action="store_true",
                      help="print the plan without writing (default)")
    mode.add_argument("--execute", action="store_true",
                      help="perform the plan; disk writes require an explicit --disk")
    parser.add_argument("--target", choices=("vm", "disk-image", "usb"), default="vm")
    parser.add_argument("--disk", help="target path (vm/disk-image) or /dev/diskN (usb)")
    parser.add_argument("--iso", help="explicit cached/local Tom aarch64 ISO")
    parser.add_argument("--fetch-url", dest="fetch_url", help="http(s) URL to fetch the Tom ISO")
    parser.add_argument("--sha256", help="expected SHA-256 for --fetch-url or --iso")
    parser.add_argument("--cache-dir", dest="cache_dir",
                        help="cache directory (default ~/Library/Caches/tom)")
    parser.add_argument("--fixture", action="store_true",
                        help="use deterministic fixture host/input (tests/docs)")
    parser.add_argument("--fixture-host", dest="fixture_host",
                        help="JSON host/disks fixture for deterministic host detection")
    parser.add_argument("--profile", choices=("recommended", "custom", "full"), default="recommended")
    parser.add_argument("--boot", choices=("systemd-boot", "limine"), default="limine")
    parser.add_argument("--user", default="tom")
    parser.add_argument("--hostname", default="tom")
    encrypt = parser.add_mutually_exclusive_group()
    encrypt.add_argument("--encrypt", dest="encrypt", action="store_true", default=True)
    encrypt.add_argument("--no-encrypt", dest="encrypt", action="store_false")
    parser.add_argument("--mirror", help="offline mirror path passed to root-build/installer handoff")
    parser.add_argument("--root", help="Tom root image for an ISO handoff")
    parser.add_argument("--base-tar", dest="base_tar", help="Arch base tarball for root-build handoff")
    parser.add_argument("--staging-root", dest="staging_root", help="root-build staging directory")
    parser.add_argument("--firmware-dir", dest="firmware_dir",
                        help="QEMU EDK2 firmware directory (default /opt/homebrew/share/qemu)")
    parser.add_argument("--vm-size-gb", dest="vm_size_gb", type=int, default=32)
    parser.add_argument("--method", choices=("dd", "asr"), default="dd",
                        help="USB write tool (default dd; asr also supported)")
    parser.add_argument("--force", action="store_true", help="replace an existing disk-image/VM file")
    parser.add_argument("--launch", action="store_true",
                        help="with --execute --target vm, launch QEMU after preparing the disk")
    parser.add_argument("--json", action="store_true", help="print the plan as JSON")
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    if args.vm_size_gb <= 0:
        parser.error("--vm-size-gb must be positive")
    try:
        host_raw, disks, source = detect_host(args.fixture_host, args.fixture)
        host = validate_host(host_raw)
        host["source"] = source
        cache_dir = Path(args.cache_dir).expanduser() if args.cache_dir else Path.home() / "Library/Caches/tom"
        if not cache_dir.is_absolute():
            cache_dir = (Path.cwd() / cache_dir).resolve()
        input_info = resolve_input(args, cache_dir)
        plan = build_plan(args, host, disks, input_info, cache_dir)
        if args.execute:
            execute_plan(plan, args, args.fixture_host, disks)
        if args.json:
            print(json.dumps(plan, indent=2, sort_keys=True))
        else:
            print_human(plan)
        return 0
    except MacosInstallerError as exc:
        print(f"tom-macos-installer: {exc}", file=sys.stderr)
        return 1
    except OSError as exc:
        print(f"tom-macos-installer: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
