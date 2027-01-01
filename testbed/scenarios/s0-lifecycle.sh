#!/bin/bash
# S0 (lifecycle dispatch) — platform lifecycle operations on fixture platforms,
# trust rules, and the hardware platform-setup leaf.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

dispatch="$PROJECT_ROOT/bin/tom-lifecycle-dispatch"
hardware_leaf="$PROJECT_ROOT/install/hardware/platform-setup.sh"
assert_file "$dispatch"
assert_file "$hardware_leaf"
assert_file "$PROJECT_ROOT/lib/tom/hw.sh"

make_platform() {
  local dir=$1 platform=$2 arch
  mkdir -p "$dir/bin" "$dir/proc" "$dir/sys" "$dir/image"
  case "$platform" in
    x86) arch=x86_64 ;;
    aarch64) arch=aarch64 ;;
    aarch64-apple)
      arch=aarch64
      mkdir -p "$dir/proc/device-tree"
      printf 'apple,j416c\0' >"$dir/proc/device-tree/compatible"
      ;;
  esac
  cat >"$dir/bin/uname" <<SH
#!/bin/bash
[[ \${1:-} == -m ]] && { echo $arch; exit 0; }
exec /usr/bin/uname "\$@"
SH
  chmod +x "$dir/bin/uname"
}

for platform in x86 aarch64 aarch64-apple; do
  make_platform "$TMP/$platform" "$platform"
done
mkdir -p "$TMP/contradiction/bin" "$TMP/contradiction/proc/device-tree" "$TMP/contradiction/sys"
printf '%s\0' apple,j416c qcom,x1e80100 >"$TMP/contradiction/proc/device-tree/compatible"
cp "$TMP/aarch64-apple/bin/uname" "$TMP/contradiction/bin/uname"

required_operations=(provision-prepare provision-commit provision-verify reset-prepare reset-verify reset-commit reset-rollback update-verify update-takeover luks-slots setup-boot)
setup_operations=(setup-system setup-user post-install pre-remove enable-fingerprint disable-fingerprint)
all_operations=("${required_operations[@]}" "${setup_operations[@]}")

install_implementation() {
  local root=$1 dir=$2 operation
  rm -rf "$root"
  mkdir -p "$root/$dir"
  for operation in "${all_operations[@]}"; do
    cat >"$root/$dir/$operation" <<SH
#!/bin/bash
{ printf '%s' "$operation"; (( \$# == 0 )) || printf ' %q' "\$@"; echo; } >>"$TMP/ran"
env >"$TMP/env"
[[ ! -e $TMP/fail-with ]] || exit "\$(<"$TMP/fail-with")"
SH
    chmod 755 "$root/$dir/$operation"
  done
  chmod -R go-w "$root"
}

on() {
  local platform=$1 root=$2
  shift 2
  env -i PATH="$TMP/$platform/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$TMP" LC_ALL=C \
    TOM_PROC_ROOT="$TMP/$platform/proc" TOM_SYS_ROOT="$TMP/$platform/sys" \
    TOM_IMAGE_ROOT="$TMP/$platform/image" TOM_LIFECYCLE_ROOT="$root" \
    "$dispatch" "$@"
}

# An ordinary Bash launch with a decoy -p is refused before resolving anything.
status=0
output=$(/bin/bash "$dispatch" -p 2>&1) || status=$?
(( status == 126 )) && [[ $output == "Refusing an unsafe Bash startup." ]] ||
  fail "an ordinary Bash launch is refused" "status $status: $output"
pass "an ordinary Bash launch is refused"

full="$TMP/full"
install_implementation "$full" usr/lib/tom/apple-boot

# x86 and plain aarch64 register no package: every operation is a no-op even
# with Apple entrypoints on disk.
for platform in x86 aarch64; do
  for operation in "${all_operations[@]}"; do
    rm -f "$TMP/ran"
    output=$(on "$platform" "$full" "$operation" --flag 2>&1) || fail "$platform: $operation is a no-op" "$output"
    [[ -z $output && ! -e $TMP/ran ]] || fail "$platform: $operation runs nothing and says nothing: $output"
    output=$(on "$platform" "$full" --resolve "$operation" 2>&1) || fail "$platform: $operation resolves" "$output"
    [[ -z $output ]] || fail "$platform: $operation resolves to nothing: $output"
  done
  pass "$platform: every lifecycle operation is a no-op"
done

# Apple boot entrypoints receive arguments, a cleared environment and fixed PATH.
export CALLER_SECRET=leak
for operation in "${required_operations[@]}"; do
  rm -f "$TMP/ran"
  on aarch64-apple "$full" "$operation" first "second arg" || fail "apple: $operation runs its entrypoint"
  [[ $(cat "$TMP/ran") == "$operation first second\\ arg" ]] ||
    fail "apple: $operation passes arguments" "$(cat "$TMP/ran")"
  ! grep -q CALLER_SECRET "$TMP/env" || fail "apple: $operation leaks caller environment"
  grep -qx 'PATH=/usr/local/sbin:/usr/local/bin:/usr/bin' "$TMP/env" ||
    fail "apple: $operation runs with fixed PATH" "$(cat "$TMP/env")"
  resolved=$(on aarch64-apple "$full" --resolve "$operation") || fail "apple: $operation resolves"
  [[ $resolved == "$full/usr/lib/tom/apple-boot/$operation" ]] ||
    fail "apple: $operation resolves to its entrypoint" "$resolved"
done
unset CALLER_SECRET
echo 7 >"$TMP/fail-with"
status=0
on aarch64-apple "$full" provision-commit || status=$?
(( status == 7 )) || fail "apple: entrypoint exit status propagates" "status $status"
rm -f "$TMP/fail-with"
pass "apple boot entrypoints run with arguments, clean environment and fixed PATH"

# Missing boot package: required operations exit 3 naming package and path;
# optional operations are no-ops.
empty="$TMP/empty"
mkdir -p "$empty"
for operation in "${required_operations[@]}"; do
  status=0
  output=$(on aarch64-apple "$empty" "$operation" 2>&1) || status=$?
  (( status == 3 )) || fail "apple: required $operation exits 3 when boot package missing" "status $status: $output"
  [[ $output == "Error: $operation on aarch64-apple needs tom-apple-boot, which provides /usr/lib/tom/apple-boot/$operation; it is not installed" ]] ||
    fail "apple: required $operation names package and entrypoint" "$output"
  status=0
  on aarch64-apple "$empty" --resolve "$operation" >/dev/null 2>&1 || status=$?
  (( status == 3 )) || fail "apple: required $operation --resolve exits 3" "status $status"
done
for operation in "${setup_operations[@]}"; do
  status=0
  output=$(on aarch64-apple "$empty" "$operation" 2>&1) || status=$?
  (( status == 0 )) && [[ -z $output ]] || fail "apple: optional $operation is a no-op without package" "$output"
done
pass "missing Apple packages fail required operations with exit 3 and leave optional ones no-op"

# Installed package predating an operation is named with its version.
older="$TMP/older"
mkdir -p "$older/usr/lib/tom/apple-boot" "$older/var/lib/pacman/local/tom-apple-boot-20260921-10"
for operation in "${required_operations[@]}"; do
  status=0
  output=$(on aarch64-apple "$older" "$operation" 2>&1) || status=$?
  (( status == 1 )) && [[ $output == "Error: $operation on aarch64-apple needs /usr/lib/tom/apple-boot/$operation, which tom-apple-boot 20260921-10 does not provide; update tom-apple-boot" ]] ||
    fail "apple: an older package is named with its version" "status $status: $output"
done
pass "an installed package lacking a required entrypoint names its version"

# System/setup/app operations live in tom-apple's directory and stay optional.
boot_only="$TMP/boot-only"
install_implementation "$boot_only" usr/lib/tom/apple-boot
setup_dir="$TMP/setup"
install_implementation "$setup_dir" usr/lib/tom/apple
rm -rf "$setup_dir/usr/lib/tom/apple-boot"
for operation in "${setup_operations[@]}"; do
  rm -f "$TMP/ran"
  output=$(on aarch64-apple "$setup_dir" "$operation" 2>&1) || fail "apple: setup $operation runs" "$output"
  [[ $(cat "$TMP/ran") == "$operation" ]] || fail "apple: setup $operation used apple dir" "$(cat "$TMP/ran")"
  resolved=$(on aarch64-apple "$setup_dir" --resolve "$operation") || fail "apple: setup $operation resolves"
  [[ $resolved == "$setup_dir/usr/lib/tom/apple/$operation" ]] || fail "apple: setup $operation path" "$resolved"
done
status=0
output=$(on aarch64-apple "$boot_only" setup-system 2>&1) || status=$?
(( status == 0 )) && [[ -z $output ]] || fail "apple: setup-system absent from apple is optional" "$output"
pass "setup operations resolve in tom-apple, never tom-apple-boot, and are optional"

# Untrusted entrypoints never run.
untrusted() {
  local description=$1 operation=$2
  rm -f "$TMP/ran"
  if output=$(on aarch64-apple "$full" "$operation" 2>&1); then
    fail "apple: $description must be refused"
  fi
  [[ ! -e $TMP/ran ]] || fail "apple: $description must never run"
  [[ $output == *"refusing /usr/lib/tom/apple-boot/$operation"* ]] || fail "apple: $description is named" "$output"
  if on aarch64-apple "$full" --resolve "$operation" >/dev/null 2>&1; then
    fail "apple: $description must not resolve"
  fi
}
install_implementation "$full" usr/lib/tom/apple-boot
chmod g+w "$full/usr/lib/tom/apple-boot/reset-commit"
untrusted "a group-writable entrypoint" reset-commit
install_implementation "$full" usr/lib/tom/apple-boot
chmod o+w "$full/usr/lib/tom/apple-boot/provision-commit"
untrusted "a world-writable entrypoint" provision-commit
install_implementation "$full" usr/lib/tom/apple-boot
chmod o+w "$full/usr/lib/tom"
untrusted "an entrypoint in a world-writable directory" provision-verify
install_implementation "$full" usr/lib/tom/apple-boot
mv "$full/usr/lib/tom/apple-boot/provision-prepare" "$TMP/elsewhere"
ln -s "$TMP/elsewhere" "$full/usr/lib/tom/apple-boot/provision-prepare"
untrusted "a symlinked entrypoint" provision-prepare
install_implementation "$full" usr/lib/tom/apple-boot
chmod 644 "$full/usr/lib/tom/apple-boot/update-verify"
untrusted "a non-executable entrypoint" update-verify
install_implementation "$full" usr/lib/tom/apple-boot
rm "$full/usr/lib/tom/apple-boot/reset-verify"
mkdir "$full/usr/lib/tom/apple-boot/reset-verify"
chmod 755 "$full/usr/lib/tom/apple-boot/reset-verify"
untrusted "a directory in place of an entrypoint" reset-verify
pass "untrusted lifecycle entrypoints never run"

# Usage, contradiction and relative fixture root handling.
for arguments in "" "unknown-operation" "--resolve" "--resolve unknown-operation"; do
  rm -f "$TMP/ran"
  status=0
  output=$(on aarch64-apple "$full" $arguments 2>&1) || status=$?
  (( status == 2 )) && [[ $output == Usage:* ]] || fail "'$arguments' is a usage error" "status $status: $output"
  [[ ! -e $TMP/ran ]] || fail "'$arguments' runs nothing"
done
status=0
output=$(on contradiction "$full" provision-commit 2>&1) || status=$?
(( status != 0 )) && [[ $output == *"cannot determine the hardware platform for provision-commit"* ]] ||
  fail "an undetermined platform fails closed" "status $status: $output"
rm -f "$TMP/ran"
if output=$(cd "$TMP" && env -i PATH="$TMP/aarch64-apple/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" \
  TOM_PROC_ROOT="$TMP/aarch64-apple/proc" TOM_SYS_ROOT="$TMP/aarch64-apple/sys" \
  TOM_LIFECYCLE_ROOT="relative/root" "$dispatch" provision-commit 2>&1); then
  fail "a relative fixture root must be refused"
fi
assert_contains "$output" "TOM_LIFECYCLE_ROOT must be an absolute path" "relative fixture root error"
pass "usage, contradictory platform and relative fixture root fail cleanly"

# --- platform-setup hardware leaf -------------------------------------------
setup_lifecycle="$TMP/setup-lifecycle"
install_implementation "$setup_lifecycle" usr/lib/tom/apple-boot
install_implementation "$setup_lifecycle" usr/lib/tom/apple
# install_implementation removes root; recreate both dirs together.
rm -rf "$setup_lifecycle"
mkdir -p "$setup_lifecycle/usr/lib/tom/apple-boot" "$setup_lifecycle/usr/lib/tom/apple"
for entry in apple-boot/setup-boot apple/setup-system; do
  operation=${entry#*/}
  cat >"$setup_lifecycle/usr/lib/tom/$entry" <<SH
#!/bin/bash
{ printf '%s' "$operation"; (( \$# == 0 )) || printf ' %s' "\$@"; echo; } >>"$TMP/ran"
[[ ! -e $TMP/fail && ! -e $TMP/fail-$operation ]]
SH
  chmod 755 "$setup_lifecycle/usr/lib/tom/$entry"
done
chmod -R go-w "$setup_lifecycle"

leaf() {
  local platform=$1 script=$2
  shift 2
  rm -f "$TMP/ran"
  env -i PATH="$TMP/$platform/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$TMP" LC_ALL=C \
    TOM_ROOT="$PROJECT_ROOT" TOM_PROC_ROOT="$TMP/$platform/proc" \
    TOM_SYS_ROOT="$TMP/$platform/sys" TOM_IMAGE_ROOT="$TMP/$platform/image" \
    TOM_LIFECYCLE_ROOT="$setup_lifecycle" "$@" \
    bash -e "$script" >"$TMP/leaf-output" 2>&1
}

if ! leaf aarch64-apple "$hardware_leaf"; then
  cat "$TMP/leaf-output" >&2 || true
  fail "apple: platform-setup leaf runs"
fi
[[ $(cat "$TMP/ran") == $'setup-boot\nsetup-system' ]] ||
  fail "apple: install runs setup-boot then setup-system" "$(cat "$TMP/ran")"
leaf aarch64-apple "$hardware_leaf" TOM_IMAGE_DEFERRED_HARDWARE=1 ||
  fail "apple: platform-setup leaf runs on image first boot" "$(cat "$TMP/leaf-output")"
[[ $(cat "$TMP/ran") == $'setup-boot image-first-boot\nsetup-system image-first-boot' ]] ||
  fail "apple: image first boot passes image-first-boot" "$(cat "$TMP/ran")"
touch "$TMP/fail-setup-boot"
if leaf aarch64-apple "$hardware_leaf"; then
  fail "apple: failed setup-boot must fail the leaf"
fi
[[ $(cat "$TMP/ran") == "setup-boot" ]] || fail "apple: setup-system waits for setup-boot" "$(cat "$TMP/ran")"
rm -f "$TMP/fail-setup-boot"
touch "$TMP/fail-setup-system"
if leaf aarch64-apple "$hardware_leaf"; then
  fail "apple: failed setup-system must fail the leaf"
fi
[[ $(cat "$TMP/ran") == $'setup-boot\nsetup-system' ]] ||
  fail "apple: setup-system runs after setup-boot and fails" "$(cat "$TMP/ran")"
rm -f "$TMP/fail-setup-system"
mv "$setup_lifecycle/usr/lib/tom/apple-boot/setup-boot" "$TMP/setup-boot.saved"
if leaf aarch64-apple "$hardware_leaf"; then
  fail "apple: missing required setup-boot must fail the leaf"
fi
assert_contains "$(cat "$TMP/leaf-output")" "setup-boot on aarch64-apple needs tom-apple-boot" "missing setup-boot error"
mv "$TMP/setup-boot.saved" "$setup_lifecycle/usr/lib/tom/apple-boot/setup-boot"
leaf x86 "$hardware_leaf" TOM_IMAGE_DEFERRED_HARDWARE=1 || fail "x86: platform-setup leaf is a no-op"
[[ ! -e $TMP/ran && ! -s $TMP/leaf-output ]] || fail "x86: platform-setup leaf runs nothing"
pass "platform-setup leaf dispatches boot/system setup and image first-boot hooks"

echo
echo "S0 lifecycle dispatch checks passed."
