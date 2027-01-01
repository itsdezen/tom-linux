#!/bin/bash
# S0 (repository and offline mirror builder) — deterministic synthetic package
# repositories (tom.db, tom.files, .pkg.tar.zst), real-package ingestion,
# fixture gpg signing seam, mirror layout/manifest, and T7 closure resolved
# against generated package metadata instead of only static lists.
# Hermetic: no network, no real gpg, no pacman, no makepkg.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

for tool in bin/tom-repo-build bin/tom-mirror-build; do
  assert_file "$PROJECT_ROOT/$tool"
  [[ -x $PROJECT_ROOT/$tool ]] || fail "$tool is not executable"
done
pass "repository and mirror builder tools are present"

cat >"$TMP/spec.json" <<'JSON'
{
  "packages": [
    {
      "name": "alpha",
      "version": "1.0.0",
      "rel": 1,
      "arch": "any",
      "description": "Alpha package",
      "depends": ["beta"],
      "provides": ["alpha-provider=1.0.0"],
      "conflicts": ["alpha-legacy"],
      "files": {
        "usr/share/alpha/hello.txt": "hello from alpha\n",
        "usr/bin/alpha-tool": {"content": "#!/bin/sh\necho alpha\n", "mode": "0755"}
      }
    },
    {
      "name": "beta",
      "version": "2.0.0",
      "rel": 1,
      "arch": "aarch64",
      "description": "Beta package",
      "files": {"usr/lib/beta/data.txt": "beta\n"}
    },
    {
      "name": "gamma",
      "version": "3.0.0",
      "rel": 1,
      "arch": "x86_64",
      "description": "Gamma package",
      "files": {"usr/lib/gamma/data.txt": "gamma\n"}
    }
  ]
}
JSON

# --- deterministic repository builder --------------------------------------
out=$(TOM_REPO_SIGN_KEY='' "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo" --name tom)
assert_contains "$out" "built repo" "repo build summary"
assert_contains "$out" "3 packages" "repo build package count"
[[ -f $TMP/repo/tom.db.tar.gz && -f $TMP/repo/tom.files.tar.gz ]] || fail "repo databases missing"
[[ -L $TMP/repo/tom.db && $(readlink "$TMP/repo/tom.db") == "tom.db.tar.gz" ]] ||
  fail "tom.db must be a symlink to tom.db.tar.gz"
[[ -L $TMP/repo/tom.files && $(readlink "$TMP/repo/tom.files") == "tom.files.tar.gz" ]] ||
  fail "tom.files must be a symlink to tom.files.tar.gz"
for f in alpha-1.0.0-1-any.pkg.tar.zst beta-2.0.0-1-aarch64.pkg.tar.zst gamma-3.0.0-1-x86_64.pkg.tar.zst; do
  [[ -f $TMP/repo/$f ]] || fail "missing fixture package $f"
done
pass "tom-repo-build writes tom.db, tom.files, symlinks and package tarballs"

python3 - "$PROJECT_ROOT" "$TMP/repo" <<'PY'
import io, re, sys, tarfile
from pathlib import Path
root = Path(sys.argv[1])
repo = Path(sys.argv[2])
sys.path.insert(0, str(root / "lib" / "tom"))
import repo_builder as rb

# DB entries and metadata fields.
with tarfile.open(repo / "tom.db", "r:*") as archive:
    names = sorted(m.name for m in archive.getmembers() if m.isfile())
    assert names == [
        "alpha-1.0.0-1/desc", "beta-2.0.0-1/desc", "gamma-3.0.0-1/desc",
    ], names
    alpha = archive.extractfile("alpha-1.0.0-1/desc").read().decode()
expected = [
    "%FILENAME%", "alpha-1.0.0-1-any.pkg.tar.zst", "%NAME%", "alpha",
    "%VERSION%", "1.0.0-1", "%ARCH%", "any", "%DEPENDS%", "beta",
    "%PROVIDES%", "alpha-provider=1.0.0", "%CONFLICTS%", "alpha-legacy",
    "%SHA256SUM%", "%LICENSE%", "MIT",
]
for needle in expected:
    assert needle in alpha, (needle, alpha)
with tarfile.open(repo / "tom.files", "r:*") as archive:
    files = archive.extractfile("alpha-1.0.0-1/files").read().decode()
    assert "usr/share/alpha/hello.txt" in files and "usr/bin/alpha-tool" in files
    assert archive.getmember("alpha-1.0.0-1/desc")

# Package tarball parses with the fixture zstd reader and carries .PKGINFO + payload.
meta = rb.read_real_package(repo / "alpha-1.0.0-1-any.pkg.tar.zst")
assert meta["name"] == "alpha" and meta["pkgver"] == "1.0.0-1" and meta["arch"] == "any"
assert meta["depends"] == ["beta"] and meta["provides"] == ["alpha-provider=1.0.0"]
assert meta["conflicts"] == ["alpha-legacy"]
assert sorted(meta["files"]) == ["usr/bin/alpha-tool", "usr/share/alpha/hello.txt"]
with tarfile.open(fileobj=io.BytesIO(rb.decompress_zstd((repo / "alpha-1.0.0-1-any.pkg.tar.zst").read_bytes())), mode="r:") as micro:
    info = micro.extractfile(".PKGINFO").read().decode()
    assert "depend = beta" in info and "provides = alpha-provider=1.0.0" in info
    assert "conflict = alpha-legacy" in info
    assert micro.extractfile("usr/bin/alpha-tool").read() == b"#!/bin/sh\necho alpha\n"
print("ok - repository metadata, files database and package tarball payload validate")
PY
pass "repository database and .pkg.tar.zst contents are valid"

# Rebuilding with the same epoch is byte-for-byte deterministic.
"$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" --repo-dir "$TMP/repo2" --name tom >/dev/null
for f in tom.db.tar.gz tom.files.tar.gz alpha-1.0.0-1-any.pkg.tar.zst beta-2.0.0-1-aarch64.pkg.tar.zst; do
  assert_eq "$(shasum -a 256 "$TMP/repo/$f" | awk '{print $1}')" \
    "$(shasum -a 256 "$TMP/repo2/$f" | awk '{print $1}')" "deterministic $f"
done
pass "repository and package builds are deterministic for a fixed SOURCE_DATE_EPOCH"

# Real package ingestion and arch filtering.
mkdir -p "$TMP/inputs"
cp "$TMP/repo"/alpha-*.pkg.tar.zst "$TMP/repo"/beta-*.pkg.tar.zst "$TMP/repo"/gamma-*.pkg.tar.zst "$TMP/inputs/"
out=$("$PROJECT_ROOT/bin/tom-repo-build" --packages-dir "$TMP/inputs" --repo-dir "$TMP/repo-arm" \
  --name tom --arch aarch64)
assert_contains "$out" "2 packages" "arch-filtered real package count"
python3 - "$TMP/repo-arm" <<'PY'
import sys, tarfile
from pathlib import Path
repo = Path(sys.argv[1])
with tarfile.open(repo / "tom.db", "r:*") as archive:
    names = sorted(m.name for m in archive.getmembers() if m.isfile())
assert names == ["alpha-1.0.0-1/desc", "beta-2.0.0-1/desc"], names
assert not (repo / "alpha-1.0.0-1-any.pkg.tar.zst.sig").exists()
print("ok - real package ingestion filters architecture from package metadata")
PY
pass "tom-repo-build ingests built packages and filters by architecture"

# Invalid fixtures/packages fail clearly.
cat >"$TMP/bad.json" <<'JSON'
{"packages":[{"name":"BadName","version":"1.0.0","files":{}}]}
JSON
if out=$("$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/bad.json" --repo-dir "$TMP/bad" 2>&1); then
  fail "invalid fixture package name must fail"
fi
assert_contains "$out" "invalid package name" "invalid fixture package error"
mkdir -p "$TMP/notpkg"
printf 'not a package\n' >"$TMP/notpkg/broken-1.0.0-1-any.pkg.tar.zst"
if out=$("$PROJECT_ROOT/bin/tom-repo-build" --package "$TMP/notpkg/broken-1.0.0-1-any.pkg.tar.zst" \
  --repo-dir "$TMP/notpkg/repo" 2>&1); then
  fail "invalid package tarball must fail"
fi
assert_contains "$out" "failed to decompress package" "invalid package error"
pass "invalid fixture and package inputs fail clearly"

# --- signing seam with a gpg stub ------------------------------------------
STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"
GPG_LOG="$TMP/gpg.log"
cat >"$STUB_BIN/gpg" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$GPG_LOG"
if [[ -e "$TMP/gpg-fail" ]]; then
  echo "gpg: signing failed (fixture)" >&2
  exit 1
fi
out=""
prev=""
for arg in "\$@"; do
  if [[ \$prev == "--output" ]]; then out=\$arg; fi
  prev=\$arg
done
if [[ -n \$out ]]; then
  if [[ -e "$TMP/gpg-armor" ]]; then
    printf -- '-----BEGIN PGP SIGNATURE-----\nfixture\n-----END PGP SIGNATURE-----\n' >"\$out"
  else
    printf 'binary fixture signature\n' >"\$out"
  fi
fi
SH
chmod +x "$STUB_BIN/gpg"
: >"$GPG_LOG"

out=$(TOM_GPG="$STUB_BIN/gpg" "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo-signed" --name tom --sign-key TESTKEY --sign-packages)
assert_contains "$out" "signed" "signed repo summary"
[[ -f $TMP/repo-signed/tom.db.tar.gz.sig && -L $TMP/repo-signed/tom.db.sig ]] ||
  fail "signed database signatures missing"
[[ -f $TMP/repo-signed/tom.files.tar.gz.sig && -L $TMP/repo-signed/tom.files.sig ]] ||
  fail "signed files database signatures missing"
[[ -f $TMP/repo-signed/alpha-1.0.0-1-any.pkg.tar.zst.sig ]] || fail "package signature missing"
python3 - "$TMP/repo-signed" <<'PYSIG'
import base64, sys, tarfile
from pathlib import Path
repo = Path(sys.argv[1])
sig = base64.b64encode((repo / "alpha-1.0.0-1-any.pkg.tar.zst.sig").read_bytes()).decode()
with tarfile.open(repo / "tom.db.tar.gz", "r:gz") as tar:
    desc = tar.extractfile("alpha-1.0.0-1/desc").read().decode()
assert "%PGPSIG%" in desc and sig in desc, "signed package desc must embed %PGPSIG%"
PYSIG
assert_contains "$(cat "$GPG_LOG")" "--no-armor --local-user TESTKEY --detach-sign" "gpg signing invocation"
assert_contains "$(cat "$GPG_LOG")" "tom.db.tar.gz" "gpg signs database"
assert_contains "$(cat "$GPG_LOG")" "alpha-1.0.0-1-any.pkg.tar.zst" "gpg signs package"
[[ $(grep -c -- '--detach-sign' "$GPG_LOG") == "5" ]] ||
  fail "expected 5 detached signatures (2 dbs + 3 packages), got $(grep -c -- '--detach-sign' "$GPG_LOG")"
pass "signing seam invokes gpg for database and package signatures"

touch "$TMP/gpg-fail"
if out=$(TOM_GPG="$STUB_BIN/gpg" "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo-sign-fail" --name tom --sign-key TESTKEY 2>&1); then
  fail "gpg failure must fail repository signing"
fi
assert_contains "$out" "gpg failed to sign" "gpg failure reported"
rm -f "$TMP/gpg-fail"
touch "$TMP/gpg-armor"
if out=$(TOM_GPG="$STUB_BIN/gpg" "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo-armor" --name tom --sign-key TESTKEY --sign-packages 2>&1); then
  fail "armored package signatures must be refused"
fi
assert_contains "$out" "cannot use armored signature" "armored signature error"
rm -f "$TMP/gpg-armor"
if out=$(TOM_GPG="$TMP/no-such-gpg" "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo-no-gpg" --name tom --sign-key TESTKEY 2>&1); then
  fail "missing gpg must fail signing"
fi
assert_contains "$out" "gpg not found" "missing gpg reported"
pass "signing failures are reported and never silently ignored"

# --- upstream signatures: verify, copy and embed ------------------------------
# The gpgv stub accepts a signature that holds the package's own SHA-256, so
# tampering with either file is detected without real keys.
cat >"$STUB_BIN/gpgv" <<'SH'
#!/bin/bash
[[ $1 == --status-fd && $2 == 1 && $3 == --keyring && $4 == /* ]] || exit 3
sig=${*: -2:1} data=${*: -1}
read -r sum state <"$sig"
if [[ $sum != "$(shasum -a 256 "$data" | awk '{print $1}')" ]]; then
  echo "[GNUPG:] BADSIG 0 fixture"
  echo "gpgv: BAD signature" >&2
  exit 1
fi
[[ $state != revoked ]] || echo "[GNUPG:] REVKEYSIG 0 fixture"
echo "[GNUPG:] VALIDSIG 0 fixture"
SH
chmod +x "$STUB_BIN/gpgv"
printf 'keyring\n' >"$TMP/upstream.gpg"
mkdir -p "$TMP/upstream"
cp "$TMP/repo/alpha-1.0.0-1-any.pkg.tar.zst" "$TMP/repo/beta-2.0.0-1-aarch64.pkg.tar.zst" "$TMP/upstream/"
sign_upstream() {
  local file=$1 state=${2:-good}
  printf '%s %s\n' "$(shasum -a 256 "$file" | awk '{print $1}')" "$state" >"$file.sig"
}
for file in "$TMP"/upstream/*.pkg.tar.zst; do sign_upstream "$file"; done
upstream_repo() {
  TOM_GPGV="$STUB_BIN/gpgv" "$PROJECT_ROOT/bin/tom-repo-build" --packages-dir "$TMP/upstream" \
    --name tom "$@"
}
upstream_repo --repo-dir "$TMP/repo-upstream" --verify-keyring "$TMP/upstream.gpg" --require-signatures >/dev/null
python3 - "$TMP/repo-upstream" <<'PYUP'
import base64, sys, tarfile
from pathlib import Path
repo = Path(sys.argv[1])
with tarfile.open(repo / "tom.db.tar.gz", "r:gz") as tar:
    for entry, name in (("alpha-1.0.0-1", "alpha-1.0.0-1-any"), ("beta-2.0.0-1", "beta-2.0.0-1-aarch64")):
        sig = (repo / f"{name}.pkg.tar.zst.sig").read_bytes()
        desc = tar.extractfile(f"{entry}/desc").read().decode()
        assert f"%PGPSIG%\n{base64.b64encode(sig).decode()}\n" in desc, desc
PYUP
pass "existing upstream signatures are verified, copied and embedded"

upstream_error() {
  local message=$1
  shift
  if out=$(upstream_repo --repo-dir "$TMP/repo-upstream-bad" "$@" 2>&1); then
    fail "repository build must fail: $message"
  fi
  assert_contains "$out" "$message" "$message"
}
alpha="$TMP/upstream/alpha-1.0.0-1-any.pkg.tar.zst"
upstream_error "verification keyring not found" --verify-keyring "$TMP/no-such.gpg"
printf '%064d good\n' 0 >"$alpha.sig"
upstream_error "signature verification failed for alpha-1.0.0-1-any.pkg.tar.zst: gpgv: BAD signature" \
  --verify-keyring "$TMP/upstream.gpg"
sign_upstream "$alpha" revoked
upstream_error "signature verification failed" --verify-keyring "$TMP/upstream.gpg"
: >"$alpha.sig"
upstream_error "invalid package signature size" --verify-keyring "$TMP/upstream.gpg"
rm -f "$alpha.sig"
upstream_error "1 package(s) have no signature: alpha-1.0.0-1-any.pkg.tar.zst" \
  --verify-keyring "$TMP/upstream.gpg" --require-signatures
out=$(upstream_repo --repo-dir "$TMP/repo-upstream" --verify-keyring "$TMP/upstream.gpg" 2>&1)
assert_contains "$out" "SigLevel = Required" "missing signature warning"
[[ ! -e $TMP/repo-upstream/alpha-1.0.0-1-any.pkg.tar.zst.sig ]] || fail "stale signature must not survive"
pass "tampered, revoked, empty and missing signatures are reported"

# Arch Linux ARM ships its keyring ASCII-armored, which gpgv cannot read.
python3 - "$PROJECT_ROOT" "$TMP" <<'PYARMOR'
import base64, sys
from pathlib import Path
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import pacman_keyring as k
tmp = Path(sys.argv[2])
first, second = b"\xcd\x05Alice" * 20, b"\xcd\x03Bob"
def armor(key, headers="Comment: fixture\n", crc=None):
    text = base64.encodebytes(key).decode()
    check = base64.b64encode(crc or k.crc24(key)).decode()
    return f"-----BEGIN PGP PUBLIC KEY BLOCK-----\n{headers}\n{text}={check}\n-----END PGP PUBLIC KEY BLOCK-----\n"
assert k.crc24(b"") == bytes.fromhex("b704ce") and k.crc24(b"123456789") == bytes.fromhex("21cf02")
(tmp / "binary.gpg").write_bytes(first + second)
(tmp / "armored.gpg").write_text(armor(first) + "text between\n" + armor(second, headers=""))
(tmp / "damaged.gpg").write_text(armor(first, crc=b"abc"))
assert k.dearmor((tmp / "binary.gpg").read_bytes()) == first + second
assert k.dearmor((tmp / "armored.gpg").read_bytes()) == first + second
assert k.dearmor(armor(first).replace("\n", "\r\n").encode()) == first
assert k.user_ids(tmp / "armored.gpg")[-1] == "Bob"
for bad in (b"", b"keyring\n", b"-----BEGIN PGP PUBLIC KEY BLOCK-----\n\n!!!!\n-----END PGP PUBLIC KEY BLOCK-----\n"):
    try:
        k.dearmor(bad)
    except k.KeyringError:
        continue
    raise AssertionError(bad)
PYARMOR
sign_upstream "$alpha"
cat >"$STUB_BIN/gpgv-armor" <<SH
#!/bin/bash
cmp -s "\$4" "$TMP/binary.gpg" || { echo "gpgv: invalid packet (ctb=2d)" >&2; exit 2; }
exec "$STUB_BIN/gpgv" "\$@"
SH
chmod +x "$STUB_BIN/gpgv-armor"
TOM_GPGV="$STUB_BIN/gpgv-armor" "$PROJECT_ROOT/bin/tom-repo-build" --packages-dir "$TMP/upstream" --name tom \
  --repo-dir "$TMP/repo-armored" --verify-keyring "$TMP/armored.gpg" --require-signatures >/dev/null
upstream_error "damaged ASCII-armored keyring" --verify-keyring "$TMP/damaged.gpg"
pass "ASCII-armored keyrings are converted for gpgv and damage is reported"

# pacman refuses a package whose groups are not the ones in the database.
python3 - "$TMP" <<'PYGROUP'
import io, sys, tarfile
from pathlib import Path
out = Path(sys.argv[1]) / "grouped"
out.mkdir()
for name, extra in (("tool", "group = base-devel\ngroup = modified\n"), ("plain", "")):
    info = f"pkgname = {name}\npkgver = 1-1\npkgdesc = x\narch = any\nsize = 1\nbuilddate = 1\n{extra}".encode()
    with tarfile.open(out / f"{name}-1-1-any.pkg.tar.gz", "w:gz") as tar:
        for path, data in ((".PKGINFO", info), (f"usr/share/{name}", b"x")):
            member = tarfile.TarInfo(path)
            member.size = len(data)
            tar.addfile(member, io.BytesIO(data))
PYGROUP
"$PROJECT_ROOT/bin/tom-repo-build" --packages-dir "$TMP/grouped" --name tom --repo-dir "$TMP/repo-groups" >/dev/null
assert_contains "$(tar -xOzf "$TMP/repo-groups/tom.db.tar.gz" tool-1-1/desc)" "%GROUPS%
base-devel
modified
" "package groups in the database"
assert_not_contains "$(tar -xOzf "$TMP/repo-groups/tom.db.tar.gz" plain-1-1/desc)" "%GROUPS%" "no empty groups"
pass "package groups reach the repository database"

# --- offline mirror builder ------------------------------------------------
out=$("$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" \
  --output "$TMP/mirror" --name tom)
assert_contains "$out" "built offline mirror" "mirror build summary"
assert_contains "$out" "6 platforms" "mirror platform count"
[[ -f $TMP/mirror/x86_64/tom.db && -f $TMP/mirror/aarch64/tom.db ]] ||
  fail "mirror per-arch repositories missing"
python3 - "$TMP/mirror" <<'PY'
import json, sys
from pathlib import Path
mirror = Path(sys.argv[1])
manifest = json.loads((mirror / "mirror.json").read_text())
assert manifest["format"] == 1 and manifest["offline"] is True
assert manifest["source_date_epoch"] == 1700000000
assert set(manifest["platforms"]) == {
    "x86", "aarch64", "aarch64-apple", "aarch64-qualcomm", "aarch64-n1x", "aarch64-gb10",
}
assert manifest["platforms"]["x86"]["arch"] == "x86_64"
for p in ("aarch64", "aarch64-apple", "aarch64-qualcomm", "aarch64-n1x", "aarch64-gb10"):
    assert manifest["platforms"][p]["arch"] == "aarch64", p
x86 = manifest["repositories"]["x86_64"]
arm = manifest["repositories"]["aarch64"]
assert x86["package_names"] == ["alpha", "gamma"], x86
assert arm["package_names"] == ["alpha", "beta"], arm
assert x86["packages"] == 2 and arm["packages"] == 2
for repo in (x86, arm):
    assert (mirror / repo["db"]).is_file()
    assert (mirror / repo["files"]).is_file()
    import hashlib
    assert hashlib.sha256((mirror / repo["db"]).read_bytes()).hexdigest() == repo["db_sha256"]
    assert hashlib.sha256((mirror / repo["files"]).read_bytes()).hexdigest() == repo["files_sha256"]
    assert repo["signed"] is False
print("ok - mirror manifest lists platforms, repositories, package filtering and hashes")
PY
pass "offline mirror layout has per-arch repos and manifest"

# Mirror determinism and platform subset/signing.
"$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" --output "$TMP/mirror2" --name tom >/dev/null
assert_eq "$(shasum -a 256 "$TMP/mirror/mirror.json" | awk '{print $1}')" \
  "$(shasum -a 256 "$TMP/mirror2/mirror.json" | awk '{print $1}')" "deterministic mirror manifest"
out=$("$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" --output "$TMP/mirror-arm" \
  --name tom --platform aarch64-apple)
assert_contains "$out" "1 platforms" "mirror platform subset"
[[ -d $TMP/mirror-arm/aarch64 && ! -e $TMP/mirror-arm/x86_64 ]] ||
  fail "platform subset must build only the needed architecture"
python3 - "$TMP/mirror-arm/mirror.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert list(m["platforms"]) == ["aarch64-apple"]
assert list(m["repositories"]) == ["aarch64"]
print("ok - mirror platform subset only builds its architecture")
PY
TOM_GPG="$STUB_BIN/gpg" "$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" \
  --output "$TMP/mirror-signed" --name tom --sign-key TESTKEY >/dev/null
[[ -f $TMP/mirror-signed/x86_64/tom.db.tar.gz.sig && -f $TMP/mirror-signed/aarch64/tom.db.tar.gz.sig ]] ||
  fail "mirror signing certificates missing"
python3 - "$TMP/mirror-signed/mirror.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert all(repo["signed"] for repo in m["repositories"].values())
print("ok - signed mirror records signatures")
PY
pass "mirror builder is deterministic, supports platform subsets and signing"

# --- T7 closure against generated package metadata -------------------------
python3 - "$PROJECT_ROOT" "$TMP/full-spec.json" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
out = Path(sys.argv[2])

def list_names(filename):
    entries = []
    path = root / "install" / filename
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            entries.extend(line.split())
    return entries

packages = {}
def add(name, arch="any", data=None):
    if name in packages:
        if packages[name]["arch"] != arch:
            # Prefer any when a package appears in a shared list.
            if arch == "any" or packages[name]["arch"] == "any":
                packages[name]["arch"] = "any"
        return
    info = {
        "name": name,
        "version": "0.57.2" if name == "hyprland" else "1.0.0",
        "rel": 1,
        "arch": arch,
        "description": f"Fixture package {name}",
        "url": "https://github.com/itsdezen/tom-linux",
        "license": ["MIT"],
        "depends": [],
        "provides": [],
        "conflicts": [],
        "files": {f"usr/share/doc/{name}/FIXTURE": "offline fixture\n"},
    }
    if data:
        info.update(data)
    packages[name] = info

for name in list_names("tom-base.packages"):
    add(name, "any")
for name in list_names("tom-x86_64-only.packages"):
    add(name, "x86_64")
for filename in (
    "tom-aarch64.packages", "tom-aarch64-apple.packages", "tom-aarch64-qualcomm.packages",
    "tom-aarch64-n1x.packages", "tom-aarch64-gb10.packages",
):
    for name in list_names(filename):
        add(name, "aarch64")
for name in list_names("tom-hardware-candidates.packages"):
    add(name, "any")
network_meta = {
    "broadcom-wl-dkms": {"depends": ["dkms"]},
    "linux-headers": {"depends": ["pahole"]},
    "dkms": {"depends": ["gcc", "make"]},
    "gcc": {},
    "make": {},
    "pahole": {},
}
for name in list_names("tom-hardware-candidates-x86_64.packages"):
    add(name, "x86_64", network_meta.get(name))
for name in ("dkms", "gcc", "make", "pahole"):
    add(name, "x86_64")
for name in list_names("tom-hardware-candidates-aarch64.packages"):
    add(name, "aarch64")
for name in list_names("tom-modules.packages"):
    add(name, "any")
for name in list_names("tom-modules-x86_64.packages"):
    add(name, "x86_64")
for name in list_names("tom-modules-aarch64.packages"):
    add(name, "aarch64")

# Real recipe metadata from packages/*/recipe.json.
recipe_deps = []
for path in sorted((root / "packages").glob("*/recipe.json")):
    recipe = json.loads(path.read_text())
    name = recipe["name"]
    recipe_arches = recipe.get("arch") or ["any"]
    if "any" in recipe_arches:
        arch = "any"
    elif "x86_64" in recipe_arches and "aarch64" not in recipe_arches:
        arch = "x86_64"
    elif "aarch64" in recipe_arches and "x86_64" not in recipe_arches:
        arch = "aarch64"
    else:
        arch = "any"
    packages[name] = {
        "name": name,
        "version": "0.1.0dev",
        "rel": recipe.get("pkgrel", 1),
        "arch": arch,
        "description": recipe["description"],
        "url": recipe["url"],
        "license": recipe["license"],
        "depends": list(recipe.get("depends", [])),
        "provides": list(recipe.get("provides", [])),
        "conflicts": list(recipe.get("conflicts", [])),
        "files": {f"usr/share/doc/{name}/FIXTURE": "offline fixture\n"},
    }
    for dep in recipe.get("depends", []):
        recipe_deps.append(dep.split(":", 1)[0])
        for alt in dep.split("|"):
            recipe_deps.append(alt.strip())

# Add transitive runtime dependencies of recipe packages (e.g. bash, gnupg).
for dep in recipe_deps:
    name = dep
    for sep in ("<", ">", "="):
        name = name.split(sep, 1)[0]
    name = name.strip()
    if not name:
        continue
    if name in packages:
        # A recipe may depend on a package that a platform list carries for only
        # one architecture; the fixture mirror is architecture-neutral for
        # recipe dependencies.
        packages[name]["arch"] = "any"
    else:
        add(name, "any")

out.write_text(json.dumps({"packages": [packages[n] for n in sorted(packages)]}, indent=2) + "\n")
PY

"$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/full-spec.json" \
  --output "$TMP/mirror-full" --name tom >/dev/null
closure="$PROJECT_ROOT/testbed/lib/package-closure.py"
python3 - "$closure" <<'PY'
import ast, sys
from pathlib import Path
tree = ast.parse(Path(sys.argv[1]).read_text())
imports = set()
for node in ast.walk(tree):
    if isinstance(node, ast.Import):
        for alias in node.names:
            imports.add(alias.name.split(".")[0])
    elif isinstance(node, ast.ImportFrom) and node.module:
        imports.add(node.module.split(".")[0])
allowed = {"hashlib", "json", "re", "sys", "tarfile", "pathlib"}
bad = imports - allowed
if bad:
    raise SystemExit(f"unexpected imports in closure checker: {sorted(bad)}")
for forbidden in ("subprocess", "socket", "urllib", "http", "requests", "ctypes"):
    if forbidden in Path(sys.argv[1]).read_text().split():
        raise SystemExit(f"forbidden token in closure checker: {forbidden}")
print("ok - closure checker stays pure local file inspection")
PY
out=$(python3 "$closure" "$PROJECT_ROOT" --mirror "$TMP/mirror-full")
assert_contains "$out" "offline package closure:" "T7 closure summary with mirror"
assert_contains "$out" "mirror metadata: 2 repositories" "T7 closure reads mirror repos"
assert_contains "$out" "dependency closure resolved" "T7 closure resolves dependencies"
pass "T7 closure resolves static lists and recipe dependencies from generated repo metadata"

python3 - "$TMP/mirror-full/mirror.json" <<'PYMETA'
import json, sys
mirror = json.load(open(sys.argv[1]))
x86 = set(mirror["repositories"]["x86_64"]["package_names"])
arm = set(mirror["repositories"]["aarch64"]["package_names"])
assert "tom-platform-x86" in x86 and "tom-platform-x86" not in arm
assert "tom-platform-aarch64" in arm and "tom-platform-aarch64" not in x86
assert "tom-platform-aarch64-apple" in arm and "tom-platform-aarch64-apple" not in x86
for name in ("broadcom-wl-dkms", "linux-headers", "dkms", "gcc", "make", "pahole"):
    assert name in x86 and name not in arm, name
for name in ("tom-kernel-x86", "tom-drivers-x86", "tom-firmware-x86"):
    assert name in x86 and name not in arm, name
for name in (
    "tom-kernel-aarch64", "tom-kernel-aarch64-apple",
    "tom-drivers-aarch64", "tom-drivers-aarch64-apple",
    "tom-firmware-aarch64", "tom-firmware-aarch64-apple",
):
    assert name in arm and name not in x86, name
print("ok - platform profile and kernel/driver/firmware meta recipes resolve only in their architecture repositories")
PYMETA
pass "T7 mirror closure covers x86_64, aarch64 and Apple profile/kernel/driver/firmware meta recipes per architecture"

# Negative T7 mirror fixtures.
python3 - "$TMP/full-spec.json" "$TMP/missing-pkg.json" "$TMP/missing-dep.json" \
  "$TMP/wrong-arch.json" "$TMP/conflict.json" <<'PY'
import json, sys
from pathlib import Path
base = json.loads(Path(sys.argv[1]).read_text())
def write(path, packages):
    Path(path).write_text(json.dumps({"packages": packages}, indent=2) + "\n")
def without(name):
    return [p for p in base["packages"] if p["name"] != name]
def mutate(name, **changes):
    out = []
    for p in base["packages"]:
        p = dict(p)
        if p["name"] == name:
            p.update(changes)
        out.append(p)
    return out
write(sys.argv[2], without("vulkan-intel"))
write(sys.argv[3], without("bash"))
write(sys.argv[4], mutate("vulkan-freedreno", arch="x86_64"))
write(sys.argv[5], mutate("vulkan-intel", conflicts=["base"]))
PY

run_closure_negative() {
  local spec=$1 mirror=$2 needle=$3 label=$4
  "$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$spec" --output "$mirror" --name tom >/dev/null
  if out=$(python3 "$closure" "$PROJECT_ROOT" --mirror "$mirror" 2>&1); then
    fail "$label must fail T7 closure"
  fi
  assert_contains "$out" "$needle" "$label report"
}

run_closure_negative "$TMP/missing-pkg.json" "$TMP/mirror-missing-pkg" "vulkan-intel" \
  "missing offline package in generated repo metadata"
run_closure_negative "$TMP/missing-dep.json" "$TMP/mirror-missing-dep" "depends on missing package 'bash'" \
  "missing transitive dependency in generated repo metadata"
run_closure_negative "$TMP/wrong-arch.json" "$TMP/mirror-wrong-arch" "aarch64" \
  "wrong-architecture package in generated repo metadata"
run_closure_negative "$TMP/conflict.json" "$TMP/mirror-conflict" "conflicts with 'base'" \
  "conflicting packages in generated repo metadata"
pass "T7 closure catches missing packages, missing transitive deps, wrong arch and conflicts in repo metadata"

# Missing package file and checksum tampering are caught by the metadata check.
# Rebuild a clean mirror and tamper a package file.
"$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/full-spec.json" \
  --output "$TMP/mirror-tamper" --name tom >/dev/null
first_pkg=$(find "$TMP/mirror-tamper/aarch64" -maxdepth 1 -name '*.pkg.tar.zst' | LC_ALL=C sort | sed -n '1p')
printf 'tamper' >>"$first_pkg"
if out=$(python3 "$closure" "$PROJECT_ROOT" --mirror "$TMP/mirror-tamper" 2>&1); then
  fail "tampered package checksum must fail T7 closure"
fi
assert_contains "$out" "checksum does not match" "tampered package checksum report"
pass "T7 closure detects package file tampering against repo metadata"

printf '\nS0 repository builder checks passed.\n'
