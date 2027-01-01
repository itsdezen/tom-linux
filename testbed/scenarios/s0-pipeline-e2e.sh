#!/bin/bash
# S0 (end-to-end offline pipeline) — one fixture flow with a fixed
# SOURCE_DATE_EPOCH: recipe render/build fixture metadata -> local repo +
# mirror -> catalog metadata -> root image -> ISO staging/image -> release
# assemble/checksums/verify/changelog. Cross-stage consistency and two-run
# determinism are checked; hermetic: temp directories only, no network, no
# real makepkg/pacman/gpg/disk operations.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PROJECT="$PROJECT_ROOT"
RELEASE="$PROJECT/bin/tom-release"
EPOCH=1700000000
COMMIT="0123456789abcdef0123456789abcdef01234567"
ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"
HASH_FILE="$TMP/password.hash"
printf '%s\n' '$6$fixture$pipelinehash' >"$HASH_FILE"

HAS_ISO=1
for tool in mformat mmd mcopy xorriso; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    HAS_ISO=0
  fi
done

cat >"$TMP/tools.json" <<'JSON'
{
  "bash": "5.2.26",
  "python3": "3.12.4",
  "xorriso": "1.5.6"
}
JSON
cat >"$TMP/commits.json" <<'JSON'
{
  "commits": [
    {"hash": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "subject": "feat(pipeline): wire offline release flow", "body": ""},
    {"hash": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "subject": "fix(pipeline): keep checksums deterministic", "body": ""}
  ]
}
JSON

# --- stage 0: package recipes + fixture spec derived from recipes ------------
out=$("$PROJECT/bin/tom-package-render" --check)
assert_contains "$out" "ok - packages/tom/PKGBUILD matches recipe.json" "render check tom"
assert_contains "$out" "ok - packages/tom-boot/PKGBUILD matches recipe.json" "render check tom-boot"
out=$("$PROJECT/bin/tom-package-build" --dry-run tom)
assert_contains "$out" "dry-run: tom" "package build dry-run"
assert_contains "$out" "source: git archive HEAD -> tom-linux-0.1.0dev.tar.gz" "package build source version"
assert_contains "$out" "makepkg: --force --cleanbuild --nodeps" "package build makepkg plan"
pass "package recipes render and dry-run plan matches VERSION"

python3 - "$PROJECT" "$TMP/spec.json" <<'PY'
import json
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
version = (root / "VERSION").read_text(encoding="utf-8").strip()
pkgver_match = re.search(r"^pkgver=(.+)$", (root / "packages/tom/PKGBUILD").read_text(), re.M)
assert pkgver_match, "missing pkgver in packages/tom/PKGBUILD"
pkgver = pkgver_match.group(1).strip()
assert pkgver == version.replace("-", "", 1), (pkgver, version)
core = [
    "tom", "tom-settings", "tom-desktop", "tom-hw",
    "tom-cursors", "tom-keyring", "tom-boot",
]
payloads = {
    "tom": {"usr/share/tom/VERSION": version + "\n"},
    "tom-settings": {
        "usr/share/applications/tom-settings.desktop": (root / "packages/tom-settings/tom-settings.desktop").read_text(),
    },
    "tom-desktop": {
        "etc/skel/.config/hypr/hyprland.lua": "-- hyprland defaults\n",
        "usr/share/tom/shell/shell.qml": "// shell\n",
    },
    "tom-hw": {
        "usr/share/tom/install/hardware/leaves.list": (root / "install/hardware/leaves.list").read_text(),
        "usr/lib/systemd/system/tom-provision-hardware.service": (
            root / "install/provisioning/tom-provision-hardware.service"
        ).read_text(),
    },
    "tom-cursors": {
        "usr/share/tom/cursors/src/default.svg": (root / "cursors/src/default.svg").read_text(),
    },
    "tom-keyring": {
        "usr/share/pacman/keyrings/tom-trusted": (root / "packages/tom-keyring/tom-trusted").read_text(),
    },
    "tom-boot": {"usr/share/tom/docs/architecture.md": "# doc\n"},
}
packages = []
for name in core:
    recipe = json.loads((root / "packages" / name / "recipe.json").read_text())
    arch = "any" if "any" in recipe["arch"] else recipe["arch"][0]
    assert recipe["license"] == ["MIT"], name
    packages.append({
        "name": name,
        "version": pkgver,
        "rel": recipe["pkgrel"],
        "arch": arch,
        "description": recipe["description"],
        "url": recipe["url"],
        "license": recipe["license"],
        "depends": recipe.get("depends", []),
        "provides": recipe.get("provides", []),
        "conflicts": recipe.get("conflicts", []),
        "files": payloads[name],
    })
packages.append({
    "name": "bash",
    "version": "5.2",
    "rel": 1,
    "arch": "aarch64",
    "description": "Bash shell",
    "files": {"usr/bin/bash": {"content": "#!/bin/sh\n", "mode": "0755"}},
})
Path(sys.argv[2]).write_text(json.dumps({"packages": packages}, indent=2) + "\n")
print(f"ok - fixture spec derived from {len(core)} core recipes plus bash")
PY
pass "fixture package spec is derived from recipe metadata and PKGBUILD version"

# Static closure/ownership still holds for the shipped recipes and lists.
out=$(python3 "$PROJECT/testbed/lib/package-closure.py" "$PROJECT")
assert_contains "$out" "offline package closure:" "pipeline static closure"
module_count=$(find "$PROJECT/modules" -name module.json | wc -l | tr -d ' ')
assert_contains "$out" "$module_count offline module manifests" "pipeline closure modules"
defaults=$("$PROJECT/bin/tom-pkg-defaults" aarch64)
for pkg in tom tom-settings tom-desktop tom-hw tom-cursors tom-keyring tom-boot; do
  if ! grep -Eq "^${pkg}([[:space:]]|$)" <<<"$defaults"; then
    fail "aarch64 defaults missing core package: $pkg"
  fi
done
pass "static T7 closure and aarch64 core defaults cover the pipeline packages"

# --- missing tool in package stage -------------------------------------------
mkdir -p "$TMP/no-makepkg"
for tool in dirname python3 cat; do
  ln -s "$(command -v "$tool")" "$TMP/no-makepkg/$tool"
done
if out=$(env PATH="$TMP/no-makepkg" "$PROJECT/bin/tom-package-build" tom 2>&1); then
  fail "package build without makepkg must fail"
fi
assert_contains "$out" "makepkg not found" "package stage missing makepkg error"
pass "package stage reports a clear missing-makepkg error"

# --- full pipeline function --------------------------------------------------
run_pipeline() {
  local dir=$1
  mkdir -p "$dir"

  "$RELEASE" exec --source-date-epoch "$EPOCH" -- \
    "$PROJECT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
    --repo-dir "$dir/repo" --name tom >"$dir/repo.log"
  "$RELEASE" exec --source-date-epoch "$EPOCH" -- \
    "$PROJECT/bin/tom-mirror-build" --fixture "$TMP/spec.json" \
    --output "$dir/mirror" --name tom --platform aarch64 >"$dir/mirror.log"
  "$RELEASE" exec --source-date-epoch "$EPOCH" -- \
    "$PROJECT/bin/tom-repo-catalog-index" --mirror "$dir/mirror" \
    --modules-dir "$PROJECT/modules" --lists-dir "$PROJECT/install" \
    --out "$dir/catalog" >"$dir/catalog.log"
  "$RELEASE" exec --source-date-epoch "$EPOCH" -- \
    "$PROJECT/bin/tom-root-build" --root "$dir/root" --fixture \
    --mirror "$dir/mirror" --platform aarch64 --user alice --encrypt \
    --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --luks-uuid "$LUKS_UUID" \
    --password-hash-file "$HASH_FILE" --profile recommended --no-chown >"$dir/root.log"
  local iso_cmd=("$RELEASE" exec --source-date-epoch "$EPOCH" --
    "$PROJECT/bin/tom-iso-build" --root "$dir/root" --mirror "$dir/mirror"
    --output "$dir/iso-out" --fixture)
  if ((HAS_ISO)); then
    iso_cmd+=(--iso "$dir/tom-arch-aarch64.iso")
  fi
  "${iso_cmd[@]}" >"$dir/iso.log"

  local artifacts=(--artifact "$dir/mirror" --artifact "$dir/catalog" --artifact "$dir/iso-out/iso")
  if ((HAS_ISO)); then
    artifacts+=(--artifact "$dir/tom-arch-aarch64.iso" --artifact "$dir/tom-arch-aarch64.iso.sha256")
  fi
  "$RELEASE" assemble --out "$dir/release" "${artifacts[@]}" \
    --commit "$COMMIT" --source-date-epoch "$EPOCH" \
    --tools "$TMP/tools.json" --commits "$TMP/commits.json" >"$dir/release.log"
}

run_pipeline "$TMP/run1"
assert_contains "$(cat "$TMP/run1/repo.log")" "8 packages" "pipeline repo build count"
assert_contains "$(cat "$TMP/run1/mirror.log")" "1 platforms, aarch64=8 packages" "pipeline mirror build"
assert_contains "$(cat "$TMP/run1/catalog.log")" "1 apps, $module_count modules from 1 repositories/8 packages" "pipeline catalog build"
assert_contains "$(cat "$TMP/run1/root.log")" "built root" "pipeline root build summary"
assert_contains "$(cat "$TMP/run1/root.log")" "platform aarch64 (aarch64)" "pipeline root platform"
assert_contains "$(cat "$TMP/run1/iso.log")" "built ISO staging tree" "pipeline ISO staging summary"
if ((HAS_ISO)); then
  assert_contains "$(cat "$TMP/run1/iso.log")" "iso:" "pipeline ISO image summary"
  [[ -f $TMP/run1/tom-arch-aarch64.iso && -f $TMP/run1/tom-arch-aarch64.iso.sha256 ]] ||
    fail "pipeline ISO image or sidecar missing"
fi
assert_contains "$(cat "$TMP/run1/release.log")" "assembled release 0.1.0-dev (v0.1.0-dev)" "pipeline release summary"
pass "one fixture pipeline chains package, repo, mirror, catalog, root, ISO and release stages"

# Dry-run validates the ISO inputs and writes nothing.
rm -rf "$TMP/dry-out" "$TMP/dry.iso"
out=$("$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT/bin/tom-iso-build" --root "$TMP/run1/root" --mirror "$TMP/run1/mirror" \
  --output "$TMP/dry-out" --fixture --dry-run --iso "$TMP/dry.iso")
assert_contains "$out" "dry-run: Tom Arch ISO" "pipeline ISO dry-run header"
assert_contains "$out" "(8 packages, signed: no)" "pipeline ISO dry-run mirror packages"
[[ ! -e $TMP/dry-out && ! -e $TMP/dry.iso ]] || fail "pipeline ISO dry-run must not write outputs"
pass "pipeline ISO dry-run validates chain inputs and writes nothing"

# Stage verification and catalog --check.
out=$("$PROJECT/bin/tom-iso-build" --verify "$TMP/run1/iso-out")
assert_contains "$out" "ok - verified" "pipeline ISO staging verification"
if ((HAS_ISO)); then
  out=$("$PROJECT/bin/tom-iso-build" --verify-iso "$TMP/run1/tom-arch-aarch64.iso")
  assert_contains "$out" "ok - verified ISO" "pipeline ISO image verification"
else
  skip "pipeline ISO image verification" "xorriso/mtools not available on this host"
fi
out=$("$PROJECT/bin/tom-repo-catalog-index" --mirror "$TMP/run1/mirror" \
  --modules-dir "$PROJECT/modules" --lists-dir "$PROJECT/install" \
  --out "$TMP/run1/catalog" --check)
assert_contains "$out" "ok - catalog/index.json" "pipeline catalog check"
out=$("$RELEASE" verify-checksums "$TMP/run1/release/SHA256SUMS")
assert_contains "$out" "ok - verified" "pipeline release checksum verification"
pass "pipeline ISO, catalog and release artifacts verify"

# --- cross-stage consistency -------------------------------------------------
python3 - "$PROJECT" "$TMP/run1" "$TMP/spec.json" "$EPOCH" "$COMMIT" "$HAS_ISO" "$LUKS_UUID" <<'PY'
import hashlib
import json
import re
import sys
import tarfile
from pathlib import Path

root = Path(sys.argv[1])
run = Path(sys.argv[2])
spec = json.loads(Path(sys.argv[3]).read_text())
epoch = int(sys.argv[4])
commit = sys.argv[5]
has_iso = sys.argv[6] == "1"
luks_uuid = sys.argv[7]

version = (root / "VERSION").read_text().strip()
core = ["tom", "tom-settings", "tom-desktop", "tom-hw", "tom-cursors", "tom-keyring", "tom-boot"]
expected_names = sorted(core + ["bash"])


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def parse_desc(text):
    fields = {}
    current = None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("%") and line.endswith("%") and len(line) > 2:
            current = line[1:-1]
            fields[current] = []
        elif current and line:
            fields[current].append(line)
    return fields


def read_db(path):
    packages = {}
    with tarfile.open(path, "r:*") as archive:
        for member in sorted(archive.getmembers(), key=lambda m: m.name):
            if not member.isfile() or not member.name.endswith("/desc"):
                continue
            handle = archive.extractfile(member)
            fields = parse_desc(handle.read().decode())
            name = fields["NAME"][0]
            packages[name] = {
                "filename": fields["FILENAME"][0],
                "version": fields["VERSION"][0],
                "desc": fields["DESC"][0],
                "csize": int(fields["CSIZE"][0]),
                "sha256": fields["SHA256SUM"][0],
                "arch": fields["ARCH"][0],
                "licenses": fields.get("LICENSE", []),
                "depends": fields.get("DEPENDS", []),
                "provides": fields.get("PROVIDES", []),
                "conflicts": fields.get("CONFLICTS", []),
            }
    return packages


# 1. Recipes/PKGBUILDs <-> fixture spec <-> repo metadata.
spec_by_name = {p["name"]: p for p in spec["packages"]}
assert sorted(spec_by_name) == expected_names, sorted(spec_by_name)
for name in core:
    pkgbuild = (root / "packages" / name / "PKGBUILD").read_text()
    pkgver = re.search(r"^pkgver=(.+)$", pkgbuild, re.M).group(1).strip()
    pkgrel = int(re.search(r"^pkgrel=(\d+)$", pkgbuild, re.M).group(1))
    recipe = json.loads((root / "packages" / name / "recipe.json").read_text())
    assert spec_by_name[name]["version"] == pkgver, (name, pkgver)
    assert spec_by_name[name]["rel"] == pkgrel
    assert spec_by_name[name]["description"] == recipe["description"]
    assert spec_by_name[name]["depends"] == recipe.get("depends", [])
    assert spec_by_name[name]["provides"] == recipe.get("provides", [])
    assert spec_by_name[name]["conflicts"] == recipe.get("conflicts", [])
    assert spec_by_name[name]["arch"] == ("any" if "any" in recipe["arch"] else recipe["arch"][0])
assert spec_by_name["tom"]["version"] == version.replace("-", "", 1)

repo = read_db(run / "repo/tom.db")
assert sorted(repo) == expected_names, sorted(repo)
for name in expected_names:
    fixture = spec_by_name[name]
    meta = repo[name]
    assert meta["version"] == f"{fixture['version']}-{fixture['rel']}", name
    assert meta["desc"] == fixture["description"], name
    assert meta["arch"] == fixture["arch"], name
    assert meta["licenses"] == fixture.get("license", ["MIT"]), name
    assert meta["depends"] == fixture.get("depends", []), name
    assert meta["provides"] == fixture.get("provides", []), name
    assert meta["conflicts"] == fixture.get("conflicts", []), name
    pkg_path = run / "repo" / meta["filename"]
    assert pkg_path.is_file(), pkg_path
    assert sha256_file(pkg_path) == meta["sha256"], meta["filename"]
    assert pkg_path.stat().st_size == meta["csize"], meta["filename"]
    assert (run / "repo" / meta["filename"]).read_bytes() == (
        run / "mirror/aarch64" / meta["filename"]
    ).read_bytes(), meta["filename"]

# 2. Repo build <-> mirror manifest <-> catalog metadata.
mirror_manifest = json.loads((run / "mirror/mirror.json").read_text())
assert mirror_manifest["format"] == 1 and mirror_manifest["offline"] is True
assert mirror_manifest["source_date_epoch"] == epoch
assert mirror_manifest["platforms"] == {"aarch64": {"arch": "aarch64", "repo": "aarch64"}}
assert list(mirror_manifest["repositories"]) == ["aarch64"]
mirror_repo = mirror_manifest["repositories"]["aarch64"]
assert mirror_repo["db"] == "aarch64/tom.db" and mirror_repo["files"] == "aarch64/tom.files"
assert mirror_repo["package_names"] == expected_names
assert mirror_repo["packages"] == len(expected_names)
assert mirror_repo["signed"] is False
assert sha256_file(run / "mirror/aarch64/tom.db") == mirror_repo["db_sha256"]
assert sha256_file(run / "mirror/aarch64/tom.db.tar.gz") == mirror_repo["db_sha256"]
assert sha256_file(run / "repo/tom.db") == mirror_repo["db_sha256"]
assert sha256_file(run / "repo/tom.db.tar.gz") == mirror_repo["db_sha256"]
assert sha256_file(run / "mirror/aarch64/tom.files") == mirror_repo["files_sha256"]
assert sha256_file(run / "mirror/aarch64/tom.files.tar.gz") == mirror_repo["files_sha256"]
assert sha256_file(run / "repo/tom.files") == mirror_repo["files_sha256"]
assert sorted(p.name for p in (run / "repo").glob("*.pkg.tar.zst")) == sorted(
    p.name for p in (run / "mirror/aarch64").glob("*.pkg.tar.zst")
)
for artifact in (
    run / "repo/tom.db.tar.gz", run / "repo/tom.db", run / "repo/tom.files",
    run / "mirror/mirror.json", run / "mirror/aarch64/tom.db.tar.gz", run / "mirror/aarch64/tom.db",
    run / "repo/bash-5.2-1-aarch64.pkg.tar.zst",
):
    assert int(artifact.lstat().st_mtime) == epoch, (artifact, artifact.lstat().st_mtime)

catalog_index = json.loads((run / "catalog/index.json").read_text())
assert catalog_index["version"] == 1 and len(catalog_index["apps"]) == 1
app = catalog_index["apps"][0]
assert app["id"] == "tom-settings" and app["name"] == "Settings"
assert app["description"] == "Tom settings and system configuration"
assert app["package"] == "tom-settings" and app["desktop"] == "tom-settings.desktop"
assert app["category"] == "system" and app["source"] == "tom"
assert app["offline"] is True and app["recommended"] is False
assert re.fullmatch(r"~[0-9]+(\.[0-9]+)? (KB|MB|GB)", app["size"]), app["size"]
csize = repo["tom-settings"]["csize"]
expected_size = "~0.1 KB" if csize <= 0 else (
    f"~{csize / 1024 ** 3:.1f} GB" if csize >= 1024 ** 3 else (
        f"~{csize / 1024 ** 2:.1f} MB" if csize >= 1024 ** 2 else (
            f"~{max(csize / 1024, 0.1):.1f} KB" if csize > 0 else "~0.1 KB"
        )
    )
)
assert app["size"] == expected_size, (app["size"], expected_size, csize)

catalog_modules = json.loads((run / "catalog/modules.json").read_text())
assert catalog_modules["version"] == 1
manifests = {
    json.loads(p.read_text())["id"]: json.loads(p.read_text())
    for p in sorted((root / "modules").glob("*/module.json"))
}
assert len(catalog_modules["modules"]) == len(manifests)
assert {m["id"] for m in catalog_modules["modules"]} == set(manifests)
for module in catalog_modules["modules"]:
    source = manifests[module["id"]]
    assert module["packages"] == source["packages"], module["id"]
    assert module["offline"] == bool(source.get("offline", True)), module["id"]
    availability = module["package_availability"]
    assert [a["package"] for a in availability] == sorted(set(source["packages"])), module["id"]
    for item in availability:
        if item["package"] in repo:
            assert item["architectures"] == ["aarch64"], (module["id"], item)
            assert item["versions"] == {"aarch64": repo[item["package"]]["version"]}, item
        else:
            assert item["architectures"] == [] and item["versions"] == {}, item
    expected_apps = sorted(
        entry["id"] for entry in catalog_index["apps"]
        if entry["package"] in source["packages"]
    )
    assert module["apps"] == expected_apps, module["id"]

catalog_meta = json.loads((run / "catalog/repo-metadata.json").read_text())
assert catalog_meta["format"] == 1 and catalog_meta["source_date_epoch"] == epoch
assert catalog_meta["counts"] == {
    "apps": 1, "modules": len(manifests), "offline_apps": 1, "packages": len(expected_names),
}
repo_meta = catalog_meta["repositories"]["aarch64"]
assert repo_meta["db"] == "aarch64/tom.db" and repo_meta["files"] == "aarch64/tom.files"
assert repo_meta["db_sha256"] == mirror_repo["db_sha256"]
assert repo_meta["files_sha256"] == mirror_repo["files_sha256"]
assert repo_meta["packages"] == len(expected_names)
assert repo_meta["signed"] is False and repo_meta["signature_files_present"] is False
assert repo_meta["signature_verification"] == "not-performed"

# 3. Root image <-> mirror packages <-> repo payloads.
root_manifest_path = run / "root/etc/tom/image-build.json"
root_manifest = json.loads(root_manifest_path.read_text())
assert root_manifest["format"] == 1
assert root_manifest["platform"] == "aarch64" and root_manifest["arch"] == "aarch64"
assert root_manifest["image_profile"] == "desktop"
assert root_manifest["installer_profile"]["profile"] == "recommended"
assert root_manifest["installer_profile"]["modules"] == []
assert root_manifest["installer_profile"]["module_packages"] == []
assert root_manifest["boot_backend"] == "systemd-boot"
assert root_manifest["encrypted"] is True
assert root_manifest["ownership"] == "skipped-unprivileged"
assert root_manifest["signed_mirror"] is False
root_packages = {p["name"]: p for p in root_manifest["packages"]}
assert sorted(root_packages) == expected_names
for name in expected_names:
    assert root_packages[name]["version"] == repo[name]["version"], name
    assert root_packages[name]["sha256"] == repo[name]["sha256"], name
    assert root_packages[name]["arch"] == repo[name]["arch"], name
leaves = [
    line.split("#", 1)[0].strip()
    for line in (root / "install/hardware/leaves.list").read_text().splitlines()
    if line.split("#", 1)[0].strip()
]
assert root_manifest["deferred_steps"] == len(leaves) == 116
assert "tom-provision-hardware.service" in root_manifest["services"]
assert f"rd.luks.name={luks_uuid}=cryptroot" in root_manifest["cmdline"]

installed_checks = {
    "usr/share/tom/VERSION": (root / "VERSION").read_text(),
    "usr/share/applications/tom-settings.desktop": (root / "packages/tom-settings/tom-settings.desktop").read_text(),
    "usr/share/tom/install/hardware/leaves.list": (root / "install/hardware/leaves.list").read_text(),
    "usr/share/tom/cursors/src/default.svg": (root / "cursors/src/default.svg").read_text(),
    "usr/share/pacman/keyrings/tom-trusted": (root / "packages/tom-keyring/tom-trusted").read_text(),
}
for tree_name, tree in (("root", run / "root"), ("iso", run / "iso-out/iso"), ("release", run / "release")):
    for path in [tree, *tree.rglob("*")]:
        assert int(path.lstat().st_mtime) == epoch, (tree_name, path, path.lstat().st_mtime)
for rel, expected in installed_checks.items():
    actual = (run / "root" / rel).read_text()
    assert actual == expected, rel
assert (run / "root/etc/systemd/system/tom-provision-hardware.service").read_text() == (
    root / "install/provisioning/tom-provision-hardware.service"
).read_text()
assert (run / "root/usr/bin/bash").is_file()
assert (run / "root/usr/bin/bash").stat().st_mode & 0o111
desktop_files = sorted((run / "root/usr/share/applications").glob("*.desktop"))
assert [p.name for p in desktop_files] == ["tom-settings.desktop"]
for path in desktop_files:
    for line in path.read_text().splitlines():
        if line.startswith("Exec="):
            lowered = line.lower()
            assert "install" not in lowered, line
assert (run / "root/usr/share/tom/VERSION").read_text().strip() == version

# 4. ISO staging <-> root, mirror, catalog and independent checksums.
iso = run / "iso-out/iso"
iso_manifest = json.loads((iso / "tom/manifest.json").read_text())
assert iso_manifest["format"] == 1 and iso_manifest["kind"] == "tom-arch-iso"
assert iso_manifest["label"] == "TOM_ARCH"
assert iso_manifest["generated_at"] == epoch == mirror_manifest["source_date_epoch"]
assert iso_manifest["platform"] == "aarch64" and iso_manifest["arch"] == "aarch64"
assert iso_manifest["boot_backend"] == "systemd-boot" and iso_manifest["encrypted"] is True
root_archive = iso / iso_manifest["root"]["archive"]
assert iso_manifest["root"]["archive"] == "tom/root/root.tar.xz"
assert iso_manifest["root"]["sha256"] == sha256_file(root_archive)
assert iso_manifest["root"]["size"] == root_archive.stat().st_size
assert iso_manifest["root"]["manifest"] == "tom/root/image-build.json"
assert iso_manifest["root"]["manifest_sha256"] == sha256_file(iso / "tom/root/image-build.json")
assert sha256_file(iso / "tom/root/image-build.json") == sha256_file(root_manifest_path)
assert iso_manifest["root"]["platform"] == "aarch64"
assert iso_manifest["root"]["image_profile"] == "desktop"
assert iso_manifest["root"]["installer_profile"]["profile"] == "recommended"
assert iso_manifest["root"]["packages"] == expected_names
assert iso_manifest["root"]["deferred_steps"] == len(leaves)
mirror_info = iso_manifest["mirror"]
assert mirror_info["path"] == "tom/mirror" and mirror_info["name"] == "tom"
assert mirror_info["platform"] == "aarch64" and mirror_info["arch"] == "aarch64"
assert mirror_info["db_sha256"] == mirror_repo["db_sha256"]
assert mirror_info["files_sha256"] == mirror_repo["files_sha256"]
assert mirror_info["mirror_sha256"] == sha256_file(iso / "tom/mirror/mirror.json")
assert sha256_file(iso / "tom/mirror/mirror.json") == sha256_file(run / "mirror/mirror.json")
assert mirror_info["packages"] == len(expected_names) and mirror_info["signed"] is False
assert mirror_info["package_names"] == expected_names
profiles = iso_manifest["profiles"]
assert (profiles["path"], profiles["ids"], profiles["default"]) == (
    "tom/profiles", ["custom", "full", "recommended"], "recommended")
assert iso_manifest["installer"]["path"] == "tom/installer/bin/tom-installer"
assert iso_manifest["installer"]["kmscon"] is True
assert iso_manifest["checksums"] == "tom/checksums.sha256"

checksum_lines = (iso / "tom/checksums.sha256").read_text().splitlines()
listed = set()
for line in checksum_lines:
    match = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
    assert match, line
    digest, rel = match.groups()
    assert not rel.startswith("/") and ".." not in Path(rel).parts, rel
    target = iso / rel
    assert target.is_file() and not target.is_symlink(), rel
    assert sha256_file(target) == digest, rel
    listed.add(rel)
actual_files = {
    path.relative_to(iso).as_posix()
    for path in iso.rglob("*")
    if path.is_file() and not path.is_symlink() and path.relative_to(iso).as_posix() != "tom/checksums.sha256"
}
assert listed == actual_files, (sorted(listed - actual_files), sorted(actual_files - listed))
assert (iso / "tom/mirror/aarch64/tom.db").is_symlink()
for required in (
    "tom/manifest.json", "tom/root/root.tar.xz", "tom/mirror/mirror.json",
    "tom/mirror/aarch64/tom.db.tar.gz", "etc/systemd/system/tom-installer.service",
):
    assert required in listed, required

with tarfile.open(root_archive, "r:xz") as archive:
    names = {m.name.lstrip("./"): m for m in archive.getmembers() if m.isfile()}
    assert "usr/share/tom/VERSION" in names
    assert archive.extractfile(names["usr/share/tom/VERSION"]).read().decode() == (root / "VERSION").read_text()
    assert archive.extractfile(names["usr/share/applications/tom-settings.desktop"]).read() == (
        root / "packages/tom-settings/tom-settings.desktop"
    ).read_bytes()
    assert archive.extractfile(names["etc/tom/image-build.json"]).read() == root_manifest_path.read_bytes()

iso_sidecar_digest = None
if has_iso:
    iso_path = run / "tom-arch-aarch64.iso"
    sidecar_path = run / "tom-arch-aarch64.iso.sha256"
    assert iso_path.is_file() and sidecar_path.is_file()
    digest = sha256_file(iso_path)
    assert sidecar_path.read_text() == f"{digest}  tom-arch-aarch64.iso\n"
    iso_sidecar_digest = digest

# 5. Release metadata, changelog, notes and checksums <-> every stage.
release = run / "release"
release_meta = json.loads((release / "metadata.json").read_text())
assert release_meta["format"] == 1 and release_meta["kind"] == "tom-release-metadata"
assert release_meta["version"] == version == (root / "VERSION").read_text().strip()
assert release_meta["tag"] == f"v{version}"
assert release_meta["name"] == f"Tom {version}"
assert release_meta["commit"] == commit
assert release_meta["source_date_epoch"] == epoch
assert release_meta["build_date"] == "2023-11-14T22:13:20Z"
assert release_meta["prerelease"] is True and release_meta["draft"] is False
assert release_meta["tools_source"] == "fixture"
assert release_meta["tools"] == {
    "bash": {"available": True, "version": "5.2.26"},
    "python3": {"available": True, "version": "3.12.4"},
    "xorriso": {"available": True, "version": "1.5.6"},
}

changelog = (release / "CHANGELOG.md").read_text()
assert changelog.startswith("# Changelog\n")
assert "## 0.1.0-dev - 2023-11-14" in changelog
assert "### Features" in changelog and "### Bug Fixes" in changelog
assert "- **pipeline:** wire offline release flow (aaaaaaa)" in changelog
assert "- **pipeline:** keep checksums deterministic (bbbbbbb)" in changelog

notes = (release / "RELEASE-NOTES.md").read_text()
assert notes.startswith(f"# Tom {version} (v{version})")
assert "Build date: `2023-11-14T22:13:20Z`" in notes
assert commit in notes and "### Features" in notes
assert "`mirror/` - directory tree" in notes and "`catalog/` - directory tree" in notes
assert "`iso/` - directory tree" in notes
if has_iso:
    assert "`tom-arch-aarch64.iso` - sha256" in notes

release_checksums = {}
release_lines = (release / "SHA256SUMS").read_text().splitlines()
for line in release_lines:
    match = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
    assert match, line
    digest, rel = match.groups()
    assert not rel.startswith("/") and ".." not in Path(rel).parts, rel
    target = release / rel
    assert target.is_file() and not target.is_symlink(), rel
    assert sha256_file(target) == digest, rel
    release_checksums[rel] = digest
assert list(release_checksums) == sorted(release_checksums)
release_files = {
    path.relative_to(release).as_posix()
    for path in release.rglob("*")
    if path.is_file() and not path.is_symlink()
    and path.relative_to(release).as_posix() not in ("SHA256SUMS", "SHA256SUMS.sig")
}
assert set(release_checksums) == release_files, (
    sorted(set(release_checksums) - release_files), sorted(release_files - set(release_checksums))
)
assert (release / "mirror/aarch64/tom.db").is_symlink()
assert (release / "iso/tom/mirror/aarch64/tom.db").is_symlink()
for required in (
    "metadata.json", "CHANGELOG.md", "RELEASE-NOTES.md",
    "mirror/mirror.json", "mirror/aarch64/tom.db.tar.gz", "catalog/index.json", "catalog/modules.json",
    "iso/tom/manifest.json", "iso/tom/root/root.tar.xz", "iso/tom/checksums.sha256",
):
    assert required in release_checksums, required
if has_iso:
    for required in ("tom-arch-aarch64.iso", "tom-arch-aarch64.iso.sha256"):
        assert required in release_checksums, required
    assert release_checksums["tom-arch-aarch64.iso"] == iso_sidecar_digest

# Cross-artifact digest consistency.
assert release_checksums["iso/tom/root/root.tar.xz"] == iso_manifest["root"]["sha256"]
assert release_checksums["mirror/mirror.json"] == mirror_info["mirror_sha256"]
assert release_checksums["mirror/aarch64/tom.db.tar.gz"] == mirror_repo["db_sha256"]
assert (release / "iso/tom/manifest.json").read_bytes() == (iso / "tom/manifest.json").read_bytes()
assert (release / "mirror/mirror.json").read_bytes() == (run / "mirror/mirror.json").read_bytes()
assert (release / "catalog/index.json").read_bytes() == (run / "catalog/index.json").read_bytes()
assert release_checksums["catalog/index.json"] == sha256_file(run / "catalog/index.json")
PY
pass "artifacts, checksums, manifests and versions agree across every pipeline stage"

# --- two-run determinism -----------------------------------------------------
run_pipeline "$TMP/run2"
assert_eq "$("$RELEASE" checksums "$TMP/run1/repo")" "$("$RELEASE" checksums "$TMP/run2/repo")" \
  "repo build deterministic across pipeline runs"
assert_eq "$("$RELEASE" checksums "$TMP/run1/root")" "$("$RELEASE" checksums "$TMP/run2/root")" \
  "root build deterministic across pipeline runs"
assert_eq "$("$RELEASE" checksums "$TMP/run1/mirror")" "$("$RELEASE" checksums "$TMP/run2/mirror")" \
  "mirror build deterministic across pipeline runs"
assert_eq "$("$RELEASE" checksums "$TMP/run1/catalog")" "$("$RELEASE" checksums "$TMP/run2/catalog")" \
  "catalog metadata deterministic across pipeline runs"
assert_eq "$("$RELEASE" checksums "$TMP/run1/iso-out")" "$("$RELEASE" checksums "$TMP/run2/iso-out")" \
  "ISO staging deterministic across pipeline runs"
python3 - "$TMP/run1/release" "$TMP/run2/release" <<'PY'
import hashlib
import sys
from pathlib import Path


def snapshot(root):
    root = Path(root)
    entries = {}
    for path in sorted(root.rglob("*"), key=lambda p: p.relative_to(root).as_posix()):
        rel = path.relative_to(root).as_posix()
        if path.is_symlink():
            entries[rel] = ("symlink", str(path.readlink()))
        elif path.is_dir():
            entries[rel] = ("dir", path.stat().st_mode & 0o777)
        elif path.is_file():
            entries[rel] = (
                "file",
                path.stat().st_mode & 0o777,
                hashlib.sha256(path.read_bytes()).hexdigest(),
            )
    return entries


first = snapshot(sys.argv[1])
second = snapshot(sys.argv[2])
assert first == second, (
    sorted(k for k in first if first.get(k) != second.get(k)),
)
print(f"ok - {len(first)} release entries identical across pipeline runs")
PY
cmp -s "$TMP/run1/release/SHA256SUMS" "$TMP/run2/release/SHA256SUMS" ||
  fail "release SHA256SUMS differs across pipeline runs"
pass "two complete fixture pipelines are deterministic under a fixed SOURCE_DATE_EPOCH"

# --- cross-stage drift and missing ISO tool errors ---------------------------
mkdir -p "$TMP/no-mtools"
for tool in dirname python3; do
  ln -s "$(command -v "$tool")" "$TMP/no-mtools/$tool"
done
if out=$(env PATH="$TMP/no-mtools" "$PROJECT/bin/tom-iso-build" \
  --root "$TMP/run1/root" --mirror "$TMP/run1/mirror" \
  --output "$TMP/missing-iso-out" --fixture --iso "$TMP/missing.iso" 2>&1); then
  fail "ISO image build without mtools must fail"
fi
assert_contains "$out" "mformat not found" "pipeline missing mformat error"
[[ ! -e $TMP/missing-iso-out && ! -e $TMP/missing.iso ]] ||
  fail "failed ISO image build must leave no output"
cp -R "$TMP/run1/mirror" "$TMP/drift-mirror"
printf 'tamper\n' >>"$TMP/drift-mirror/aarch64/tom.db.tar.gz"
if out=$("$PROJECT/bin/tom-root-build" --root "$TMP/drift-root" --fixture \
  --mirror "$TMP/drift-mirror" --platform aarch64 --user alice --no-chown \
  --source-date-epoch "$EPOCH" 2>&1); then
  fail "root build must reject a drifted mirror"
fi
assert_contains "$out" "database checksum mismatch" "pipeline mirror drift error"
[[ ! -e $TMP/drift-root ]] || fail "failed root build must not create target root"
cp -R "$TMP/run1/release" "$TMP/drift-release"
printf 'tamper\n' >>"$TMP/drift-release/iso/tom/manifest.json"
if out=$("$RELEASE" verify-checksums "$TMP/drift-release/SHA256SUMS" 2>&1); then
  fail "release checksum verification must reject a drifted artifact"
fi
assert_contains "$out" "checksum mismatch: iso/tom/manifest.json" "pipeline release drift error"
pass "drifted artifacts and missing ISO tools fail clearly without outputs"

printf '\nS0 end-to-end offline pipeline checks passed.\n'
