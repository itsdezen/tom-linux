#!/usr/bin/env python3
"""Deterministic pacman repository and offline mirror builder.

`repo` builds a pacman repository layout (tom.db, tom.files, package tarballs)
from real `.pkg.tar.*` files or from a deterministic synthetic fixture.
`mirror` assembles per-architecture repositories and a `mirror.json` manifest
for the six Tom platforms. Tests use fixture packages; no network is used.
Signing is a seam: it invokes gpg (or $TOM_GPG) and never runs in fixture tests
unless a stub is provided.
"""

import base64
import gzip
import hashlib
import io
import json
import lzma
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pacman_keyring  # noqa: E402

PACKAGE_RE = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
PLATFORMS = {
    "x86": "x86_64",
    "aarch64": "aarch64",
    "aarch64-apple": "aarch64",
    "aarch64-qualcomm": "aarch64",
    "aarch64-n1x": "aarch64",
    "aarch64-gb10": "aarch64",
}
ARCHES = ("x86_64", "aarch64")
PACKAGE_ARCHES = ("any", "x86_64", "aarch64")
METADATA_NAMES = {".PKGINFO", ".BUILDINFO", ".MTREE", ".INSTALL", ".CHANGELOG"}
DEFAULT_URL = "https://github.com/itsdezen/tom-linux"
MAX_SIGNATURE_SIZE = 16384  # repo-add's limit


class BuildError(Exception):
    pass


def parse_epoch(value=None):
    if value is not None:
        try:
            epoch = int(value)
        except ValueError:
            raise BuildError(f"invalid source date epoch: {value}")
    else:
        env = os.environ.get("SOURCE_DATE_EPOCH")
        if env:
            try:
                epoch = int(env)
            except ValueError:
                raise BuildError(f"invalid SOURCE_DATE_EPOCH: {env}")
        else:
            epoch = int(time.time())
    if epoch < 0:
        raise BuildError("source date epoch must be non-negative")
    return epoch


def validate_name(name, what="package"):
    if not isinstance(name, str) or not PACKAGE_RE.match(name):
        raise BuildError(f"invalid {what} name: {name!r}")
    return name


def zstd_raw_compress(data):
    """Emit a valid deterministic zstd frame using raw (stored) blocks."""
    out = bytearray(b"\x28\xb5\x2f\xfd")
    # FCS_Field_Size flag = 2 (4 bytes), Single_Segment_Flag = 1.
    out.append(0xA0)
    out += len(data).to_bytes(4, "little")
    chunk_size = 65536
    if not data:
        out += (1).to_bytes(3, "little")
        return bytes(out)
    offset = 0
    while offset < len(data):
        chunk = data[offset:offset + chunk_size]
        offset += len(chunk)
        last = 1 if offset >= len(data) else 0
        header = (len(chunk) << 3) | last
        out += header.to_bytes(3, "little")
        out += chunk
    return bytes(out)


def zstd_raw_decompress(data):
    if len(data) < 5 or data[:4] != b"\x28\xb5\x2f\xfd":
        raise BuildError("not a zstd frame")
    pos = 4
    fhd = data[pos]
    pos += 1
    fcs_flag = (fhd >> 6) & 3
    single = (fhd >> 5) & 1
    checksum = (fhd >> 2) & 1
    dict_flag = fhd & 3
    if not single:
        pos += 1  # Window_Descriptor
    pos += (0, 1, 2, 4)[dict_flag]
    if fcs_flag == 0:
        fcs_size = 1 if single else 0
    elif fcs_flag == 1:
        fcs_size = 2
    elif fcs_flag == 2:
        fcs_size = 4
    else:
        fcs_size = 8
    pos += fcs_size
    out = bytearray()
    while pos < len(data):
        if pos + 3 > len(data):
            raise BuildError("truncated zstd block header")
        header = int.from_bytes(data[pos:pos + 3], "little")
        pos += 3
        last = header & 1
        block_type = (header >> 1) & 3
        size = header >> 3
        if block_type == 0:
            if pos + size > len(data):
                raise BuildError("truncated zstd raw block")
            out += data[pos:pos + size]
            pos += size
        elif block_type == 1:
            if pos >= len(data):
                raise BuildError("truncated zstd RLE block")
            out += bytes([data[pos]]) * size
            pos += 1
        else:
            raise BuildError("compressed zstd block needs the zstd tool")
        if last:
            pos += 4 if checksum else 0
            break
    if pos != len(data):
        raise BuildError("unexpected trailing bytes after zstd frame")
    return bytes(out)


def decompress_zstd(data):
    try:
        return zstd_raw_decompress(data)
    except BuildError as exc:
        zstd = shutil.which("zstd")
        if not zstd:
            raise BuildError(f"cannot read zstd package: {exc} and zstd is not installed")
        proc = subprocess.run([zstd, "-dc"], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if proc.returncode != 0:
            raise BuildError("zstd failed to decompress package: " + proc.stderr.decode("utf-8", "replace").strip())
        return proc.stdout


def gzip_bytes(data, epoch):
    out = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=out, mtime=epoch) as gz:
        gz.write(data)
    return out.getvalue()


def tar_bytes(entries, epoch):
    """entries: list of (name, mode, bytes or None for dir)."""
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w", format=tarfile.GNU_FORMAT) as tar:
        seen_dirs = set()
        for name, mode, data in entries:
            name = name.lstrip("/")
            if data is None:
                dirs = [name.rstrip("/")]
            else:
                parts = name.split("/")[:-1]
                dirs = []
                for i in range(1, len(parts) + 1):
                    dirs.append("/".join(parts[:i]))
            for dirname in dirs:
                if not dirname or dirname in seen_dirs:
                    continue
                seen_dirs.add(dirname)
                info = tarfile.TarInfo(dirname)
                info.type = tarfile.DIRTYPE
                info.mode = 0o755
                info.uid = 0
                info.gid = 0
                info.uname = "root"
                info.gname = "root"
                info.mtime = epoch
                tar.addfile(info)
            if data is None:
                continue
            info = tarfile.TarInfo(name)
            info.type = tarfile.REGTYPE
            info.mode = mode
            info.size = len(data)
            info.uid = 0
            info.gid = 0
            info.uname = "root"
            info.gname = "root"
            info.mtime = epoch
            tar.addfile(info, io.BytesIO(data))
    return out.getvalue()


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


def parse_pkginfo(text):
    info = {"depends": [], "provides": [], "conflicts": [], "replaces": [], "license": [], "optdepends": [], "groups": []}
    mapping = {
        "pkgname": "name",
        "pkgbase": "base",
        "pkgver": "pkgver",
        "pkgdesc": "desc",
        "url": "url",
        "builddate": "builddate",
        "packager": "packager",
        "size": "isize",
        "arch": "arch",
    }
    list_mapping = {
        "depend": "depends",
        "provides": "provides",
        "conflict": "conflicts",
        "conflicts": "conflicts",
        "replaces": "replaces",
        "license": "license",
        "optdepend": "optdepends",
        # pacman refuses a package whose groups differ from the database entry.
        "group": "groups",
    }
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or " = " not in line:
            continue
        key, value = line.split(" = ", 1)
        if key in mapping:
            info[mapping[key]] = value
        elif key in list_mapping:
            info[list_mapping[key]].append(value)
    if not info.get("license"):
        info["license"] = ["MIT"]
    return info


def clean_member_name(name):
    while name.startswith("./"):
        name = name[2:]
    return name.lstrip("/")


def read_real_package(path):
    path = Path(path)
    if not path.is_file():
        raise BuildError(f"package not found: {path}")
    data = path.read_bytes()
    name = path.name
    if name.endswith(".pkg.tar.zst"):
        tar_data = decompress_zstd(data)
    elif name.endswith(".pkg.tar.gz"):
        tar_data = gzip.decompress(data)
    elif name.endswith(".pkg.tar.xz"):
        tar_data = lzma.decompress(data)
    elif name.endswith(".pkg.tar"):
        tar_data = data
    else:
        raise BuildError(f"not a pacman package tarball: {name}")
    try:
        with tarfile.open(fileobj=io.BytesIO(tar_data), mode="r:") as tar:
            members = tar.getmembers()
            pkginfo = None
            for member in members:
                if clean_member_name(member.name) == ".PKGINFO" and member.isfile():
                    handle = tar.extractfile(member)
                    if handle is not None:
                        pkginfo = handle.read().decode("utf-8", "replace")
                    break
            if pkginfo is None:
                raise BuildError(f"{name}: missing .PKGINFO")
            files = []
            for member in members:
                clean = clean_member_name(member.name)
                if not clean or clean in METADATA_NAMES:
                    continue
                if member.isfile() or member.issym() or member.islnk():
                    files.append(clean)
    except tarfile.TarError as exc:
        raise BuildError(f"{name}: invalid package tar: {exc}")
    info = parse_pkginfo(pkginfo)
    for key in ("name", "pkgver", "arch"):
        if not info.get(key):
            raise BuildError(f"{name}: .PKGINFO missing {key}")
    validate_name(info["name"])
    if info["arch"] not in PACKAGE_ARCHES:
        raise BuildError(f"{name}: unsupported arch {info['arch']!r}")
    if not re.match(r"^[A-Za-z0-9@._+:-]+-[0-9]+$", info["pkgver"]):
        # Accept any non-empty pkgver containing a release; still safe for dirs.
        if "/" in info["pkgver"] or " " in info["pkgver"]:
            raise BuildError(f"{name}: invalid pkgver {info['pkgver']!r}")
    info.update({
        "filename": name,
        "path": str(path),
        "base": info.get("base") or info["name"],
        "desc": info.get("desc", ""),
        "url": info.get("url", DEFAULT_URL),
        "packager": info.get("packager", "Tom <tom@example.invalid>"),
        "builddate": int(info.get("builddate", 0) or 0),
        "isize": int(info.get("isize", 0) or 0),
        "csize": len(data),
        "sha256": sha256_bytes(data),
        "files": sorted(set(files)),
    })
    return info


def valid_pkgver(version, rel):
    if not isinstance(version, str) or not version or re.search(r"[\s/]", version):
        raise BuildError(f"invalid package version: {version!r}")
    if not isinstance(rel, int) or rel < 1:
        raise BuildError(f"invalid package rel: {rel!r}")
    return f"{version}-{rel}"


def fixture_package_metadata(spec, epoch, compression="zst"):
    name = validate_name(spec.get("name"))
    version = spec.get("version")
    rel = spec.get("rel", 1)
    pkgver = valid_pkgver(version, rel)
    arch = spec.get("arch", "any")
    if arch not in PACKAGE_ARCHES:
        raise BuildError(f"{name}: unsupported fixture arch {arch!r}")
    files = spec.get("files", {})
    if not isinstance(files, dict):
        raise BuildError(f"{name}: fixture files must be an object")
    payload = []
    for path, value in sorted(files.items()):
        clean = str(path).lstrip("/")
        if not clean or ".." in Path(clean).parts or clean in METADATA_NAMES:
            raise BuildError(f"{name}: invalid fixture file path {path!r}")
        mode = 0o644
        if isinstance(value, dict):
            mode = int(str(value.get("mode", "0644")), 8)
            content = value.get("content", "")
        else:
            content = value
        if isinstance(content, bytes):
            data = content
        else:
            data = str(content).encode("utf-8")
        payload.append((clean, mode, data))
    if len({p for p, _, _ in payload}) != len(payload):
        raise BuildError(f"{name}: duplicate fixture payload path")
    isize = sum(len(data) for _, _, data in payload)
    depends = list(spec.get("depends", []) or [])
    provides = list(spec.get("provides", []) or [])
    conflicts = list(spec.get("conflicts", []) or [])
    for label, values in (("depends", depends), ("provides", provides), ("conflicts", conflicts)):
        for value in values:
            if not isinstance(value, str) or not value:
                raise BuildError(f"{name}: invalid {label} entry {value!r}")
    license_values = list(spec.get("license", ["MIT"]) or ["MIT"])
    lines = [
        "# Generated by tom-repo-build fixture mode",
        f"pkgname = {name}",
        f"pkgbase = {name}",
        f"pkgver = {pkgver}",
        f"pkgdesc = {spec.get('description', '')}",
        f"url = {spec.get('url', DEFAULT_URL)}",
        f"builddate = {epoch}",
        "packager = Tom <tom@example.invalid>",
        f"size = {isize}",
        f"arch = {arch}",
    ]
    for item in license_values:
        lines.append(f"license = {item}")
    for item in depends:
        lines.append(f"depend = {item}")
    for item in provides:
        lines.append(f"provides = {item}")
    for item in conflicts:
        lines.append(f"conflict = {item}")
    for item in spec.get("replaces", []) or []:
        lines.append(f"replaces = {item}")
    pkginfo = ("\n".join(lines) + "\n").encode("utf-8")
    entries = [(".PKGINFO", 0o644, pkginfo)] + payload
    raw_tar = tar_bytes(entries, epoch)
    if compression == "zst":
        blob = zstd_raw_compress(raw_tar)
        suffix = ".pkg.tar.zst"
    elif compression == "gz":
        blob = gzip_bytes(raw_tar, epoch)
        suffix = ".pkg.tar.gz"
    else:
        raise BuildError(f"unsupported fixture compression: {compression}")
    filename = f"{name}-{pkgver}-{arch}{suffix}"
    info = {
        "name": name,
        "base": name,
        "pkgver": pkgver,
        "version": version,
        "rel": rel,
        "desc": spec.get("description", ""),
        "url": spec.get("url", DEFAULT_URL),
        "packager": "Tom <tom@example.invalid>",
        "builddate": epoch,
        "isize": isize,
        "csize": len(blob),
        "sha256": sha256_bytes(blob),
        "arch": arch,
        "license": license_values,
        "depends": depends,
        "provides": provides,
        "conflicts": conflicts,
        "replaces": list(spec.get("replaces", []) or []),
        "files": sorted(p for p, _, _ in payload),
        "filename": filename,
        "blob": blob,
    }
    return info


def load_fixture_spec(path):
    path = Path(path)
    if not path.is_file():
        raise BuildError(f"fixture not found: {path}")
    try:
        spec = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise BuildError(f"cannot parse fixture {path}: {exc}")
    if not isinstance(spec, dict):
        raise BuildError("fixture must be a JSON object")
    packages = spec.get("packages")
    if not isinstance(packages, list):
        raise BuildError("fixture must contain a packages array")
    seen = set()
    for pkg in packages:
        if not isinstance(pkg, dict):
            raise BuildError("fixture package entries must be objects")
        name = validate_name(pkg.get("name"))
        if name in seen:
            raise BuildError(f"duplicate fixture package: {name}")
        seen.add(name)
    return spec


def sign_file(path, key):
    if not key:
        raise BuildError("signing requested without a key")
    path = Path(path)
    gpg = os.environ.get("TOM_GPG") or "gpg"
    if "/" in gpg:
        if not Path(gpg).is_file():
            raise BuildError(f"gpg not found for signing (tried {gpg})")
    elif shutil.which(gpg) is None:
        raise BuildError(f"gpg not found for signing (tried {gpg})")
    sig = Path(str(path) + ".sig")
    if sig.exists():
        sig.unlink()
    try:
        proc = subprocess.run(
            [gpg, "--batch", "--yes", "--no-armor", "--local-user", key, "--detach-sign", "--output", str(sig), str(path)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    except OSError as exc:
        raise BuildError(f"gpg not found for signing (tried {gpg}): {exc}")
    if proc.returncode != 0:
        raise BuildError(
            "gpg failed to sign " + path.name + ": " + proc.stderr.decode("utf-8", "replace").strip()
        )
    if not sig.is_file():
        raise BuildError("gpg did not create signature for " + path.name)
    return sig


def signature_b64(sig_path):
    """Encode a detached package signature under the same limits as repo-add."""
    name = Path(sig_path).name
    try:
        data = Path(sig_path).read_bytes()
    except OSError as exc:
        raise BuildError(f"cannot read package signature {sig_path}: {exc}")
    if b"BEGIN PGP SIGNATURE" in data:
        raise BuildError(f"cannot use armored signature for a package: {name}")
    if not data or len(data) > MAX_SIGNATURE_SIZE:
        raise BuildError(f"invalid package signature size: {name}")
    return base64.b64encode(data).decode("ascii")


def default_verify_keyrings():
    """Pacman's packaged public keyrings, when building on an Arch system."""
    directory = Path("/usr/share/pacman/keyrings")
    return sorted(str(path) for path in directory.glob("*.gpg")) if directory.is_dir() else []


def verify_signature(package, sig, keyrings):
    """Check a detached signature with gpgv against explicit public keyrings."""
    package, sig = Path(package), Path(sig)
    if not keyrings:
        raise BuildError(
            f"no keyring to verify {sig.name}: pass --verify-keyring FILE (repeatable)"
        )
    gpgv = os.environ.get("TOM_GPGV") or "gpgv"
    command = [gpgv, "--status-fd", "1"]
    with tempfile.TemporaryDirectory(prefix="tom-keyrings-") as scratch:
        for index, keyring in enumerate(keyrings):
            path = Path(keyring)
            if not path.is_file():
                raise BuildError(f"verification keyring not found: {keyring}")
            if path.read_bytes().startswith(b"-----BEGIN PGP"):
                try:
                    data = pacman_keyring.dearmor(path.read_bytes())
                except pacman_keyring.KeyringError as exc:
                    raise BuildError(f"cannot read verification keyring {keyring}: {exc}")
                path = Path(scratch) / f"{index}.gpg"
                path.write_bytes(data)
            # gpgv resolves names without a slash inside the GnuPG home.
            command += ["--keyring", str(path.resolve())]
        command += [str(sig), str(package)]
        try:
            proc = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        except OSError as exc:
            raise BuildError(f"gpgv not found for signature verification (tried {gpgv}): {exc}")
    status = {
        line.split()[1] for line in proc.stdout.decode("utf-8", "replace").splitlines()
        if line.startswith("[GNUPG:] ") and len(line.split()) > 1
    }
    # Like pacman, accept a valid signature whose key has since expired; a
    # revoked key or expired signature is refused even if gpgv exits 0.
    if (proc.returncode != 0 or "VALIDSIG" not in status
            or status & {"BADSIG", "ERRSIG", "EXPSIG", "REVKEYSIG"}):
        detail = proc.stderr.decode("utf-8", "replace").strip().replace("\n", "; ")
        raise BuildError(
            f"signature verification failed for {package.name}: {detail or 'no valid signature'}"
        )


def desc_text(pkg):
    lines = [
        "%FILENAME%", pkg["filename"], "",
        "%NAME%", pkg["name"], "",
        "%BASE%", pkg.get("base", pkg["name"]), "",
        "%VERSION%", pkg["pkgver"], "",
        "%DESC%", pkg.get("desc", ""), "",
        "%CSIZE%", str(pkg["csize"]), "",
        "%ISIZE%", str(pkg["isize"]), "",
        "%SHA256SUM%", pkg["sha256"], "",
    ]
    if pkg.get("pgpsig"):
        lines += ["%PGPSIG%", pkg["pgpsig"], ""]
    lines += [
        "%URL%", pkg.get("url", DEFAULT_URL), "",
        "%LICENSE%",
    ]
    lines += list(pkg.get("license", ["MIT"])) + ["", "%ARCH%", pkg["arch"], "", "%BUILDDATE%", str(pkg["builddate"]), ""]
    lines += ["%PACKAGER%", pkg.get("packager", "Tom <tom@example.invalid>"), ""]
    for key, label in (
        ("groups", "GROUPS"),
        ("replaces", "REPLACES"), ("conflicts", "CONFLICTS"), ("provides", "PROVIDES"),
        ("depends", "DEPENDS"), ("optdepends", "OPTDEPENDS"),
    ):
        values = pkg.get(key) or []
        if values:
            lines += [f"%{label}%"] + list(values) + [""]
    return "\n".join(lines).rstrip("\n") + "\n"


def files_text(pkg):
    lines = ["%FILES%"] + list(pkg.get("files", []))
    return "\n".join(lines).rstrip("\n") + "\n"


def write_repo(repo_dir, db_name, packages, epoch, sign_key=None):
    repo_dir = Path(repo_dir)
    repo_dir.mkdir(parents=True, exist_ok=True)
    packages = sorted(packages, key=lambda p: p["name"])
    seen = set()
    for pkg in packages:
        if pkg["name"] in seen:
            raise BuildError(f"duplicate package name in repository: {pkg['name']}")
        seen.add(pkg["name"])
    db_entries = []
    files_entries = []
    for pkg in packages:
        dirname = f"{pkg['name']}-{pkg['pkgver']}"
        if "/" in dirname or dirname in (".", ".."):
            raise BuildError(f"unsafe repository entry name: {dirname}")
        desc = desc_text(pkg).encode("utf-8")
        files = files_text(pkg).encode("utf-8")
        db_entries.append((f"{dirname}/desc", 0o644, desc))
        files_entries.append((f"{dirname}/desc", 0o644, desc))
        files_entries.append((f"{dirname}/files", 0o644, files))

    db_tar = f"{db_name}.db.tar.gz"
    files_tar = f"{db_name}.files.tar.gz"
    db_path = repo_dir / db_tar
    files_path = repo_dir / files_tar
    db_path.write_bytes(gzip_bytes(tar_bytes(db_entries, epoch), epoch))
    files_path.write_bytes(gzip_bytes(tar_bytes(files_entries, epoch), epoch))
    os.utime(db_path, (epoch, epoch))
    os.utime(files_path, (epoch, epoch))

    def epoch_symlink(link, target):
        if link.exists() or link.is_symlink():
            link.unlink()
        link.symlink_to(target)
        try:
            os.utime(link, (epoch, epoch), follow_symlinks=False)
        except (OSError, NotImplementedError):
            pass

    for link_name, target in ((f"{db_name}.db", db_tar), (f"{db_name}.files", files_tar)):
        epoch_symlink(repo_dir / link_name, target)

    signed = False
    if sign_key:
        sign_file(db_path, sign_key)
        sign_file(files_path, sign_key)
        for link_name, target in ((f"{db_name}.db.sig", db_tar + ".sig"), (f"{db_name}.files.sig", files_tar + ".sig")):
            epoch_symlink(repo_dir / link_name, target)
        signed = True

    return {
        "db": f"{db_name}.db",
        "db_tar_gz": db_tar,
        "files": f"{db_name}.files",
        "files_tar_gz": files_tar,
        "db_sha256": sha256_file(db_path),
        "files_sha256": sha256_file(files_path),
        "packages": [p["name"] for p in packages],
        "signed": signed,
    }


def collect_fixture_packages(fixture_path, epoch, compression, arch=None, repo_dir=None, sign_key=None, sign_packages=False):
    spec = load_fixture_spec(fixture_path)
    selected = []
    for raw in spec["packages"]:
        meta = fixture_package_metadata(raw, epoch, compression)
        if arch is not None and meta["arch"] not in (arch, "any"):
            continue
        selected.append(meta)
    if repo_dir is not None:
        repo_dir = Path(repo_dir)
        repo_dir.mkdir(parents=True, exist_ok=True)
        for meta in selected:
            dest = repo_dir / meta["filename"]
            dest.write_bytes(meta["blob"])
            os.utime(dest, (epoch, epoch))
            meta["path"] = str(dest)
            if sign_key and sign_packages:
                meta["pgpsig"] = signature_b64(sign_file(dest, sign_key))
            else:
                # Never leave a signature of an earlier build next to new bytes.
                Path(str(dest) + ".sig").unlink(missing_ok=True)
    return selected


def collect_real_packages(package_paths, repo_dir, arch=None, sign_key=None, sign_packages=False,
                          verify_keyrings=None, require_signatures=False):
    """Copy packages into the repository with a usable signature for each.

    With sign_packages every package is signed with the Tom key. Otherwise an
    upstream FILE.sig is verified, copied and embedded, so packages from Arch
    keep satisfying `SigLevel = Required`.
    """
    selected = []
    unsigned = []
    if verify_keyrings is None:
        verify_keyrings = default_verify_keyrings()
    repo_dir = Path(repo_dir)
    repo_dir.mkdir(parents=True, exist_ok=True)
    for source in package_paths:
        meta = read_real_package(source)
        if arch is not None and meta["arch"] not in (arch, "any"):
            continue
        dest = repo_dir / meta["filename"]
        source_path = Path(source).resolve()
        if source_path != dest.resolve():
            shutil.copyfile(source_path, dest)
        meta["path"] = str(dest)
        if sign_key and sign_packages:
            meta["pgpsig"] = signature_b64(sign_file(dest, sign_key))
        else:
            source_sig, dest_sig = Path(str(source_path) + ".sig"), Path(str(dest) + ".sig")
            if source_sig.is_file():
                encoded = signature_b64(source_sig)
                # Verify the copy that will be served, not the input.
                verify_signature(dest, source_sig, verify_keyrings)
                if source_sig.resolve() != dest_sig.resolve():
                    shutil.copyfile(source_sig, dest_sig)
                meta["pgpsig"] = encoded
            else:
                dest_sig.unlink(missing_ok=True)
                unsigned.append(meta["filename"])
        selected.append(meta)
    if unsigned:
        shown = ", ".join(unsigned[:5]) + (", ..." if len(unsigned) > 5 else "")
        message = f"{len(unsigned)} package(s) have no signature: {shown}"
        if require_signatures:
            raise BuildError(message)
        print(f"warning: {message}; pacman refuses them with SigLevel = Required", file=sys.stderr)
    return selected


def gather_package_paths(package_args, package_dirs):
    paths = []
    for item in package_args or []:
        path = Path(item)
        if not path.is_file():
            raise BuildError(f"package not found: {path}")
        paths.append(str(path))
    for directory in package_dirs or []:
        directory = Path(directory)
        if not directory.is_dir():
            raise BuildError(f"packages directory not found: {directory}")
        for path in sorted(directory.iterdir()):
            if path.is_file() and ".pkg.tar" in path.name and not path.name.endswith(".sig"):
                paths.append(str(path))
    # Preserve order but remove exact duplicates.
    seen = set()
    unique = []
    for path in paths:
        resolved = str(Path(path).resolve())
        if resolved not in seen:
            seen.add(resolved)
            unique.append(path)
    return unique


def package_version_base(version):
    """The pkgver without its pkgrel, as a dependency expression compares it."""
    if not isinstance(version, str) or "-" not in version:
        return version
    head, tail = version.rsplit("-", 1)
    return head if tail.isdigit() else version


def build_repository(repo_dir, db_name, package_paths=None, fixture=None, epoch=0, compression="zst",
                     arch=None, sign_key=None, sign_packages=False,
                     verify_keyrings=None, require_signatures=False):
    repo_dir = Path(repo_dir)
    repo_dir.mkdir(parents=True, exist_ok=True)
    if fixture:
        packages = collect_fixture_packages(fixture, epoch, compression, arch=arch, repo_dir=repo_dir,
                                             sign_key=sign_key, sign_packages=sign_packages)
    else:
        packages = collect_real_packages(package_paths or [], repo_dir, arch=arch,
                                         sign_key=sign_key, sign_packages=sign_packages,
                                         verify_keyrings=verify_keyrings,
                                         require_signatures=require_signatures)
    if not packages:
        raise BuildError("no packages selected for repository")
    return write_repo(repo_dir, db_name, packages, epoch, sign_key=sign_key)


def add_signature_options(parser):
    parser.add_argument("--verify-keyring", action="append", metavar="FILE",
                        help="public keyring used to verify existing package signatures "
                             "(repeatable; default: /usr/share/pacman/keyrings/*.gpg)")
    parser.add_argument("--require-signatures", action="store_true",
                        help="fail when a package has no signature")


def repo_command(argv):
    import argparse
    parser = argparse.ArgumentParser(prog="tom-repo-build")
    parser.add_argument("--repo-dir", default="repo")
    parser.add_argument("--name", default="tom")
    parser.add_argument("--arch", choices=ARCHES)
    parser.add_argument("--package", action="append", default=[])
    parser.add_argument("--packages-dir", action="append", default=[])
    parser.add_argument("--fixture")
    parser.add_argument("--compression", choices=("zst", "gz"), default="zst")
    parser.add_argument("--sign-key", default=os.environ.get("TOM_REPO_SIGN_KEY"))
    parser.add_argument("--sign-packages", action="store_true")
    add_signature_options(parser)
    parser.add_argument("--source-date-epoch")
    args = parser.parse_args(argv)
    if not PACKAGE_RE.match(args.name):
        raise BuildError(f"invalid repository name: {args.name!r}")
    if args.fixture and (args.package or args.packages_dir):
        raise BuildError("--fixture cannot be combined with package inputs")
    if not args.fixture and not args.package and not args.packages_dir:
        raise BuildError("provide --fixture, --package or --packages-dir")
    epoch = parse_epoch(args.source_date_epoch)
    if args.fixture:
        result = build_repository(
            args.repo_dir, args.name, fixture=args.fixture, epoch=epoch,
            compression=args.compression, arch=args.arch,
            sign_key=args.sign_key, sign_packages=args.sign_packages,
        )
    else:
        paths = gather_package_paths(args.package, args.packages_dir)
        if not paths:
            raise BuildError("no .pkg.tar* packages found")
        result = build_repository(
            args.repo_dir, args.name, package_paths=paths, epoch=epoch,
            arch=args.arch, sign_key=args.sign_key, sign_packages=args.sign_packages,
            verify_keyrings=args.verify_keyring, require_signatures=args.require_signatures,
        )
    print(
        f"built repo {args.repo_dir}/{result['db']}: {len(result['packages'])} packages"
        + (" (signed)" if result["signed"] else "")
    )
    return 0


def mirror_command(argv):
    import argparse
    parser = argparse.ArgumentParser(prog="tom-mirror-build")
    parser.add_argument("--output", required=True)
    parser.add_argument("--name", default="tom")
    parser.add_argument("--platform", action="append", choices=tuple(PLATFORMS))
    parser.add_argument("--package", action="append", default=[])
    parser.add_argument("--packages-dir", action="append", default=[])
    parser.add_argument("--fixture")
    parser.add_argument("--compression", choices=("zst", "gz"), default="zst")
    parser.add_argument("--sign-key", default=os.environ.get("TOM_REPO_SIGN_KEY"))
    parser.add_argument("--sign-packages", action="store_true")
    add_signature_options(parser)
    parser.add_argument("--source-date-epoch")
    args = parser.parse_args(argv)
    if not PACKAGE_RE.match(args.name):
        raise BuildError(f"invalid repository name: {args.name!r}")
    if args.fixture and (args.package or args.packages_dir):
        raise BuildError("--fixture cannot be combined with package inputs")
    if not args.fixture and not args.package and not args.packages_dir:
        raise BuildError("provide --fixture, --package or --packages-dir")
    epoch = parse_epoch(args.source_date_epoch)
    platforms = args.platform or list(PLATFORMS)
    needed_arches = sorted({PLATFORMS[p] for p in platforms})
    output = Path(args.output)
    output.mkdir(parents=True, exist_ok=True)
    real_paths = None if args.fixture else gather_package_paths(args.package, args.packages_dir)
    if real_paths is not None and not real_paths:
        raise BuildError("no .pkg.tar* packages found")
    repositories = {}
    for arch in needed_arches:
        repo_dir = output / arch
        if args.fixture:
            result = build_repository(
                repo_dir, args.name, fixture=args.fixture, epoch=epoch,
                compression=args.compression, arch=arch,
                sign_key=args.sign_key, sign_packages=args.sign_packages,
            )
        else:
            result = build_repository(
                repo_dir, args.name, package_paths=real_paths, epoch=epoch,
                arch=arch, sign_key=args.sign_key, sign_packages=args.sign_packages,
                verify_keyrings=args.verify_keyring, require_signatures=args.require_signatures,
            )
        repositories[arch] = {
            "path": arch,
            "db": f"{arch}/{result['db']}",
            "files": f"{arch}/{result['files']}",
            "db_sha256": result["db_sha256"],
            "files_sha256": result["files_sha256"],
            "packages": len(result["packages"]),
            "package_names": result["packages"],
            "signed": result["signed"],
        }
    manifest = {
        "format": 1,
        "name": args.name,
        "offline": True,
        "source_date_epoch": epoch,
        "generated_at": epoch,
        "platforms": {p: {"arch": PLATFORMS[p], "repo": PLATFORMS[p]} for p in platforms},
        "repositories": repositories,
    }
    manifest_path = output / "mirror.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    os.utime(manifest_path, (epoch, epoch))
    print(
        f"built offline mirror {output}: {len(platforms)} platforms, "
        + ", ".join(f"{a}={repositories[a]['packages']} packages" for a in needed_arches)
    )
    return 0


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print("usage: repo_builder.py <repo|mirror> [options]", file=sys.stderr)
        return 0 if len(argv) >= 2 else 2
    command = argv[1]
    try:
        if command == "repo":
            return repo_command(argv[2:])
        if command == "mirror":
            return mirror_command(argv[2:])
        raise BuildError(f"unknown command: {command}")
    except BuildError as exc:
        print(f"tom-{command}-build: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
