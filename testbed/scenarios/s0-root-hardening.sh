#!/bin/bash
# S0 (root hardening) — stock credentials and machine identity of a base image
# are dropped, owners/special modes/capabilities survive extraction, crafted
# archives cannot touch the host through links, and package conflicts follow
# pacman's rules. Pure Python units: owners and capabilities go through seams,
# so nothing here needs root, pacman or network access.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1

cat >"$TMP/helpers.py" <<'PY'
import io, os, sys, tarfile
from pathlib import Path

PROJECT, TMP = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(PROJECT / "lib/tom"))
import root_build as r


def entry(name, kind="file", value="", mode=0o644, uid=0, gid=0, pax=None):
    return name, kind, value, mode, uid, gid, pax or {}


def write_tar(path, entries):
    with tarfile.open(path, "w", format=tarfile.PAX_FORMAT) as tar:
        for name, kind, value, mode, uid, gid, pax in entries:
            info = tarfile.TarInfo(name)
            info.mode, info.uid, info.gid, info.pax_headers = mode, uid, gid, pax
            if kind == "file":
                data = value.encode()
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
                continue
            info.type = {"dir": tarfile.DIRTYPE, "sym": tarfile.SYMTYPE, "lnk": tarfile.LNKTYPE}[kind]
            info.linkname = value
            tar.addfile(info)
    return path


def extract(name, entries, privileged=False):
    root = TMP / name
    root.mkdir()
    r.extract_base_tar(root, write_tar(TMP / f"{name}.tar", entries), 1700000000, privileged)
    return root


def refused(text, call):
    try:
        call()
    except r.RootBuildError as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(f"expected failure: {text}")


def mode(path):
    return os.lstat(path).st_mode & 0o7777
PY

run_py() {
  PYTHONPATH="$TMP" python3 - "$PROJECT_ROOT" "$TMP"
}

# --- stock credentials and identity ------------------------------------------
run_py <<'PY'
from helpers import *
root = extract("accounts", [
    entry("etc/passwd", value="root::0:0:root:/root:/bin/bash\nalarm:x:1000:1000::/home/alarm:/bin/bash\n"
                              "svc:x:972:972::/:/usr/bin/nologin\nerin:x:1001:1001::/home/erin:/bin/bash\n"),
    entry("etc/shadow", value="root:$6$published:1::::::\nalarm:$6$published:1::::::\nsvc:!*:1::::::\n"
                              "erin:$6$published:1::::::\nempty::1::::::\n", mode=0o600),
    entry("etc/group", value="root:x:0:root\nwheel:x:998:alarm,erin\nalarm:x:1000:\n"),
    entry("etc/gshadow", value="wheel:!:alarm:alarm,erin\nalarm:!::\n", mode=0o600),
    entry("etc/subuid", value="alarm:100000:65536\nerin:165536:65536\n"),
    entry("etc/shadow-", value="root:$6$published:1::::::\n", mode=0o600),
    entry("home/alarm/.bashrc", value="x"),
    entry("root/.ssh/authorized_keys", value="ssh-ed25519 AAAA"),
    entry("etc/machine-id", value="0123456789abcdef0123456789abcdef\n", mode=0o444),
    entry("var/lib/dbus/machine-id", value="0123456789abcdef0123456789abcdef\n"),
    entry("var/lib/systemd/random-seed", value="seed"),
    entry("etc/ssh/ssh_host_ed25519_key", value="private", mode=0o600),
    entry("etc/ssh/ssh_host_ed25519_key.pub", value="public"),
    entry("etc/ssh/sshd_config", value="config\n"),
    entry("etc/skel/.bashrc", value="skel"),
])
r.sanitize_accounts(root, None)
r.reset_identity(root, None)
read = lambda rel: (root / rel).read_text()
assert read("etc/passwd") == (
    "root:x:0:0:root:/root:/bin/bash\nsvc:x:972:972::/:/usr/bin/nologin\n"
    "erin:x:1001:1001::/home/erin:/bin/bash\n")
assert read("etc/shadow") == "root:!:1::::::\nsvc:!*:1::::::\nerin:!:1::::::\nempty:!:1::::::\n"
assert mode(root / "etc/shadow") == 0o600 and mode(root / "etc/gshadow") == 0o600
assert read("etc/group") == "root:x:0:root\nwheel:x:998:erin\n"
assert read("etc/gshadow") == "wheel:!::erin\n"
assert read("etc/subuid") == "erin:165536:65536\n"
assert read("etc/machine-id") == ""
assert read("etc/ssh/sshd_config") == "config\n"
for gone in ("etc/shadow-", "home/alarm", "root/.ssh/authorized_keys", "var/lib/dbus/machine-id",
             "var/lib/systemd/random-seed", "etc/ssh/ssh_host_ed25519_key", "etc/ssh/ssh_host_ed25519_key.pub"):
    assert not os.path.lexists(root / gone), gone
assert not [p for p in root.rglob("*") if p.is_file() and "published" in p.read_text()]

# The login user gets the requested hash, even when the base already had one.
r.create_user(root, "erin", "Erin", "$6$chosen", ["wheel"], None, False)
assert "erin:$6$chosen:" in read("etc/shadow") and read("etc/shadow").count("erin:") == 1
r.create_user(root, "alarm", "Mine", "!", ["wheel"], None, False)
assert "alarm:!:" in read("etc/shadow") and "wheel:x:998:erin,alarm" in read("etc/group")
assert read("etc/sudoers.d/10-tom-wheel") == "%wheel ALL=(ALL:ALL) ALL\nDefaults editor=/usr/bin/nvim:/usr/bin/nano\n"
assert mode(root / "etc/sudoers.d/10-tom-wheel") == 0o440

# A passwd without any shadow entry for root still ends up locked.
bare = extract("bare", [entry("etc/passwd", value="root:x:0:0::/root:/bin/bash\n")])
r.sanitize_accounts(bare, None)
assert (bare / "etc/shadow").read_text().startswith("root:!:")
PY
pass "root is locked, alarm is removed and machine identity is reset"

# --- prebuilt Tom root as the base image -----------------------------------------
run_py <<'PY'
import json
from helpers import *
def tom_root(name, marker):
    return extract(name, [
        entry("etc/passwd", value="root:x:0:0::/root:/bin/bash\nimage:x:1000:1000::/home/image:/bin/bash\n"),
        entry("etc/shadow", value="root:!:1::::::\nimage:$6$published:1::::::\n", mode=0o600),
        entry("etc/group", value="root:x:0:root\nwheel:x:998:image\nimage:x:1000:\n"),
        entry("etc/tom/image-build.json", value=marker), entry("home/image/.bashrc", value="x"),
    ])
root = tom_root("prebuilt", json.dumps({"user": "image"}))
r.sanitize_accounts(root, None)
for rel in ("etc/passwd", "etc/shadow", "etc/group"):
    assert "image" not in (root / rel).read_text(), rel
assert not (root / "home/image").exists()
for index, marker in enumerate(('{"user": "../etc"}', '{"user": "root"}', "{}", "[]", "not json")):
    bad = tom_root(f"prebuilt-bad{index}", marker)
    refused("image marker", lambda: r.sanitize_accounts(bad, None))
PY
pass "the user of a prebuilt root is dropped like a stock account"

# --- package selection -----------------------------------------------------------
run_py <<'PY'
from helpers import *
def package(*depends):
    return {"arch": "aarch64", "depends": list(depends)}
repo = {
    "app": package("mesa", "zlib"), "mesa": package("libglvnd>=1.7", "zlib"),
    "libglvnd": package("mesa"), "zlib": package(), "self": package("self"),
    "a": package("b"), "b": package("c"), "c": package("a"),
}
# mesa and libglvnd need each other in Arch; the order is stable and complete.
assert r.resolve_packages(repo, "aarch64", ("app",)) == ["libglvnd", "zlib", "mesa", "app"]
assert r.resolve_packages(repo, "aarch64", ("libglvnd",)) == ["zlib", "mesa", "libglvnd"]
assert r.resolve_packages(repo, "aarch64", ("a", "self")) == ["c", "b", "a", "self"]
refused("missing from repository: nope", lambda: r.resolve_packages(repo, "aarch64", ("nope",)))
# Filesystem tools and sudo come along when mirrored.
assert {"btrfs-progs", "sudo"} <= set(r.required_packages("limine", "pacman", {"btrfs-progs": package(), "sudo": package()}))
assert "sudo" not in r.required_packages("limine", "pacman", {})
PY
pass "dependency cycles resolve in a stable order"

# --- owners, special modes and capabilities -----------------------------------
run_py <<'PY'
import base64
from helpers import *
caps = bytes.fromhex("0100000200200000000000000000000000000000")
other = bytes.fromhex("01000002ff000000000000000000000000000080")
calls = []
r.set_owner = lambda path, uid, gid: calls.append(("own", Path(path).name, uid, gid))
r.set_xattr = lambda path, name, value: calls.append(("cap", Path(path).name, name, value))
entries = [
    entry("tmp", "dir", mode=0o1777),
    entry("usr/bin/sudo", value="sudo", mode=0o4755),
    entry("usr/bin/write", value="write", mode=0o755, gid=5),
    entry("usr/bin/ping", value="ping", mode=0o755,
          pax={"SCHILY.xattr.security.capability": caps.decode("utf-8", "surrogateescape")}),
    entry("usr/bin/newuidmap", value="map", mode=0o755,
          pax={"LIBARCHIVE.xattr.security.capability": base64.b64encode(other).decode().rstrip("=")}),
    entry("etc/polkit-1/rules.d", "dir", mode=0o750, gid=102),
    entry("etc/link", "sym", "/etc/target", uid=7, gid=8),
    entry("var/lib/readonly", "dir", mode=0o555),
    entry("var/lib/readonly/file", value="inside"),
]
root = extract("meta", entries, privileged=True)
assert mode(root / "tmp") == 0o1777 and mode(root / "usr/bin/sudo") == 0o4755
assert mode(root / "etc/polkit-1/rules.d") == 0o750 and mode(root / "var/lib/readonly") == 0o555
os.chmod(root / "var/lib/readonly", 0o755)
assert ("own", "write", 0, 5) in calls and ("own", "rules.d", 0, 102) in calls and ("own", "link", 7, 8) in calls
assert ("cap", "ping", "security.capability", caps) in calls
assert ("cap", "newuidmap", "security.capability", other) in calls
# chown clears capabilities, so they must be applied after it.
assert calls.index(("own", "ping", 0, 0)) < calls.index(("cap", "ping", "security.capability", caps))

# Packages keep their metadata too, through real package archives.
calls.clear()
package = write_tar(TMP / "demo-1-1-any.pkg.tar", [
    entry(".PKGINFO", value="pkgname = demo\n"), entry("usr", "dir", mode=0o755),
    entry("usr/bin", "dir", mode=0o700), entry("usr/bin/su", value="su", mode=0o4755),
    entry("srv/mail", "dir", mode=0o2775, gid=12),
    entry("usr/bin/ping", value="new", mode=0o755,
          pax={"SCHILY.xattr.security.capability": caps.decode("utf-8", "surrogateescape")}),
])
before = mode(root / "usr/bin")
r.extract_package_payload(root, package, True)
assert mode(root / "usr/bin/su") == 0o4755 and mode(root / "usr/bin") == before
assert ("own", "mail", 0, 12) in calls and ("cap", "ping", "security.capability", caps) in calls

# Final ownership touches only the home directory, never system files.
calls.clear()
(root / "home/erin").mkdir()
(root / "home/erin/file").write_text("x")
r.finalize_ownership(root, "erin", 1000, 1000, True)
assert sorted(calls) == [("own", "erin", 1000, 1000), ("own", "file", 1000, 1000)], calls

# Unprivileged builds keep mode bits and skip owners and capabilities.
calls.clear()
plain = extract("plain", entries)
assert mode(plain / "usr/bin/sudo") == 0o4755 and not calls
os.chmod(plain / "var/lib/readonly", 0o755)

# A capability that cannot be stored fails the build instead of vanishing.
def reject(*_args):
    raise OSError("not supported")
r.set_xattr = reject
refused("cannot extract base tarball", lambda: extract("nocaps", entries, privileged=True))
PY
pass "owners, setuid/setgid/sticky bits and capabilities survive extraction"

# --- POSIX ACLs ----------------------------------------------------------------
run_py <<'PY'
import struct
from helpers import *
import posix_acl as acl

def ids(kind, name):
    return {("user", "erin"): 1001, ("group", "wheel"): 998}.get((kind, name))

# Layout from linux/posix_acl_xattr.h: version 2, then tag, permissions and id.
expected = struct.pack("<I", 2) + b"".join(struct.pack("<HHI", *entry) for entry in (
    (1, 7, 0xFFFFFFFF), (2, 6, 4), (2, 5, 1001), (4, 5, 0xFFFFFFFF), (8, 7, 998),
    (16, 7, 0xFFFFFFFF), (32, 0, 0xFFFFFFFF)))
for text in (
    "user::rwx,user:lp:rw-:4,user:erin:r-x,group::r-x,group:wheel:rwx,mask::rwx,other::---",
    "u::rwx\ng::r-x\no:---\nm:rwx\nu:1001:r-x\t#effective:r-x\nu:4:rw-\ng:998:rwx\n",
    "default:user::rwx,default:user:4:rw-,default:user:1001:r-x,default:group::r-x,"
    "default:group:998:rwx,default:mask::rwx,default:other::---",
):
    assert acl.encode(acl.parse_text(text, ids)) == expected, text
assert acl.decode(expected) == acl.parse_text(acl.to_text(acl.decode(expected)), None)
assert acl.parse_text("", ids) == [] and acl.is_minimal(acl.parse_text("u::rwx,g::r-x,o::r--", ids))
for bad in ("user::rwx", "u::rwx,g::r-x,o::r-x,u:1:rwx", "u::rwx,g::r-x,o::rwz", "u::rwx,g::r-x,o::r-x,x::rwx",
            "u::rwx,u::rwx,g::r-x,o::r-x", "u::rwx,g::r-x,o::r-x,m::rwx,u:nobody2:rwx",
            "u::rwx,g::r-x,o::r-x,m::rwx,u:x:rwx:4294967295", "u::rwx,g::r-x,o::r-x,m:1:rwx"):
    try:
        acl.parse_text(bad, ids)
    except acl.AclError:
        continue
    raise AssertionError(bad)
for bad in (b"", expected[:-1], b"\x01" + expected[1:], expected[:4] + b"\x40" + expected[5:]):
    try:
        acl.decode(bad)
    except acl.AclError:
        continue
    raise AssertionError(bad)

calls = []
r.set_owner = lambda *_args: None
r.set_xattr = lambda path, name, value: calls.append((Path(path).name, name, value))
rules = "user::rwx,user:erin:rw-,group::r-x,mask::rwx,other::---"
resolved = acl.encode(acl.parse_text(rules, ids))
raw = {"SCHILY.xattr.system.posix_acl_access": expected.decode("utf-8", "surrogateescape")}
entries = [
    # Named before etc/passwd exists: names resolve after extraction.
    entry("var/log/journal", "dir", mode=0o2755, pax={"SCHILY.acl.access": rules, "SCHILY.acl.default": rules}),
    entry("srv/raw", value="raw", mode=0o670, pax=raw),
    entry("srv/plain", value="x", pax={"SCHILY.acl.access": "user::rw-,group::r--,other::r--"}),
    entry("srv/twice", value="first", pax=raw), entry("srv/twice", value="second"),
    entry("etc/passwd", value="root:x:0:0::/root:/bin/sh\nerin:x:1001:1001::/home/erin:/bin/sh\n"),
]
root = extract("acl", entries, privileged=True)
assert calls == [("raw", acl.XATTR_ACCESS, expected), ("journal", acl.XATTR_ACCESS, resolved),
                 ("journal", acl.XATTR_DEFAULT, resolved)], calls
calls.clear()
extract("acl-plain", entries)
assert not calls
r.extract_package_payload(root, write_tar(TMP / "acl-1-1-any.pkg.tar", [
    entry("srv/pkg", value="x", pax={"SCHILY.acl.access": rules})]), True)
assert calls == [("pkg", acl.XATTR_ACCESS, resolved)]
refused("unknown user in ACL: ghost", lambda: extract("acl-ghost", [
    entry("srv/x", value="x", pax={"SCHILY.acl.access": rules.replace("erin", "ghost")})]))
refused("not a directory", lambda: extract("acl-file", [
    entry("srv/x", value="x", pax={"SCHILY.acl.default": rules.replace("erin", "1001")})]))
refused("unsupported ACL type", lambda: extract("acl-nfs", [
    entry("srv/x", value="x", pax={"SCHILY.acl.ace": "owner@:rwx::allow"})]))
# The host's accounts are never consulted, not even through a planted link.
(TMP / "host-passwd").write_text("erin:x:4242:4242::/:/bin/sh\n")
refused("unknown user in ACL: erin", lambda: extract("acl-link", [
    entry("etc/passwd", "sym", str(TMP / "host-passwd")),
    entry("srv/x", value="x", pax={"SCHILY.acl.access": rules})]))
PY
pass "POSIX ACLs are decoded, resolved in the target and reapplied"

# With real privileges, check the bytes against the kernel instead of a seam.
if (( EUID == 0 )) && [[ $(uname -s) == Linux ]]; then
  run_py <<'PY'
from helpers import *
import iso_build
text = "user::rwx,user:1001:rw-:1001,group::r-x,mask::rwx,other::---"
root = extract("real-acl", [
    entry("srv/dir", "dir", mode=0o2770, uid=5, gid=6, pax={"SCHILY.acl.access": text, "SCHILY.acl.default": text}),
    entry("srv/ping", value="x", mode=0o4755, pax={
        "SCHILY.xattr.security.capability": bytes.fromhex("0100000200200000000000000000000000000000").decode()}),
    entry("etc/passwd", value="root:x:0:0::/root:/bin/sh\n")], privileged=True)
assert r.read_acls(root / "srv/dir") == {"SCHILY.acl.access": text, "SCHILY.acl.default": text}
assert mode(root / "srv/dir") == 0o2770 and os.lstat(root / "srv/dir").st_uid == 5
assert "security.capability" in r.read_xattrs(root / "srv/ping") and mode(root / "srv/ping") == 0o4755
iso_build.write_root_archive(root, TMP / "real.tar.xz", 1700000000, {"ownership": "root"})
again = TMP / "real-again"
again.mkdir()
r.extract_base_tar(again, TMP / "real.tar.xz", 1700000000, True)
assert r.read_acls(again / "srv/dir") == r.read_acls(root / "srv/dir")
assert r.read_xattrs(again / "srv/ping") == r.read_xattrs(root / "srv/ping")
PY
  pass "ACLs and capabilities round-trip through the kernel and the ISO archive"
else
  pass "ACLs and capabilities round-trip through the kernel # SKIP needs root on Linux"
fi

# --- crafted links never reach the host ---------------------------------------
run_py <<'PY'
from helpers import *
host = TMP / "host"
host.mkdir()
(host / "secret").write_text("secret")
os.chmod(host, 0o711)
os.chmod(host / "secret", 0o604)
before = [(p, os.lstat(p).st_mode, os.lstat(p).st_nlink) for p in (host, host / "secret")]

refused("symlink escapes root", lambda: extract("lnk-dir", [
    entry("x", "sym", str(host)), entry("y", "lnk", "x/secret")]))
refused("symlink for a system directory", lambda: extract("home", [entry("home", "sym", str(host))]))
refused("symlink escapes root", lambda: extract("parent", [
    entry("etc", "dir", mode=0o755), entry("etc/systemd", "sym", str(host))]))
refused("replaces directory with symlink", lambda: extract("swap", [
    entry("srv", "dir", mode=0o777), entry("srv", "sym", str(host))]))
refused("hardlink target missing", lambda: extract("missing", [entry("y", "lnk", "nope")]))
refused("hardlink target is not a file", lambda: extract("dirlink", [
    entry("d", "dir", mode=0o755), entry("y", "lnk", "d")]))

# A hardlink to a symlink stays a symlink; it does not adopt its target.
root = extract("lnk-sym", [entry("x", "sym", str(host / "secret")), entry("y", "lnk", "x"),
                           entry("a", value="data"), entry("b", "lnk", "./a")])
assert (root / "y").is_symlink() and os.readlink(root / "y") == str(host / "secret")
assert os.path.samefile(root / "a", root / "b")

# Later build steps refuse to write through links a base image planted.
root = extract("late", [entry("etc/skel/.config/app", value="x"), entry("home/erin/.config", "sym", str(host)),
                        entry("etc/passwd", value="root:x:0:0::/root:/bin/sh\n"),
                        entry("etc/ssh", "sym", str(host)), entry("etc/evil", "sym", str(host))])
refused("symlink", lambda: r.create_user(root, "erin", "", "!", [], None, False))
refused("symlink escapes root", lambda: r.write_file(root, "etc/evil/file", "x"))
refused("symlink escapes root", lambda: r.reset_identity(root, None))

pkg_root = extract("pkg", [entry("opt", "dir", mode=0o755), entry("opt/x", "sym", str(host))])
refused("symlink escapes root", lambda: r.extract_package_payload(pkg_root, write_tar(
    TMP / "evil-1-1-any.pkg.tar", [entry("usr/y", "lnk", "opt/x/secret")])))
assert [(p, os.lstat(p).st_mode, os.lstat(p).st_nlink) for p in (host, host / "secret")] == before
assert sorted(p.name for p in host.iterdir()) == ["secret"]
PY
pass "hardlinks, symlinks and directory metadata cannot escape the staging root"

# --- version comparison and conflicts -----------------------------------------
run_py <<'PY'
from helpers import *
from vercmp import satisfies, vercmp
# Expected results follow pacman's own test/util/vercmptest.sh.
for a, b, want in (
    ("1.5.0", "1.5.0", 0), ("1.5.1", "1.5.0", 1), ("1.5.1", "1.5", 1),
    ("1.5.0-1", "1.5.0-1", 0), ("1.5.0-1", "1.5.0-2", -1), ("1.5.0-2", "1.5.1-1", -1),
    ("1.5", "1.5-1", 0), ("1.1-1", "1.1", 0), ("1.0-1", "1.1", -1), ("1.5b-1", "1.5-1", -1),
    ("1.5b", "1.5", -1), ("1.5b", "1.5.1", -1), ("1.0a", "1.0alpha", -1), ("1.0alpha", "1.0b", -1),
    ("1.0b", "1.0beta", -1), ("1.0beta", "1.0rc", -1), ("1.0rc", "1.0", -1),
    ("1.5.a", "1.5", 1), ("1.5.b", "1.5.a", 1), ("1.5.1", "1.5.b", 1),
    ("1.5.b-1", "1.5.b", 0), ("2.0", "2_0", 0), ("2.0_a", "2_0.a", 0), ("2.0a", "2.0.a", -1),
    ("2___a", "2_a", 1), ("0:1.0", "0:1.1", -1), ("1:1.0", "0:1.1", 1), ("1:1.0", "1.0", 1),
    ("1:1.0", "1.1", 1), ("1:1.1", "1.1", 1), ("10", "9", 1), ("007", "7", 0),
):
    assert vercmp(a, b) == want, (a, b, vercmp(a, b))
    assert vercmp(b, a) == -want, (b, a)
assert satisfies("2-1", ">=", "2") and not satisfies("2-1", "<", "2") and not satisfies("", "=", "1")

def pkg(version="1-1", provides=(), conflicts=()):
    return {"version": version, "provides": list(provides), "conflicts": list(conflicts)}

def check(**packages):
    r.check_conflicts(packages, list(packages))

check(foo=pkg("2-1", ["foo=2"], ["foo"]))
check(foo=pkg("2-1"), bar=pkg(conflicts=["foo<2"]))
check(foo=pkg("1:1-1"), bar=pkg(conflicts=["foo<2"]))
check(foo=pkg(provides=["cap"]), bar=pkg(conflicts=["cap<2"]))
check(foo=pkg(provides=["cap=3"]), bar=pkg(conflicts=["cap<2"]))
for first, second in (
    (pkg("1-1"), "foo<2"), (pkg("2-1"), "foo"), (pkg("2-1"), "foo=2"),
    (pkg(provides=["cap=1"]), "cap<2"), (pkg(provides=["cap"]), "cap"),
):
    refused("'bar' conflicts with foo", lambda: check(foo=first, bar=pkg(conflicts=[second])))
# Two providers replacing the same virtual package still exclude each other.
refused("conflicts with", lambda: check(a=pkg(provides=["virt"], conflicts=["virt"]),
                                        b=pkg(provides=["virt"], conflicts=["virt"])))
PY
pass "package conflicts ignore self, honour versions and match vercmp"

# --- keyring inspection ---------------------------------------------------------
run_py <<'PY'
from helpers import *
import pacman_keyring as k
ring = PROJECT / "packages/tom-keyring"
assert k.trusted_fingerprints(ring / "tom-trusted") == ["EFF5CBCC130A30F004410F07941E5D68BA5ABB36"]
def uid_packet(uid):
    return bytes([0xC0 | 13, len(uid)]) + uid
release = TMP / "release.gpg"
release.write_bytes(uid_packet(b"Tom Release <release@tom-linux.org>"))
assert k.user_ids(release) == ["Tom Release <release@tom-linux.org>"] and not k.placeholder_ids(release)
release.write_bytes(uid_packet(b"Tom Development Signing Key"))
assert k.placeholder_ids(release)
for test_uid in (
    b"Tom M6C Prep <m6c-prep@example.invalid>",
    b"Tom M6C Prep <m6c-prep@example.com>",
    b"Tom Release <release@example.org>",
    b"Tom Release <release@sub.example>",
    b"Tom Release <release@test.invalid>",
):
    release.write_bytes(uid_packet(test_uid))
    assert k.user_ids(release) == [test_uid.decode()] and k.placeholder_ids(release), test_uid
for broken in (b"-----BEGIN PGP PUBLIC KEY BLOCK-----", uid_packet(b"Tom")[:-1], b"\xcd"):
    release.write_bytes(broken)
    try:
        k.user_ids(release)
    except k.KeyringError:
        continue
    raise AssertionError(broken)
bad = TMP / "bad-trusted"
for text in ("EFF5CBCC130A30F004410F07941E5D68BA5ABB36\n", "\n"):
    bad.write_text(text)
    try:
        k.trusted_fingerprints(bad)
    except k.KeyringError:
        continue
    raise AssertionError(text)
PY
pass "keyring reader lists trusted keys and recognizes placeholder identities"

# A stable version cannot be assembled while the placeholder key is shipped.
mkdir -p "$TMP/stable/packages/tom-keyring"
printf '1.0.0\n' >"$TMP/stable/VERSION"
python3 - "$TMP/stable/packages/tom-keyring/tom.gpg" <<'PYKEY'
import sys
uid = b"Tom Development <replace-before-release@example.invalid>"
open(sys.argv[1], "wb").write(bytes([0xC0 | 13, len(uid)]) + uid)
PYKEY
printf 'artifact\n' >"$TMP/artifact.txt"
if out=$("$PROJECT_ROOT/bin/tom-release" assemble --root "$TMP/stable" --out "$TMP/release-out" \
  --artifact "$TMP/artifact.txt" --commit 0123456789abcdef --source-date-epoch 1700000000 2>&1); then
  fail "stable release with a placeholder key must fail"
fi
assert_contains "$out" "refusing stable release 1.0.0" "placeholder release refusal"
stable_error() {
  local message=$1
  shift
  if out=$("$PROJECT_ROOT/bin/tom-release" assemble --root "$TMP/stable" --out "$TMP/release-out" \
    --artifact "$TMP/artifact.txt" --commit 0123456789abcdef --source-date-epoch 1700000000 "$@" 2>&1); then
    fail "release must fail: $message"
  fi
  assert_contains "$out" "$message" "$message"
}
printf '1.0.0-dev\n' >"$TMP/stable/VERSION"
stable_error "still holds the placeholder key" --tag v1.0.0
printf '1.0.0\n' >"$TMP/stable/VERSION"
rm "$TMP/stable/packages/tom-keyring/tom.gpg"
stable_error "packages/tom-keyring/tom.gpg is missing"
pass "stable releases are blocked until the placeholder signing key is replaced"

printf '\nS0 root hardening checks passed.\n'
