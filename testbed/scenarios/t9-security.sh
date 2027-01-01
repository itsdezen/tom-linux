#!/bin/bash
# T9 (security boundaries) — real host checks: tampered root/mirror/ISO bytes
# are rejected by ISO staging/verification, installer refusal paths (plaintext
# password, invalid disk/UUID, non-root execute), root build refuses / and
# unmanaged roots, and the new M3b libraries import no network modules.
# Root-environment probes needing Linux user namespaces stay skipped on macOS.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"
HASH_FILE="$TMP/password.hash"
printf '%s\n' '$6$fixture$t9secret' >"$HASH_FILE"

ISO_BUILD="$PROJECT_ROOT/bin/tom-iso-build"
INSTALLER="$PROJECT_ROOT/bin/tom-installer"
tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root" "$TMP/mirror" --user alice --encrypt \
  --luks-uuid "$LUKS_UUID" --password-hash-file "$HASH_FILE" >/dev/null
"$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out" --fixture >/dev/null
"$ISO_BUILD" --verify "$TMP/out" >/dev/null

# Single-byte corruption of a root image fails verification and rebuild.
cp -R "$TMP/out" "$TMP/out-corrupt-root"
python3 - "$TMP/out-corrupt-root/iso/tom/root/root.tar.xz" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
data = bytearray(p.read_bytes())
data[-1] ^= 0x01
p.write_bytes(data)
PY
if out=$("$ISO_BUILD" --verify "$TMP/out-corrupt-root" 2>&1); then
  fail "corrupted root image must fail ISO verification"
fi
assert_contains "$out" "checksum mismatch for tom/root/root.tar.xz" "corrupted root error"
pass "single-byte corrupted root image payload is rejected"

# Tampered mirror package/database make ISO assembly fail before output.
cp -R "$TMP/mirror" "$TMP/bad-pkg-mirror"
printf 'x' >>"$TMP/bad-pkg-mirror/aarch64/tom-0.1.0dev-1-any.pkg.tar.zst"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/bad-pkg-mirror" \
  --output "$TMP/bad-out" --fixture 2>&1); then
  fail "tampered mirror package must fail ISO assembly"
fi
assert_contains "$out" "checksum mismatch" "tampered mirror package error"
[[ ! -e $TMP/bad-out ]] || fail "failed tampered-mirror ISO build must not create output"
cp -R "$TMP/mirror" "$TMP/bad-db-mirror"
printf 'x' >>"$TMP/bad-db-mirror/aarch64/tom.db.tar.gz"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/bad-db-mirror" \
  --output "$TMP/bad-out2" --fixture 2>&1); then
  fail "tampered mirror database must fail ISO assembly"
fi
assert_contains "$out" "mirror repository database checksum mismatch" "tampered mirror database error"
pass "tampered offline mirror package/database payloads are rejected"

# Installer safe refusals and no secret leakage in plans.
printf 'plaintext-password\n' >"$TMP/plain.hash"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice --password-hash-file "$TMP/plain.hash" 2>&1); then
  fail "plaintext password must be rejected"
fi
assert_contains "$out" "plaintext passwords are never accepted" "plaintext rejection"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk '/dev/vda;rm' --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice 2>&1); then
  fail "unsafe disk device string must be rejected"
fi
assert_contains "$out" "invalid target disk" "unsafe disk rejection"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk /dev/vda --mountpoint / --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice 2>&1); then
  fail "installer mountpoint / must be rejected"
fi
assert_contains "$out" "refusing mountpoint" "mountpoint / rejection"
"$INSTALLER" --plan --platform aarch64 --profile recommended --encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --luks-uuid "$LUKS_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice \
  --password-hash-file "$HASH_FILE" >"$TMP/plan.json" 2>/dev/null
assert_not_contains "$(cat "$TMP/plan.json")" "t9secret" "plan never contains password hash"
if [[ $(id -u) -ne 0 ]]; then
  if out=$("$INSTALLER" --execute --platform aarch64 --profile recommended --no-encrypt \
    --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
    --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
    --fixture --packages-mode fixture --user alice 2>&1); then
    fail "non-root installer execute must fail"
  fi
  assert_contains "$out" "--execute requires root" "non-root execute refusal"
else
  skip "non-root installer execute refusal" "running as root"
fi
pass "installer rejects plaintext passwords, unsafe devices/mountpoints and non-root execute"

# Root builder cannot target / or overwrite unmanaged roots.
if out=$("$PROJECT_ROOT/bin/tom-root-build" --root / --fixture --mirror "$TMP/mirror" \
  --platform aarch64 --user alice 2>&1); then
  fail "root builder must refuse /"
fi
assert_contains "$out" "refusing to build into the live root" "root builder / refusal"
mkdir -p "$TMP/unmanaged"
printf 'keep\n' >"$TMP/unmanaged/keep"
if out=$("$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/unmanaged" --fixture \
  --mirror "$TMP/mirror" --platform aarch64 --user alice 2>&1); then
  fail "root builder must refuse unmanaged non-empty root"
fi
assert_contains "$out" "refusing to overwrite non-empty root" "unmanaged root refusal"
assert_eq "$(cat "$TMP/unmanaged/keep")" "keep" "unmanaged root preserved"
pass "root builder refuses / and unmanaged non-empty target roots"

# New M3b runtime libraries are offline-only (no network modules).
if grep -En '(^|[[:space:]])(import|from)[[:space:]]+(socket|ssl|http|urllib|ftplib|requests|httpx)\b|curl|wget' \
  "$PROJECT_ROOT/lib/tom/iso_build.py" "$PROJECT_ROOT/lib/tom/installer.py" >"$TMP/net" 2>/dev/null; then
  cat "$TMP/net" >&2
  fail "ISO/installer libraries must not use network APIs"
fi
pass "ISO/installer libraries contain no network APIs"

# Corrupted ISO sidecar/image (if xorriso/mtools are available on the host).
if command -v xorriso >/dev/null 2>&1 && command -v mformat >/dev/null 2>&1 &&
  command -v mmd >/dev/null 2>&1 && command -v mcopy >/dev/null 2>&1; then
  "$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out-iso" \
    --fixture --iso "$TMP/security.iso" >/dev/null
  cp "$TMP/security.iso" "$TMP/security-bad.iso"
  cp "$TMP/security.iso.sha256" "$TMP/security-bad.iso.sha256"
  python3 - "$TMP/security-bad.iso" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
data = bytearray(p.read_bytes())
data[len(data) // 2] ^= 0x01
p.write_bytes(data)
PY
  if out=$("$ISO_BUILD" --verify-iso "$TMP/security-bad.iso" 2>&1); then
    fail "corrupted ISO must fail checksum verification"
  fi
  assert_contains "$out" "checksum mismatch" "corrupted ISO error"
  "$ISO_BUILD" --verify-iso "$TMP/security.iso" >/dev/null
  pass "single-byte corrupted ISO is rejected by pinned checksum verification"
else
  skip "single-byte corrupted ISO verification" "xorriso/mtools not available"
fi

if [[ $(uname -s) == Darwin ]] && [[ $(id -u) -ne 0 ]]; then
  skip "T9 root ignores fixture env vars" "no unprivileged user namespaces on macOS; covered by s0-hw-platform on Linux/root"
else
  skip "T9 root ignores fixture env vars" "exercised by s0-hw-platform in a Linux/root environment"
fi
skip "T9 VM offline zero-outbound-network check" "needs a booted Arch Tom VM with network telemetry (QEMU runs use -nic none)"

echo
echo "T9 security boundary checks passed."
