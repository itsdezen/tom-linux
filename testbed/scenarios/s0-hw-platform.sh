#!/bin/bash
# S0 (hardware platform) — platform detector, image manifests, fixture isolation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for f in lib/tom/hw.sh bin/tom-hw-platform bin/tom-hw-aarch64-apple \
  bin/tom-hw-aarch64-qualcomm bin/tom-hw-aarch64-n1x bin/tom-hw-aarch64-gb10 \
  testbed/lib/hw-fixture-runner.py testbed/fixtures/hardware/platform-cases.json; do
  assert_file "$PROJECT_ROOT/$f"
done

for command in "$PROJECT_ROOT"/bin/tom-hw-*; do
  [[ -x $command ]] || fail "hardware command is executable: ${command#"$PROJECT_ROOT"/}"
done
pass "hardware commands are executable"

out=$("$PROJECT_ROOT/bin/tom" help hw)
assert_contains "$out" "platform" "tom hw group help lists platform"
out=$("$PROJECT_ROOT/bin/tom" hw platform --help)
assert_contains "$out" "tom hw platform" "tom hw platform --help uses metadata route"

# An ordinary Bash launch with a decoy -p argument is refused before the
# detector reads anything; the shebang's -p is what makes the shell safe.
BASH_BIN=$(command -v bash)
for command in tom-hw-platform tom-hw-x86 tom-hw-aarch64 tom-hw-aarch64-apple \
  tom-hw-aarch64-qualcomm tom-hw-aarch64-n1x tom-hw-aarch64-gb10; do
  if "$BASH_BIN" "$PROJECT_ROOT/bin/$command" -p >/dev/null 2>"$TMP/error"; then
    fail "$command refuses an ordinary Bash launch"
  fi
  grep -Fq "Refusing an unsafe Bash startup" "$TMP/error" ||
    fail "$command explains the refusal" "$(cat "$TMP/error")"
done
pass "platform detector and family predicates refuse an ordinary Bash launch with a decoy -p"

# Fixture roots are honored only for unprivileged callers.
if (( EUID == 0 )); then
  skip "hardware platform fixture matrix" "root ignores fixture roots; run fast as an unprivileged user"
else
  if ! platform_out=$(python3 "$PROJECT_ROOT/testbed/lib/hw-fixture-runner.py" platform); then
    printf '%s\n' "$platform_out" >&2
    fail "platform and image-manifest fixture cases"
  fi
  printf '%s\n' "$platform_out"
  pass "platform detector handles six platforms, contradictions and image manifests"
fi

# Root (or a namespaced root when unprivileged) ignores fixture roots, PATH,
# BASH_ENV and exported functions. Skipped on hosts without user namespaces.
root_runner=()
if (( EUID != 0 )); then
  if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true 2>/dev/null; then
    root_runner=(unshare --user --map-root-user)
  fi
fi

if (( EUID == 0 )) || (( ${#root_runner[@]} > 0 )); then
  live=$("${root_runner[@]}" "$PROJECT_ROOT/bin/tom-hw-platform") ||
    fail "root detects the live platform"
  [[ $live =~ ^(x86|aarch64|aarch64-apple|aarch64-qualcomm|aarch64-n1x|aarch64-gb10)$ ]] ||
    fail "root detects the live platform" "live: $live"

  hostile="$TMP/hostile"
  mkdir -p "$hostile/proc/device-tree" "$hostile/sys/firmware/devicetree/base" \
    "$hostile/image/var/lib/tom/image" "$hostile/bin"
  printf '%s\0' apple,j416c apple,t6021 apple,arm-platform >"$hostile/proc/device-tree/compatible"
  cp "$hostile/proc/device-tree/compatible" "$hostile/sys/firmware/devicetree/base/compatible"
  printf 'format=1\nplatform=aarch64-apple\n' >"$hostile/image/var/lib/tom/image/target"
  printf '#!/bin/bash\necho x86\n' >"$hostile/bin/tom-hw-platform"
  chmod +x "$hostile/bin/tom-hw-platform"
  printf 'echo aarch64\nexit 0\n' >"$TMP/bash-env"

  overridden=$(env \
    TOM_PROC_ROOT="$hostile/proc" TOM_SYS_ROOT="$hostile/sys" TOM_IMAGE_ROOT="$hostile/image" \
    PATH="$hostile/bin:$PROJECT_ROOT/bin:$PATH" BASH_ENV="$TMP/bash-env" \
    'BASH_FUNC_uname%%=() { echo aarch64; }' \
    'BASH_FUNC_mapfile%%=() { tokens=(apple,j416c); }' \
    'BASH_FUNC_stat%%=() { echo 0 644; }' \
    "${root_runner[@]}" "$PROJECT_ROOT/bin/tom-hw-platform") ||
    fail "root detects the live platform with a hostile environment"
  [[ $overridden == "$live" ]] ||
    fail "root ignores fixture roots, PATH, BASH_ENV and exported functions" \
      "live: $live
hostile: $overridden"
  pass "root ignores fixture roots, PATH, BASH_ENV and exported functions"
else
  skip "root ignores fixture roots, PATH, BASH_ENV and exported functions" \
    "no unprivileged user namespaces on this host"
fi

echo
echo "S0 hardware platform checks passed."
