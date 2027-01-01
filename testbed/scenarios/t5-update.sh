#!/bin/bash
# T5 (update, migration, snapshot) — host-side artifact checks: snapshot-ready
# Btrfs subvolumes/timers in the installed root, a newer local mirror/package
# version changes root metadata deterministically. Real in-VM update, migration,
# Snapper rollback and pacman guard need a booted Arch system and are skipped.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror-v1" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root-v1" "$TMP/mirror-v1" --user alice --profile recommended >/dev/null

# A vN+1 local mirror (same package set, newer version) should feed a new root.
python3 - "$TMP/spec.json" "$TMP/spec-v2.json" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1]))
for pkg in spec["packages"]:
    pkg["version"] = "0.2.0"
    files = pkg.get("files", {})
    if "usr/share/tom/VERSION" in files:
        files["usr/share/tom/VERSION"] = "0.2.0-dev\n"
json.dump(spec, open(sys.argv[2], "w"), indent=2)
PY
tom_fixture_mirror "$TMP/spec-v2.json" "$TMP/mirror-v2" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root-v2" "$TMP/mirror-v2" --user alice --profile recommended >/dev/null
assert_eq "$(cat "$TMP/root-v1/usr/share/tom/VERSION")" "0.1.0-dev" "v1 installed version"
assert_eq "$(cat "$TMP/root-v2/usr/share/tom/VERSION")" "0.2.0-dev" "v2 installed version"
python3 - "$TMP/root-v1/etc/tom/image-build.json" "$TMP/root-v2/etc/tom/image-build.json" <<'PY'
import json, sys
v1 = json.load(open(sys.argv[1]))
v2 = json.load(open(sys.argv[2]))
p1 = {p["name"]: p["version"] for p in v1["packages"]}
p2 = {p["name"]: p["version"] for p in v2["packages"]}
assert p1["tom"] == "0.1.0dev-1" and p2["tom"] == "0.2.0-1", (p1["tom"], p2["tom"])
assert set(p1) == set(p2)
print("ok - local vN+1 mirror yields newer root package metadata")
PY
pass "vN and vN+1 offline mirrors/root metadata update deterministically"

assert_file "$TMP/root-v1/etc/fstab"
assert_contains "$(cat "$TMP/root-v1/etc/fstab")" " / btrfs subvol=@,compress=zstd:3,noatime" "root subvolume"
assert_contains "$(cat "$TMP/root-v1/etc/fstab")" " /.snapshots btrfs subvol=@snapshots,compress=zstd:3,noatime" "snapshots subvolume"
assert_eq "$(readlink "$TMP/root-v1/etc/systemd/system/timers.target.wants/snapper-timeline.timer")" \
  "/usr/lib/systemd/system/snapper-timeline.timer" "snapper timeline timer enabled"
assert_eq "$(readlink "$TMP/root-v1/etc/systemd/system/timers.target.wants/snapper-cleanup.timer")" \
  "/usr/lib/systemd/system/snapper-cleanup.timer" "snapper cleanup timer enabled"
pass "T5 snapshot plumbing (Btrfs @snapshots + Snapper timers) is present in the root image"

"$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root-v2" --mirror "$TMP/mirror-v2" \
  --output "$TMP/iso-v2" --fixture >/dev/null
assert_file "$TMP/iso-v2/iso/tom/mirror/aarch64/tom-0.2.0-1-any.pkg.tar.zst"
python3 - "$TMP/iso-v2/iso/tom/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["mirror"]["packages"] == 8
assert "tom" in m["root"]["packages"]
print("ok - vN+1 ISO manifest carries the updated mirror/root")
PY
pass "newer local mirror/root packages can be assembled into the ISO payload"

skip "T5 real VM update, one-time migration, Snapper rollback and pacman guard" \
  "needs a booted Arch VM with pacman/update pipeline and Snapper; see docs/status.md"

echo
echo "T5 update/snapshot artifact checks passed (VM update flow pending)."
