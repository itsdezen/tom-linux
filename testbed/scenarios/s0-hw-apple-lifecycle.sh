#!/bin/bash
# S0 (Apple Silicon lifecycle entrypoints) — real tom-apple-boot/tom-apple
# package payloads installed via install-files, dispatched through
# tom-lifecycle-dispatch on fixture platforms with --root temp targets.
# Hermetic: temp roots only; no real disk, LUKS or host state mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

root="$TMP/installed-root"
for pkg in tom tom-hw tom-boot tom-apple-boot tom-apple; do
  bash "$PROJECT_ROOT/packages/install-files.sh" "$pkg" "$root" >/dev/null ||
    fail "install-files.sh failed for $pkg"
done
chmod -R go-w "$root"

for path in \
  usr/lib/tom/apple-boot/setup-boot \
  usr/lib/tom/apple-boot/provision-prepare \
  usr/lib/tom/apple-boot/provision-commit \
  usr/lib/tom/apple-boot/provision-verify \
  usr/lib/tom/apple-boot/reset-prepare \
  usr/lib/tom/apple-boot/reset-verify \
  usr/lib/tom/apple-boot/reset-commit \
  usr/lib/tom/apple-boot/reset-rollback \
  usr/lib/tom/apple-boot/update-verify \
  usr/lib/tom/apple-boot/update-takeover \
  usr/lib/tom/apple-boot/luks-slots \
  usr/lib/tom/apple/setup-system \
  usr/lib/tom/apple/setup-user \
  usr/lib/tom/apple/post-install \
  usr/lib/tom/apple/pre-remove \
  usr/lib/tom/lib/apple-platform.sh; do
  assert_file "$root/$path"
done
[[ -x $root/usr/lib/tom/apple-boot/setup-boot && -x $root/usr/lib/tom/apple/setup-system ]] ||
  fail "installed Apple entrypoints must be executable"
pass "tom-apple-boot and tom-apple install real lifecycle entrypoints and shared helper"

make_world() {
  local dir=$1 platform=$2 arch=$3
  mkdir -p "$dir/bin" "$dir/proc" "$dir/sys" "$dir/image"
  if [[ $platform == aarch64-apple ]]; then
    mkdir -p "$dir/proc/device-tree"
    printf 'apple,j416c\0apple,t6021\0apple,arm-platform\0' >"$dir/proc/device-tree/compatible"
  fi
  cat >"$dir/bin/uname" <<SH
#!/bin/bash
[[ \${1:-} == -m ]] && { echo $arch; exit 0; }
exec /usr/bin/uname "\$@"
SH
  chmod +x "$dir/bin/uname"
}
make_world "$TMP/x86" x86 x86_64
make_world "$TMP/arm" aarch64 aarch64
make_world "$TMP/apple" aarch64-apple aarch64

dispatch() {
  local platform=$1
  shift
  env -i PATH="$TMP/$platform/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C \
    TOM_PROC_ROOT="$TMP/$platform/proc" TOM_SYS_ROOT="$TMP/$platform/sys" \
    TOM_IMAGE_ROOT="$TMP/$platform/image" TOM_LIFECYCLE_ROOT="$root" \
    "$PROJECT_ROOT/bin/tom-lifecycle-dispatch" "$@"
}

for platform in x86 arm; do
  out=$(dispatch "$platform" --resolve setup-boot) || fail "$platform setup-boot resolves as no-op"
  [[ -z $out ]] || fail "$platform setup-boot must resolve to nothing, got: $out"
  dispatch "$platform" setup-boot --root "$TMP/never" >/dev/null ||
    fail "$platform setup-boot is a no-op"
  [[ ! -e $TMP/never ]] || fail "$platform setup-boot must not write"
done
pass "x86 and generic aarch64 keep generic lifecycle no-op paths"

for op in provision-prepare provision-commit provision-verify reset-prepare \
  reset-verify reset-commit reset-rollback update-verify update-takeover \
  luks-slots setup-boot; do
  out=$(dispatch apple --resolve "$op") || fail "Apple resolves $op"
  [[ $out == "$root/usr/lib/tom/apple-boot/$op" ]] ||
    fail "Apple $op resolves to tom-apple-boot entrypoint: $out"
done
for op in setup-system setup-user post-install pre-remove; do
  out=$(dispatch apple --resolve "$op") || fail "Apple resolves runtime $op"
  [[ $out == "$root/usr/lib/tom/apple/$op" ]] ||
    fail "Apple $op resolves to tom-apple runtime entrypoint: $out"
done
pass "all shipped Apple entrypoints resolve through tom-lifecycle-dispatch"

target="$TMP/target-boot"
mkdir -p "$target"
out=$(dispatch apple setup-boot --root "$target") || fail "setup-boot runs"
assert_contains "$out" "m1n1 -> U-Boot -> Limine" "setup-boot message"
assert_file "$target/var/lib/tom/apple-boot/boot.conf"
assert_contains "$(cat "$target/var/lib/tom/apple-boot/boot.conf")" "platform=aarch64-apple" "boot.conf platform"
assert_contains "$(cat "$target/var/lib/tom/apple-boot/boot.conf")" "boot_backend=limine" "boot.conf backend"
before=$(shasum -a 256 "$target/var/lib/tom/apple-boot/boot.conf" | awk '{print $1}')
dispatch apple setup-boot --root "$target" >/dev/null || fail "setup-boot idempotent"
assert_eq "$(shasum -a 256 "$target/var/lib/tom/apple-boot/boot.conf" | awk '{print $1}')" "$before" "setup-boot leaves boot.conf unchanged"
dispatch apple setup-boot image-first-boot --root "$target" >/dev/null ||
  fail "setup-boot image-first-boot runs"
assert_file "$target/var/lib/tom/image/boot-rebuild"
rm -f "$target/var/lib/tom/image/boot-rebuild"
if dispatch apple setup-boot bogus --root "$target" >/dev/null 2>&1; then
  fail "setup-boot rejects unknown mode"
fi
out=$(dispatch apple setup-system --root "$target") || fail "setup-system runs"
assert_file "$target/var/lib/tom/apple/runtime.conf"
assert_contains "$(cat "$target/var/lib/tom/apple/runtime.conf")" "platform=aarch64-apple" "runtime.conf platform"
dispatch apple setup-system image-first-boot --root "$target" >/dev/null ||
  fail "setup-system image-first-boot runs"
assert_file "$target/var/lib/tom/image/boot-rebuild"
rm -f "$target/var/lib/tom/image/boot-rebuild"
if dispatch apple setup-system bogus --root "$target" >/dev/null 2>&1; then
  fail "setup-system rejects unknown mode"
fi
status=0
dispatch apple post-install --root "$target" >/dev/null 2>&1 || status=$?
(( status == 2 )) || fail "post-install needs an app argument"
dispatch apple post-install firefox --root "$target" >/dev/null || fail "post-install runs"
dispatch apple pre-remove firefox --root "$target" >/dev/null || fail "pre-remove runs"
mkdir -p "$TMP/home"
dispatch apple setup-user >/dev/null || fail "setup-user runs as user"
pass "setup-boot/setup-system and runtime hooks are idempotent with image-first-boot markers"

# Provisioning lifecycle: staged unlock blocks verify; commit removes it and
# requests a rebuild; retry is idempotent.
ptarget="$TMP/target-provision"
mkdir -p "$ptarget"
dispatch apple provision-prepare --root "$ptarget" || fail "provision-prepare runs"
dispatch apple provision-verify --root "$ptarget" || fail "provision-verify passes clean"
mkdir -p "$ptarget/var/lib/tom/apple-boot"
printf 'staged\n' >"$ptarget/var/lib/tom/apple-boot/staged-unlock"
status=0
dispatch apple provision-verify --root "$ptarget" >/dev/null 2>&1 || status=$?
(( status == 1 )) || fail "provision-verify refuses staged unlock"
out=$(dispatch apple provision-commit --root "$ptarget") || fail "provision-commit runs"
assert_contains "$out" "provision-commit complete" "provision-commit message"
[[ ! -e $ptarget/var/lib/tom/apple-boot/staged-unlock ]] || fail "provision-commit removes staged unlock"
assert_file "$ptarget/var/lib/tom/apple-boot/boot-rebuild-request"
dispatch apple provision-verify --root "$ptarget" || fail "provision-verify passes after commit"
dispatch apple provision-commit --root "$ptarget" >/dev/null || fail "provision-commit retry is idempotent"
pass "provision prepare/verify/commit remove staged unlock and request rebuild"

# Reset lifecycle: prepare/verify, commit consumes a throwaway key without
# storing it, retries are idempotent and rollback clears staging.
rtarget="$TMP/target-reset"
mkdir -p "$rtarget"
dispatch apple reset-prepare --root "$rtarget" || fail "reset-prepare runs"
dispatch apple reset-verify --root "$rtarget" || fail "reset-verify passes after prepare"
dispatch apple reset-prepare --root "$rtarget" || fail "reset-prepare idempotent"
secret='FIXTURE-THROWAWAY-KEY-DO-NOT-STORE'
printf '%s\n' "$secret" | dispatch apple reset-commit --root "$rtarget" >/dev/null ||
  fail "reset-commit consumes key"
if dispatch apple reset-verify --root "$rtarget" >/dev/null 2>&1; then
  fail "reset-verify must fail after commit"
fi
assert_file "$rtarget/var/lib/tom/apple-boot/reset-committed"
if grep -RIn "$secret" "$rtarget" >/dev/null 2>&1; then
  fail "reset-commit must never store the throwaway key"
fi
printf '%s\n' "$secret" | dispatch apple reset-commit --root "$rtarget" >/dev/null ||
  fail "reset-commit retry is idempotent"
dispatch apple reset-prepare --root "$rtarget" || fail "reset-prepare after commit"
dispatch apple reset-rollback --root "$rtarget" || fail "reset-rollback runs"
if dispatch apple reset-verify --root "$rtarget" >/dev/null 2>&1; then
  fail "reset-verify must fail after rollback"
fi
[[ ! -e $rtarget/var/lib/tom/apple-boot/reset ]] || fail "reset-rollback removes staging"
dispatch apple reset-rollback --root "$rtarget" || fail "reset-rollback idempotent"
pass "reset lifecycle stages, verifies, consumes throwaway key and rolls back cleanly"

# Update verify requires the Apple boot state and a Limine config; takeover
# only approves normalized absolute paths.
utarget="$TMP/target-update"
mkdir -p "$utarget"
if dispatch apple update-verify --root "$utarget" >/dev/null 2>&1; then
  fail "update-verify fails before setup-boot"
fi
dispatch apple setup-boot --root "$utarget" >/dev/null || fail "setup-boot for update-verify"
if dispatch apple update-verify --root "$utarget" >/dev/null 2>&1; then
  fail "update-verify fails without limine.conf"
fi
mkdir -p "$utarget/boot"
printf 'timeout: 3\nTOM_LINUX=1\n' >"$utarget/boot/limine.conf"
dispatch apple update-verify --root "$utarget" >/dev/null || fail "update-verify passes with limine.conf"
printf 'broken\n' >"$utarget/var/lib/tom/apple-boot/boot.conf"
if dispatch apple update-verify --root "$utarget" >/dev/null 2>&1; then
  fail "update-verify rejects malformed boot state"
fi
dispatch apple setup-boot --root "$utarget" >/dev/null || fail "restore boot.conf"
dispatch apple update-takeover --root "$utarget" /etc/tom/z /etc/tom/a /etc/tom/z >/dev/null ||
  fail "update-takeover accepts absolute paths"
assert_eq "$(cat "$utarget/var/lib/tom/apple-boot/takeover-paths")" $'/etc/tom/a\n/etc/tom/z' "takeover paths sorted unique"
if dispatch apple update-takeover --root "$utarget" relative/path >/dev/null 2>&1; then
  fail "update-takeover rejects relative paths"
fi
if dispatch apple update-takeover --root "$utarget" /etc/../escape >/dev/null 2>&1; then
  fail "update-takeover rejects dot-dot paths"
fi
printf '/etc/tom/stdin-path\n' | dispatch apple update-takeover --root "$utarget" >/dev/null ||
  fail "update-takeover reads stdin paths"
assert_eq "$(cat "$utarget/var/lib/tom/apple-boot/takeover-paths")" "/etc/tom/stdin-path" "takeover stdin paths"
pass "update-verify validates Apple boot state and Limine config; takeover normalizes approved paths"

# LUKS slot recording/query.
ltarget="$TMP/target-luks"
mkdir -p "$ltarget"
if dispatch apple luks-slots --root "$ltarget" --owner >/dev/null 2>&1; then
  fail "luks-slots --owner fails before any owner is recorded"
fi
dispatch apple luks-slots --root "$ltarget" --record --owner 1 1 0 1 >/dev/null ||
  fail "luks-slots records slots and owner"
assert_eq "$(cat "$ltarget/var/lib/tom/apple-boot/luks-slots")" $'0\n1' "recorded LUKS slots sorted"
assert_eq "$(dispatch apple luks-slots --root "$ltarget" --owner)" "1" "recorded owner slot"
dispatch apple luks-slots --root "$ltarget" --record --owner 2 2 1 >/dev/null ||
  fail "luks-slots replaces slots/owner"
assert_eq "$(cat "$ltarget/var/lib/tom/apple-boot/luks-slots")" $'1\n2' "replaced LUKS slots"
assert_eq "$(dispatch apple luks-slots --root "$ltarget" --owner)" "2" "replaced owner slot"
if dispatch apple luks-slots --root "$ltarget" --record 32 >/dev/null 2>&1; then
  fail "luks-slots rejects out-of-range slots"
fi
if dispatch apple luks-slots --root "$ltarget" --record --owner 2 0 1 >/dev/null 2>&1; then
  fail "luks-slots rejects an owner slot not in the kept set"
fi
pass "luks-slots records kept slots and reports the owner slot"

# Recursive --root validation errors do not write outside temp.
if dispatch apple provision-prepare --root relative/root >/dev/null 2>&1; then
  fail "entrypoint rejects relative --root"
fi
if dispatch apple provision-prepare --root /tmp/../escape >/dev/null 2>&1; then
  fail "entrypoint rejects dot-dot --root"
fi
pass "Apple entrypoints validate fixture roots"

echo
echo "S0 Apple Silicon lifecycle checks passed."
