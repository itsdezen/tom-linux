#!/bin/bash
# S0 (host preflight) — read-only preflight/doctor for real Arch/hardware
# slices: host/arch/platform, virtualization, container daemon, Arch tooling,
# disk space, cached preview ISO checksum state, signing tool, actionable hints,
# stable JSON schema and deterministic exit codes. PATH-stubbed/offline;
# fixtures use temp dirs only and never call real tools or network.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PREFLIGHT="$PROJECT_ROOT/bin/tom-hw-preflight"
SCHEMA="$PROJECT_ROOT/lib/tom/hw-preflight.schema.json"
for f in bin/tom-hw-preflight lib/tom/hw-preflight.sh lib/tom/hw-preflight.schema.json; do
  assert_file "$PROJECT_ROOT/$f"
done
[[ -x $PREFLIGHT ]] || fail "bin/tom-hw-preflight must be executable"
python3 -m json.tool "$SCHEMA" >/dev/null || fail "preflight schema is not valid JSON"
bash -n "$PROJECT_ROOT/lib/tom/hw-preflight.sh" "$PREFLIGHT"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning "$PROJECT_ROOT/lib/tom/hw-preflight.sh" "$PREFLIGHT"
fi
pass "preflight command, lib and schema are present and parse"

if grep -Eq '(^|[^A-Za-z_])(curl|wget|nc|ssh|scp|ftp)([^A-Za-z_]|$)' \
  "$PROJECT_ROOT/lib/tom/hw-preflight.sh" "$PREFLIGHT"; then
  fail "preflight must not contain network commands"
fi
pass "preflight is local/read-only with no network commands"

REAL_JQ=$(command -v jq)
HASH_NAME=""
HASH_TOOL=""
if command -v shasum >/dev/null 2>&1; then
  HASH_NAME=shasum
  HASH_TOOL=$(command -v shasum)
elif command -v sha256sum >/dev/null 2>&1; then
  HASH_NAME=sha256sum
  HASH_TOOL=$(command -v sha256sum)
else
  fail "test host needs shasum or sha256sum"
fi
REAL_TR=$(command -v tr || true)

out=$("$PROJECT_ROOT/bin/tom" help hw preflight)
assert_contains "$out" "Read-only host preflight" "preflight router help"
out=$("$PREFLIGHT" --help)
assert_contains "$out" "Usage: tom hw preflight [--json]" "preflight usage"
assert_contains "$out" "Environment overrides" "preflight fixture overrides documented"
pass "preflight routes through tom hw preflight and documents usage"

# --- fixture world builder ---------------------------------------------------
write_stub() {
  local path=$1
  cat >"$path"
  chmod +x "$path"
}

add_version_tool() {
  local dir=$1 name=$2 version=$3
  write_stub "$dir/$name" <<SH
#!/bin/bash
if [[ \${1:-} == "--version" ]]; then
  echo "$version"
  exit 0
fi
exit 0
SH
}

make_world() {
  local dir=$1
  shift
  local omit=" $* "
  mkdir -p "$dir/bin"
  if [[ $omit != *" no-jq "* ]]; then
    ln -s "$REAL_JQ" "$dir/bin/jq"
  fi
  if [[ $omit != *" no-hash "* ]]; then
    ln -s "$HASH_TOOL" "$dir/bin/$HASH_NAME"
  fi
  if [[ -n $REAL_TR ]]; then
    ln -s "$REAL_TR" "$dir/bin/tr"
  fi

  write_stub "$dir/bin/uname" <<'SH'
#!/bin/bash
case "${1:-}" in
  -s) printf '%s\n' "${TOM_TEST_OS-Darwin}" ;;
  -m) printf '%s\n' "${TOM_TEST_ARCH-arm64}" ;;
  *) exit 1 ;;
esac
SH
  write_stub "$dir/bin/sysctl" <<'SH'
#!/bin/bash
if [[ ${1:-} == "-n" && ${2:-} == "kern.hv_support" ]]; then
  printf '%s\n' "${TOM_TEST_HV:-1}"
  exit 0
fi
exit 1
SH
  write_stub "$dir/bin/df" <<'SH'
#!/bin/bash
if [[ -z ${TOM_TEST_DF_FAIL:-} ]]; then
  printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
  printf '/dev/fixture 100000000 1 %s 10%% /\n' "${TOM_TEST_FREE_KB:-20971520}"
  exit 0
fi
exit 1
SH
  if [[ $omit != *" no-qemu "* && $omit != *" no-qemu-aarch64 "* ]]; then
    add_version_tool "$dir/bin" qemu-system-aarch64 "QEMU emulator version 9.0.0"
  fi
  if [[ $omit != *" no-qemu "* && $omit != *" no-qemu-x86_64 "* ]]; then
    add_version_tool "$dir/bin" qemu-system-x86_64 "QEMU emulator version 9.0.0"
  fi
  if [[ $omit != *" no-docker "* ]]; then
    write_stub "$dir/bin/docker" <<'SH'
#!/bin/bash
if [[ ${1:-} == "info" ]]; then
  exit "${TOM_TEST_DOCKER_RC:-1}"
fi
exit 1
SH
  fi
  if [[ $omit != *" no-colima "* ]]; then
    write_stub "$dir/bin/colima" <<'SH'
#!/bin/bash
if [[ ${1:-} == "status" ]]; then
  exit "${TOM_TEST_COLIMA_RC:-1}"
fi
exit 1
SH
  fi
  if [[ $omit != *" no-podman "* ]]; then
    write_stub "$dir/bin/podman" <<'SH'
#!/bin/bash
if [[ ${1:-} == "info" ]]; then
  exit "${TOM_TEST_PODMAN_RC:-1}"
fi
exit 1
SH
  fi
  if [[ $omit != *" no-gpg "* ]]; then
    add_version_tool "$dir/bin" gpg "gpg (GnuPG) 2.4.5"
  fi
  if [[ $omit != *" arch-tools "* && $omit != *" no-arch-tools "* ]]; then
    add_version_tool "$dir/bin" pacman "Pacman 7.0.0"
    add_version_tool "$dir/bin" makepkg "makepkg 7.0.0"
    add_version_tool "$dir/bin" mkinitcpio "mkinitcpio 39"
    add_version_tool "$dir/bin" ukify "ukify 256"
    add_version_tool "$dir/bin" xorriso "xorriso 1.5.6"
    add_version_tool "$dir/bin" mformat "mformat 4.0.43"
    add_version_tool "$dir/bin" mmd "mmd 4.0.43"
    add_version_tool "$dir/bin" mcopy "mcopy 4.0.43"
  fi
}

hash_of() {
  local line
  if [[ $HASH_NAME == shasum ]]; then
    IFS= read -r line < <(shasum -a 256 "$1")
  else
    IFS= read -r line < <(sha256sum "$1")
  fi
  printf '%s' "${line%% *}"
}

make_cache() {
  local dir=$1 mode=$2
  mkdir -p "$dir"
  local iso="$dir/tom-preview-aarch64.iso"
  local sidecar="$iso.sha256"
  case "$mode" in
    ok)
      printf 'fixture preview iso\n' >"$iso"
      printf '%s  tom-preview-aarch64.iso\n' "$(hash_of "$iso")" >"$sidecar"
      ;;
    missing)
      ;;
    no-sidecar)
      printf 'fixture preview iso\n' >"$iso"
      ;;
    bad)
      printf 'fixture preview iso\n' >"$iso"
      printf '%064d  tom-preview-aarch64.iso\n' 0 >"$sidecar"
      ;;
    malformed)
      printf 'fixture preview iso\n' >"$iso"
      printf 'not-a-sha256  tom-preview-aarch64.iso\n' >"$sidecar"
      ;;
  esac
}

validate_schema() {
  local json=$1 label=$2 errors
  errors=$(jq -r --slurpfile schema "$SCHEMA" -f "$PROJECT_ROOT/lib/tom/validate.jq" <<<"$json")
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" >&2
    fail "$label: preflight JSON does not match schema"
  fi
  pass "$label: preflight JSON matches schema"
}

run_world() {
  local world=$1 cache=$2
  shift 2
  env -i PATH="$world/bin" HOME="$TMP/home" LC_ALL=C \
    TOM_PREFLIGHT_CACHE_DIR="$cache" "$@" \
    "$PREFLIGHT" --json
}

# --- ready world: all required prerequisites present -------------------------
full="$TMP/full"
make_world "$full"
cache_ok="$TMP/cache-ok"
make_cache "$cache_ok" ok
mkdir -p "$TMP/home"
saved_entries=$(cd "$TMP" && find full cache-ok home -print | LC_ALL=C sort)

out=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-secret-key)
validate_schema "$out" "ready Darwin fixture"
if ! jq -e '
  .ready == true
  and .schema == 1
  and .host.os == "Darwin" and .host.arch == "arm64" and .host.platform == "aarch64-apple"
  and .host.ready == true
  and .virtualization.ready == true
  and .virtualization.qemu.aarch64.present == true
  and .virtualization.qemu.aarch64.version == "QEMU emulator version 9.0.0"
  and .virtualization.qemu.x86_64.present == true
  and .virtualization.accelerator.kind == "hvf"
  and .virtualization.accelerator.available == true
  and .container.ready == true and .container.backend == "docker"
  and .container.docker.daemon == true and .container.colima.running == true
  and .container.podman.ready == true
  and .arch_tooling.ready == true and (.arch_tooling.missing | length) == 0
  and .arch_tooling.tools.pacman.present == true
  and .arch_tooling.tools.makepkg.present == true
  and .arch_tooling.tools.gpg.present == true
  and .arch_tooling.tools.mkinitcpio.present == true
  and .arch_tooling.tools.ukify.present == true
  and .arch_tooling.tools.xorriso.present == true
  and .arch_tooling.tools.mformat.present == true
  and .arch_tooling.tools.mmd.present == true
  and .arch_tooling.tools.mcopy.present == true
  and .disk.sufficient == true and .disk.available_kb == 20971520
  and .disk.minimum_kb == 8388608
  and .checks == {host:"ok",disk:"ok",virtualization:"ok",arch_tooling:"ok",
                  container:"ok",arch_route:"ok",signing:"ok",preview_iso:"ok"}
  and .cache.preview_iso.status == "ok"
  and .cache.preview_iso.present == true and .cache.preview_iso.sidecar_present == true
  and (.cache.preview_iso.expected_sha256 | length) == 64
  and .cache.preview_iso.expected_sha256 == .cache.preview_iso.actual_sha256
  and .signing.ready == true and .signing.gpg.present == true
  and .signing.gpg.version == "gpg (GnuPG) 2.4.5"
  and .signing.key_configured == true
  and .blocking == [] and .warnings == [] and .hints == []
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ready fixture JSON fields"
fi
pass "ready fixture reports all host/tool/disk/cache/signing checks as OK"

assert_not_contains "$out" "fixture-secret-key" "preflight JSON secrets"

json_again=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-secret-key)
assert_eq "$out" "$json_again" "preflight JSON deterministic for same fixture"

human=$(env -i PATH="$full/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_PREFLIGHT_CACHE_DIR="$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-secret-key "$PREFLIGHT")
assert_contains "$human" "Tom preflight" "human header"
assert_contains "$human" "host: OK Darwin arm64 (platform aarch64-apple)" "human host line"
assert_contains "$human" "virtualization: OK" "human virtualization line"
assert_contains "$human" "arch tooling: OK missing=none" "human arch tooling line"
assert_contains "$human" "disk: OK" "human disk line"
assert_contains "$human" "cache preview ISO: OK" "human cache line"
assert_contains "$human" "signing: OK" "human signing line"
assert_contains "$human" "result: READY" "human ready result"
assert_not_contains "$human" "fixture-secret-key" "preflight human secrets"
assert_eq "$human" "$(env -i PATH="$full/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_PREFLIGHT_CACHE_DIR="$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-secret-key "$PREFLIGHT")" "preflight human deterministic"
pass "human report matches JSON state and is deterministic"

saved_after=$(cd "$TMP" && find full cache-ok home -print | LC_ALL=C sort)
assert_eq "$saved_after" "$saved_entries" "read-only fixture world/cache/home untouched"
pass "preflight leaves fixture world, cache and home untouched"

# --- missing jq / usage errors ----------------------------------------------
no_jq="$TMP/no-jq"
make_world "$no_jq" no-jq
code=0
out=$(run_world "$no_jq" "$cache_ok" 2>&1) || code=$?
assert_eq "$code" 2 "missing jq exit code"
assert_contains "$out" "jq not found" "missing jq error"
code=0
out=$("$PREFLIGHT" --unknown-option 2>&1) || code=$?
assert_eq "$code" 2 "unknown option exit code"
assert_contains "$out" "unknown option" "unknown option error"
code=0
out=$("$PREFLIGHT" --min-free-gb 0 2>&1) || code=$?
assert_eq "$code" 2 "invalid min-free-gb exit code"
assert_contains "$out" "invalid --min-free-gb: 0" "invalid min-free-gb error"
"$PREFLIGHT" --help >/dev/null || fail "--help must exit 0"
pass "usage errors and missing jq use deterministic exit code 2"

# --- missing required prerequisites and hints -------------------------------
# No Arch tooling and no running container daemon -> arch_route fails.
no_tools="$TMP/no-tools"
make_world "$no_tools" no-arch-tools
code=0
out=$(run_world "$no_tools" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=1 TOM_TEST_COLIMA_RC=1 TOM_TEST_PODMAN_RC=1) || code=$?
assert_eq "$code" 1 "missing arch route exit code"
validate_schema "$out" "missing arch route fixture"
if ! jq -e '
  .ready == false
  and .arch_tooling.ready == false and .container.ready == false
  and .checks.arch_route == "fail" and .checks.arch_tooling == "fail"
  and .checks.container == "fail" and .checks.virtualization == "ok"
  and .blocking == ["arch_route"]
  and (.hints | map(select(contains("Arch tooling"))) | length) == 1
  and (.hints | map(select(contains("colima start"))) | length) == 1
  and (.hints | map(select(contains("docker CLI is present"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing arch route JSON fields"
fi
human=$(env -i PATH="$no_tools/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_PREFLIGHT_CACHE_DIR="$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=1 TOM_TEST_COLIMA_RC=1 TOM_TEST_PODMAN_RC=1 \
  "$PREFLIGHT" 2>&1 || true)
assert_contains "$human" "result: NOT READY (blocking: arch_route)" "human not-ready result"
assert_contains "$human" "Install the Arch tooling" "human arch tooling hint"
pass "missing Arch route fails with actionable install/start hints"

# Container route via podman satisfies arch_route even without host Arch tools.
code=0
out=$(run_world "$no_tools" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=1 TOM_TEST_COLIMA_RC=1 TOM_TEST_PODMAN_RC=0) || code=$?
assert_eq "$code" 0 "podman container route exit code"
validate_schema "$out" "podman container route fixture"
if ! jq -e '
  .ready == true and .checks.arch_route == "ok"
  and .checks.arch_tooling == "fail"
  and .container.ready == true and .container.backend == "podman"
  and .container.podman.ready == true
  and .blocking == []
' <<<"$out" >/dev/null; then
  fail "podman container route JSON fields"
fi
pass "a ready podman daemon satisfies the Arch container route"

# Native Arch tooling route works even without any container daemon.
code=0
out=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=1 TOM_TEST_COLIMA_RC=1 TOM_TEST_PODMAN_RC=1 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 0 "native arch route exit code"
if ! jq -e '
  .ready == true and .checks.arch_tooling == "ok" and .checks.arch_route == "ok"
  and .checks.container == "fail" and .container.backend == "none"
' <<<"$out" >/dev/null; then
  fail "native arch route should bypass container requirement"
fi
pass "native Arch tooling satisfies arch_route without a container daemon"

# Missing QEMU or accelerator fails virtualization with hints.
no_qemu="$TMP/no-qemu"
make_world "$no_qemu" no-qemu
code=0
out=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=0 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key 2>&1) || code=$?
# (above uses full world; HV=0 makes HVF unavailable)
assert_eq "$code" 1 "missing HVF exit code"
if ! jq -e '
  .ready == false and .checks.virtualization == "fail"
  and .virtualization.accelerator.available == false
  and .blocking == ["virtualization"]
  and (.hints | map(select(contains("Hypervisor.framework"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing HVF JSON fields"
fi
code=0
out=$(run_world "$no_qemu" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "missing qemu exit code"
if ! jq -e '
  .ready == false and .checks.virtualization == "fail"
  and .virtualization.qemu.aarch64.present == false
  and (.hints | map(select(contains("Install QEMU"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "missing qemu JSON fields"
fi
pass "missing QEMU binary or HVF accelerator fails virtualization with hints"

# Linux KVM path: present/accessible device passes, missing path fails.
mkdir -p "$TMP/kvm-root"
: >"$TMP/kvm-root/kvm"
chmod 600 "$TMP/kvm-root/kvm"
code=0
out=$(env -i PATH="$full/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_PREFLIGHT_CACHE_DIR="$cache_ok" TOM_PREFLIGHT_KVM_DEVICE="$TMP/kvm-root/kvm" \
  TOM_TEST_OS=Linux TOM_TEST_ARCH=x86_64 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key \
  "$PREFLIGHT" --json) || code=$?
assert_eq "$code" 0 "Linux KVM ready exit code"
if ! jq -e '
  .ready == true and .host.os == "Linux" and .host.arch == "x86_64"
  and .host.platform == "x86"
  and .virtualization.accelerator.kind == "kvm"
  and .virtualization.accelerator.available == true
  and (.virtualization.accelerator.detail | contains("kvm"))
  and .checks.virtualization == "ok"
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "Linux KVM ready fields"
fi
code=0
out=$(env -i PATH="$full/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_PREFLIGHT_CACHE_DIR="$cache_ok" TOM_PREFLIGHT_KVM_DEVICE="$TMP/kvm-root/missing" \
  TOM_TEST_OS=Linux TOM_TEST_ARCH=x86_64 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key \
  "$PREFLIGHT" --json) || code=$?
assert_eq "$code" 1 "Linux missing KVM exit code"
if ! jq -e '
  .ready == false and .virtualization.accelerator.kind == "kvm"
  and .virtualization.accelerator.available == false
  and .blocking == ["virtualization"]
  and (.hints | map(select(contains("KVM"))) | length) >= 1
' <<<"$out" >/dev/null; then
  fail "Linux missing KVM fields"
fi
pass "Linux KVM device probe reports available and missing cases"

# Disk space: low free fails; --min-free-gb overrides the threshold.
code=0
out=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=1048576 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "low disk exit code"
if ! jq -e '
  .ready == false and .disk.sufficient == false and .checks.disk == "fail"
  and .disk.available_kb == 1048576 and .blocking == ["disk"]
  and (.hints | map(select(contains("Free at least"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "low disk JSON fields"
fi
code=0
out=$(env -i PATH="$full/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_PREFLIGHT_CACHE_DIR="$cache_ok" TOM_TEST_FREE_KB=2097152 \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key \
  "$PREFLIGHT" --json --min-free-gb 1) || code=$?
assert_eq "$code" 0 "--min-free-gb override exit code"
if ! jq -e '.disk.minimum_kb == 1048576 and .disk.available_kb == 2097152 and .ready == true' \
  <<<"$out" >/dev/null; then
  fail "--min-free-gb override fields"
fi
pass "disk free-space threshold reports low space and honors --min-free-gb"

# Signing gpg missing blocks even when the container route satisfies Arch.
no_gpg="$TMP/no-gpg"
make_world "$no_gpg" no-gpg
code=0
out=$(run_world "$no_gpg" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=1 TOM_TEST_COLIMA_RC=1 TOM_TEST_PODMAN_RC=0) || code=$?
assert_eq "$code" 1 "missing gpg exit code"
if ! jq -e '
  .ready == false and .signing.ready == false and .checks.signing == "fail"
  and .checks.arch_route == "ok"
  and .arch_tooling.missing == ["gpg"]
  and .blocking == ["signing"]
  and (.hints | map(select(contains("gnupg/gpg"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing gpg JSON fields"
fi
# Missing signing key is a warning only, never a secret leak.
code=0
out=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0) || code=$?
assert_eq "$code" 0 "missing signing key warning exit code"
if ! jq -e '
  .ready == true and .signing.key_configured == false
  and .warnings == ["signing_key"] and .blocking == []
  and (.hints | map(select(contains("TOM_RELEASE_SIGN_KEY"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "missing signing key warning fields"
fi
pass "signing tool availability blocks and missing key stays an actionable warning"

# --- cached preview ISO checksum cases --------------------------------------
cache_missing="$TMP/cache-missing"
make_cache "$cache_missing" missing
code=0
out=$(run_world "$full" "$cache_missing" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 0 "missing preview ISO warning exit code"
validate_schema "$out" "missing preview ISO fixture"
if ! jq -e '
  .ready == true and .cache.preview_iso.status == "missing"
  and .cache.preview_iso.present == false
  and .checks.preview_iso == "warning"
  and .warnings == ["preview_iso"] and .blocking == []
  and (.hints | map(select(contains("tom-build-preview"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "missing preview ISO JSON fields"
fi

cache_no_sidecar="$TMP/cache-no-sidecar"
make_cache "$cache_no_sidecar" no-sidecar
code=0
out=$(run_world "$full" "$cache_no_sidecar" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "preview ISO missing sidecar exit code"
validate_schema "$out" "preview ISO missing sidecar fixture"
if ! jq -e '
  .ready == false and .cache.preview_iso.status == "missing-sidecar"
  and .cache.preview_iso.present == true and .cache.preview_iso.sidecar_present == false
  and .checks.preview_iso == "fail" and .blocking == ["preview_iso"]
  and (.hints | map(select(contains(".sha256 sidecar"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "missing preview sidecar JSON fields"
fi

cache_bad="$TMP/cache-bad"
make_cache "$cache_bad" bad
code=0
out=$(run_world "$full" "$cache_bad" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "preview ISO checksum mismatch exit code"
validate_schema "$out" "preview ISO checksum mismatch fixture"
if ! jq -e '
  .ready == false and .cache.preview_iso.status == "checksum-mismatch"
  and (.cache.preview_iso.expected_sha256 | length) == 64
  and (.cache.preview_iso.actual_sha256 | length) == 64
  and .cache.preview_iso.expected_sha256 != .cache.preview_iso.actual_sha256
  and .checks.preview_iso == "fail" and .blocking == ["preview_iso"]
  and (.hints | map(select(contains("does not match"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "checksum mismatch preview ISO JSON fields"
fi

cache_malformed="$TMP/cache-malformed"
make_cache "$cache_malformed" malformed
code=0
out=$(run_world "$full" "$cache_malformed" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "preview ISO malformed sidecar exit code"
if ! jq -e '
  .ready == false and .cache.preview_iso.status == "malformed-sidecar"
  and .cache.preview_iso.expected_sha256 == ""
  and .checks.preview_iso == "fail" and .blocking == ["preview_iso"]
  and (.hints | map(select(contains("64 lowercase hex"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "malformed preview sidecar JSON fields"
fi

no_hash="$TMP/no-hash"
make_world "$no_hash" no-hash
code=0
out=$(run_world "$no_hash" "$cache_ok" \
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "preview ISO hash tool missing exit code"
if ! jq -e '
  .ready == false and .cache.preview_iso.status == "unavailable"
  and .cache.preview_iso.present == true and .cache.preview_iso.expected_sha256 != ""
  and .cache.preview_iso.actual_sha256 == ""
  and .checks.preview_iso == "fail" and .blocking == ["preview_iso"]
  and (.hints | map(select(contains("SHA-256 tool"))) | length) == 1
' <<<"$out" >/dev/null; then
  fail "preview sidecar without hash tool JSON fields"
fi
pass "cached preview ISO reports missing/mismatch/malformed/unavailable checksum states"

# --- host detection failure --------------------------------------------------
code=0
out=$(run_world "$full" "$cache_ok" \
  TOM_TEST_OS= TOM_TEST_ARCH= TOM_TEST_HV=1 TOM_TEST_FREE_KB=20971520 \
  TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0 TOM_TEST_PODMAN_RC=0 \
  TOM_RELEASE_SIGN_KEY=fixture-key) || code=$?
assert_eq "$code" 1 "unknown host exit code"
validate_schema "$out" "unknown host fixture"
if ! jq -e '
  .ready == false and .host.ready == false and .checks.host == "fail"
  and .host.os == "unknown" and .host.arch == "unknown" and .host.platform == "unknown"
  and (.blocking | index("host")) != null
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "unknown host JSON fields"
fi
pass "unknown host/platform fails the host check"

printf '\nS0 host preflight checks passed.\n'
