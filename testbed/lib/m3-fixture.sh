#!/bin/bash
# Shared fixtures for M3b ISO/installer and T-scenario checks.
# Source after testbed/lib/common.sh; callers set SOURCE_DATE_EPOCH.

tom_fixture_write_spec() {
  local spec=$1
  cat >"$spec" <<'JSON'
{
  "packages": [
    {
      "name": "tom",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom runtime",
      "depends": ["bash"],
      "provides": ["tom-runtime"],
      "files": {
        "usr/share/tom/VERSION": "0.1.0-dev\n",
        "usr/bin/tom": {"content": "#!/bin/sh\nexec /usr/share/tom/bin/tom \"$@\"\n", "mode": "0755"},
        "usr/share/tom/bin/tom": {"content": "#!/bin/sh\necho tom\n", "mode": "0755"}
      }
    },
    {
      "name": "tom-settings",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom Settings",
      "depends": ["tom", "quickshell", "jq"],
      "files": {
        "usr/share/applications/tom-settings.desktop": "[Desktop Entry]\nType=Application\nName=Tom Settings\nExec=/usr/bin/tom settings show\nTryExec=/usr/bin/tom\n"
      }
    },
    {
      "name": "tom-desktop",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom desktop",
      "depends": ["tom"],
      "files": {
        "etc/skel/.config/hypr/hyprland.lua": "-- hyprland defaults\n",
        "usr/share/tom/shell/shell.qml": "// shell\n"
      }
    },
    {
      "name": "tom-hw",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom hardware",
      "depends": ["tom"],
      "files": {
        "usr/share/tom/install/hardware/leaves.list": "vulkan.sh\n",
        "usr/lib/systemd/system/tom-provision-hardware.service": "[Unit]\nDescription=Tom provisioning\n"
      }
    },
    {
      "name": "tom-cursors",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom cursors",
      "depends": ["tom"],
      "files": {"usr/share/tom/cursors/src/default.svg": "<svg/>\n"}
    },
    {
      "name": "tom-keyring",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom keyring",
      "depends": ["tom"],
      "files": {"usr/share/pacman/keyrings/tom-trusted": "FINGERPRINT\n"}
    },
    {
      "name": "tom-boot",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom boot",
      "depends": ["tom", "python"],
      "files": {"usr/share/tom/docs/architecture.md": "# doc\n"}
    },
    {
      "name": "bash",
      "version": "5.2",
      "rel": 1,
      "arch": "aarch64",
      "description": "Bash shell",
      "files": {"usr/bin/bash": {"content": "#!/bin/sh\n", "mode": "0755"}}
    }
  ]
}
JSON
}

tom_fixture_mirror() {
  local spec=$1 mirror=$2
  shift 2
  "$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$spec" --output "$mirror" "$@"
}

tom_fixture_root() {
  local root=$1 mirror=$2
  shift 2
  "$PROJECT_ROOT/bin/tom-root-build" --root "$root" --fixture --mirror "$mirror" --platform aarch64 "$@"
}

tom_tree_hash() {
  python3 - "$1" <<'PY'
import hashlib, sys
from pathlib import Path
root = Path(sys.argv[1])
h = hashlib.sha256()
for path in sorted(root.rglob("*")):
    rel = path.relative_to(root).as_posix()
    if path.is_symlink():
        h.update(f"L {rel} -> {path.readlink()}\n".encode())
    elif path.is_dir():
        h.update(f"D {rel} {path.stat().st_mode & 0o777:o}\n".encode())
    elif path.is_file():
        h.update(f"F {rel} {path.stat().st_mode & 0o777:o} ".encode())
        h.update(hashlib.sha256(path.read_bytes()).hexdigest().encode() + b"\n")
print(h.hexdigest())
PY
}

tom_fixture_write_modules() {
  local dir=$1
  mkdir -p "$dir/demo" "$dir/dep-helper" "$dir/hidden" "$dir/online"
  cat >"$dir/demo/module.json" <<'JSON'
{"id":"demo","name":"Demo","description":"Demo offline module.","packages":["mesa","git"],"requires":["dep-helper"],"offline":true}
JSON
  cat >"$dir/dep-helper/module.json" <<'JSON'
{"id":"dep-helper","name":"Dep Helper","description":"Dependency helper.","packages":["dep-pkg"],"provides":["helper.capability"],"offline":true}
JSON
  cat >"$dir/hidden/module.json" <<'JSON'
{"id":"hidden","name":"Hidden","description":"Hidden core module.","packages":["core-pkg"],"hidden":true,"offline":true}
JSON
  cat >"$dir/online/module.json" <<'JSON'
{"id":"online","name":"Online","description":"Online-only module.","packages":["online-pkg"],"offline":false}
JSON
}

# Add a stub for every default package of a platform that the spec lacks, so
# that its mirror is complete enough for pacman mode. `linux-tom` and
# `tom-boot-secure` have no recipe yet and stay out, as in a real mirror.
# Services come with the unit files that a real package would have.
tom_fixture_add_defaults() {
  local spec=$1 platform=$2
  shift 2
  "$PROJECT_ROOT/bin/tom-pkg-defaults" "$platform" | python3 -c '
import json, sys
spec, extra = sys.argv[1], sys.argv[2:]
data = json.load(open(spec))
known = {package["name"] for package in data["packages"]}
units = {
    "networkmanager": ("NetworkManager.service", "WantedBy=multi-user.target"),
    "greetd": ("greetd.service", "Alias=display-manager.service"),
    "bluez": ("bluetooth.service", "WantedBy=bluetooth.target\nAlias=dbus-org.bluez.service"),
    "systemd": ("systemd-timesyncd.service", "WantedBy=sysinit.target"),
    "util-linux": ("fstrim.timer", "WantedBy=timers.target"),
    "ufw": ("ufw.service", "WantedBy=multi-user.target"),
    "snapper": ("snapper-timeline.timer", "WantedBy=timers.target"),
    "power-profiles-daemon": ("power-profiles-daemon.service", "WantedBy=multi-user.target"),
    "docker": ("docker.service", "WantedBy=multi-user.target\nAlso=docker.socket"),
}
more = {
    "snapper": {"usr/lib/systemd/system/snapper-cleanup.timer": "[Install]\nWantedBy=timers.target\n"},
    "zsh": {"usr/bin/zsh": {"content": "#!/bin/sh\n", "mode": "0755"}},
    "docker": {"usr/lib/systemd/system/docker.socket": "[Install]\nWantedBy=sockets.target\n"},
}
absent = {"linux-tom", "tom-boot-secure"}
for name in [*sys.stdin.read().split(), "python", "cryptsetup", *extra]:
    if name in known or name in absent:
        continue
    known.add(name)
    files = {f"usr/share/licenses/{name}/LICENSE": "stub\n"}
    if name in units:
        unit, install = units[name]
        files[f"usr/lib/systemd/system/{unit}"] = f"[Unit]\nDescription={name}\n[Install]\n{install}\n"
    files.update(more.get(name, {}))
    version = "0.57.2" if name == "hyprland" else "1.0"
    data["packages"].append({
        "name": name, "version": version, "rel": 1, "arch": "any",
        "description": f"Stub {name}", "depends": [], "files": files,
    })
json.dump(data, open(spec, "w"), indent=1)
' "$spec" "$@"
}

# Write a small base tarball like the Arch Linux ARM one: the kernel, a package
# database, and sshd enabled.
tom_fixture_arch_base() {
  python3 - "$1" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as tar:
    for name, text, mode in (
        ("etc/os-release", "ID=arch\n", 0o644),
        ("etc/passwd", "root:x:0:0:root:/root:/bin/bash\n", 0o644),
        ("etc/group", "root:x:0:\nwheel:x:998:\n", 0o644),
        ("etc/shadow", "root:!:19000:0:99999:7:::\n", 0o600),
        ("etc/locale.gen", "#en_US.UTF-8 UTF-8\n", 0o644),
        ("etc/ssh/sshd_config", "# defaults\n", 0o644),
        ("etc/ssh/ssh_host_ed25519_key", "published key\n", 0o600),
        ("usr/lib/systemd/system/sshd.service", "[Install]\nWantedBy=multi-user.target\n", 0o644),
        ("usr/share/zoneinfo/UTC", "UTC\n", 0o644),
        ("usr/lib/modules/7.4-arch/pkgbase", "linux-aarch64\n", 0o644),
        ("usr/lib/modules/7.4-arch/vmlinuz", "kernel\n", 0o644),
        ("boot/initramfs-linux-aarch64.img", "initramfs\n", 0o644),
        ("var/lib/pacman/sync/core.db", "stale\n", 0o644),
        ("var/lib/pacman/local/linux-aarch64-7.4-1/desc", "%NAME%\nlinux-aarch64\n\n%VERSION%\n7.4-1\n", 0o644),
        *((f"var/lib/pacman/local/{name}-9.2-1/desc", f"%NAME%\n{name}\n\n%VERSION%\n9.2-1\n", 0o644)
          for name in ("ex-vi-compat", "vim", "vim-runtime")),
    ):
        info = tarfile.TarInfo(name)
        info.size, info.mode = len(text), mode
        tar.addfile(info, io.BytesIO(text.encode()))
    for name, target in (
        ("etc/systemd/system/multi-user.target.wants/sshd.service", "/usr/lib/systemd/system/sshd.service"),
        ("etc/systemd/system/multi-user.target.wants/remote-fs.target", "/usr/lib/systemd/system/remote-fs.target"),
    ):
        info = tarfile.TarInfo(name)
        info.type, info.linkname = tarfile.SYMTYPE, target
        tar.addfile(info)
PY
}

# Write pacman and pacman-key stubs to a directory. pacman unpacks the requested
# packages of the mirror and records them; it logs to pacman.log there.
tom_fixture_pacman() {
  local dir=$1
  cat >"$dir/pacman" <<PY
#!$(command -v python3)
import os, re, sys
from pathlib import Path
sys.path.insert(0, "$PROJECT_ROOT/lib/tom")
import root_build as r
args = sys.argv[1:]
root = Path(args[args.index("--root") + 1])
conf = Path(args[args.index("--config") + 1]).read_text()
repo = Path(re.search(r"Server = file://(.*)", conf).group(1))
packages = r.read_repo_database(repo / "tom.db")
if "-D" in args:
    assert args[args.index("-D") + 1] == "--asdeps"
    Path("$dir/pacman.asdeps").write_text("\n".join(args[args.index("-D") + 2:]) + "\n")
    sys.exit()
if "-Rnsu" in args:
    import io, shutil, tarfile
    names = args[args.index("-Rnsu") + 1:]
    for name in names:
        entry, = (root / "var/lib/pacman/local").glob(f"{name}-[0-9]*")
        shutil.rmtree(entry)
        if name not in packages:
            continue
        with tarfile.open(fileobj=io.BytesIO(r.package_tar_bytes(repo / packages[name]["filename"]))) as tar:
            for member in tar:
                if member.isfile() and not member.name.startswith("."):
                    (root / member.name).unlink(missing_ok=True)
    Path("$dir/pacman.removed").write_text(" ".join(names) + "\n")
    sys.exit()
names = args[args.index("-Syu") + 1:]
for name in names:
    package = packages[name]
    r.extract_package_payload(root, repo / package["filename"])
    entry = root / "var/lib/pacman/local" / f"{name}-{package['version']}"
    entry.mkdir(parents=True, exist_ok=True)
    provides = "".join(f"{item}\n" for item in package["provides"])
    (entry / "desc").write_text(f"%NAME%\n{name}\n\n%VERSION%\n{package['version']}\n\n%PROVIDES%\n{provides}")
with open("$dir/pacman.log", "a") as log:
    log.write(" ".join(names) + "\n")
Path("$dir/pacman.env").write_text(os.environ.get("SNAP_PAC_SKIP", ""))
PY
  printf '#!/bin/bash\nexit 0\n' >"$dir/pacman-key"
  chmod +x "$dir/pacman" "$dir/pacman-key"
}
