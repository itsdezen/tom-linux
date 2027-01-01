#!/bin/bash
# S0 (preflight integration) — read-only --preflight for bin/tom-installer and
# bin/tom-iso-build reusing bin/tom-hw-preflight (no duplicated host probes):
# ready/missing-tool fixtures, human + JSON reports, installer config/profile
# validation, ISO input/profile validation, exit codes 0/1/2, min-free-gb
# passthrough, deterministic output, dry-run/plan parity and no writes.
# Hermetic: PATH-only fixture worlds, temp fixtures/config/cache/home; never
# calls real container daemons, QEMU, Arch tools, network or host paths.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
INSTALLER="$PROJECT_ROOT/bin/tom-installer"
ISO_BUILD="$PROJECT_ROOT/bin/tom-iso-build"
HW_SCHEMA="$PROJECT_ROOT/lib/tom/hw-preflight.schema.json"

for path in bin/tom-installer bin/tom-iso-build lib/tom/preflight.py \
  bin/tom-hw-preflight lib/tom/hw-preflight.sh lib/tom/hw-preflight.schema.json; do
  assert_file "$PROJECT_ROOT/$path"
done
[[ -x $INSTALLER && -x $ISO_BUILD ]] || fail "installer and ISO build must be executable"
python3 -B -c 'import py_compile, sys; py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)' \
  "$PROJECT_ROOT/lib/tom/preflight.py" "$TMP/preflight.pyc"

inst_help=$("$INSTALLER" --help)
assert_contains "$inst_help" "--preflight" "installer help"
assert_contains "$inst_help" "--json" "installer help"
assert_contains "$inst_help" "--min-free-gb" "installer help"
iso_help=$("$ISO_BUILD" --help)
assert_contains "$iso_help" "--preflight" "ISO build help"
assert_contains "$iso_help" "--json" "ISO build help"
assert_contains "$iso_help" "--min-free-gb" "ISO build help"
pass "installer and ISO build advertise read-only --preflight options"

HASH_FILE="$TMP/password.hash"
printf '%s\n' '$6$fixture$dummyhashvalue' >"$HASH_FILE"
printf 'plaintextsecret\n' >"$TMP/plain.hash"

# Fixture root/mirror for installer config and ISO input validation.
tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root" "$TMP/mirror" --user alice --full-name "Alice Example" \
  --password-hash-file "$HASH_FILE" >/dev/null
python3 - "$TMP/install-preflight.json" "$TMP/mirror" "$HASH_FILE" \
  "$ROOT_UUID" "$ESP_UUID" <<'PY'
import json, sys
path, mirror, hash_file, root_uuid, esp_uuid = sys.argv[1:]
cfg = {
    "format": 1,
    "platform": "aarch64",
    "image_profile": "desktop",
    "profile": "recommended",
    "modules": [],
    "boot": "systemd-boot",
    "encrypt": False,
    "disk": "/dev/vda",
    "mountpoint": "/mnt/tom",
    "root_staging": "/run/tom/root-image",
    "hostname": "tom",
    "user": "alice",
    "full_name": "Alice Example",
    "password_hash_file": hash_file,
    "timezone": "UTC",
    "locale": "en_US.UTF-8",
    "keymap": "us",
    "root_uuid": root_uuid,
    "esp_uuid": esp_uuid,
    "base_tar": None,
    "mirror": mirror,
    "packages_mode": "fixture",
    "luks": {"type": "luks2", "cipher": "aes-256-xts", "pbkdf": "argon2id"},
    "btrfs": {"compress": "zstd:3", "subvolumes": ["@", "@home", "@snapshots", "@log"]},
}
with open(path, "w", encoding="utf-8") as fh:
    json.dump(cfg, fh, indent=2)
PY
cat >"$TMP/bad-config.json" <<'JSON'
{"format": 1, "bogus_key": true}
JSON
pass "fixture mirror/root and installer preflight config are ready"

# --- fixture worlds ----------------------------------------------------------
REAL_JQ=$(command -v jq)
REAL_PYTHON=$(command -v python3)
REAL_DIRNAME=$(command -v dirname)
REAL_TR=$(command -v tr || true)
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

hash_of() {
  local line
  if [[ $HASH_NAME == shasum ]]; then
    IFS= read -r line < <(shasum -a 256 "$1")
  else
    IFS= read -r line < <(sha256sum "$1")
  fi
  printf '%s' "${line%% *}"
}

make_world() {
  local dir=$1
  shift
  local omit=" $* "
  mkdir -p "$dir/bin"
  if [[ $omit != *" no-jq "* ]]; then
    ln -s "$REAL_JQ" "$dir/bin/jq"
  fi
  ln -s "$HASH_TOOL" "$dir/bin/$HASH_NAME"
  ln -s "$REAL_PYTHON" "$dir/bin/python3"
  ln -s "$REAL_DIRNAME" "$dir/bin/dirname"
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
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/fixture 100000000 1 %s 10%% /\n' "${TOM_TEST_FREE_KB:-20971520}"
exit 0
SH

  add_version_tool "$dir/bin" qemu-system-aarch64 "QEMU emulator version 9.0.0"
  add_version_tool "$dir/bin" qemu-system-x86_64 "QEMU emulator version 9.0.0"

  write_stub "$dir/bin/docker" <<'SH'
#!/bin/bash
if [[ ${1:-} == "info" ]]; then
  exit "${TOM_TEST_DOCKER_RC:-1}"
fi
exit 1
SH
  write_stub "$dir/bin/colima" <<'SH'
#!/bin/bash
if [[ ${1:-} == "status" ]]; then
  exit "${TOM_TEST_COLIMA_RC:-1}"
fi
exit 1
SH
  write_stub "$dir/bin/podman" <<'SH'
#!/bin/bash
if [[ ${1:-} == "info" ]]; then
  exit "${TOM_TEST_PODMAN_RC:-1}"
fi
exit 1
SH
  add_version_tool "$dir/bin" gpg "gpg (GnuPG) 2.4.5"

  if [[ $omit != *" no-arch-tools "* ]]; then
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

mkdir -p "$TMP/home"
make_world "$TMP/ready"
make_world "$TMP/no-tools" no-arch-tools
make_world "$TMP/no-jq" no-jq
make_cache() {
  local dir=$1
  mkdir -p "$dir"
  local iso="$dir/tom-preview-aarch64.iso"
  printf 'fixture preview iso\n' >"$iso"
  printf '%s  tom-preview-aarch64.iso\n' "$(hash_of "$iso")" >"$iso.sha256"
}
make_cache "$TMP/cache-ok"

# Base fixture environment variables passed to env -i for each run.
READY_ENV=(
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1
  TOM_TEST_FREE_KB=20971520 TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0
  TOM_TEST_PODMAN_RC=0 TOM_RELEASE_SIGN_KEY=fixture-secret-key
)
NO_TOOLS_ENV=(
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1
  TOM_TEST_FREE_KB=20971520 TOM_TEST_DOCKER_RC=1 TOM_TEST_COLIMA_RC=1
  TOM_TEST_PODMAN_RC=1 TOM_RELEASE_SIGN_KEY=fixture-secret-key
)

run_world() {
  local world=$1 cache=$2
  shift 2
  env -i PATH="$world/bin" HOME="$TMP/home" LC_ALL=C \
    SOURCE_DATE_EPOCH=1700000000 TOM_PREFLIGHT_CACHE_DIR="$cache" "$@"
}

validate_host_schema() {
  local json=$1 label=$2 errors
  errors=$(jq '.host' <<<"$json" |
    jq -r --slurpfile schema "$HW_SCHEMA" -f "$PROJECT_ROOT/lib/tom/validate.jq")
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" >&2
    fail "$label: embedded host report does not match hw preflight schema"
  fi
  pass "$label: embedded host report matches hw preflight schema"
}

INSTALL_ARGS=(
  --platform aarch64 --profile recommended --no-encrypt
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root"
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID"
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice
)
ISO_ARGS=(
  --root "$TMP/root" --mirror "$TMP/mirror" --fixture
  --output "$TMP/iso-never" --iso "$TMP/never.iso"
)

# Snapshot the whole temp workspace before any preflight invocation so we can
# prove nothing was created or modified.
snapshot_tmp() {
  (cd "$TMP" && find . -print | LC_ALL=C sort)
}
before_snapshot=$(snapshot_tmp)

# --- ready installer preflight: JSON + human + determinism ------------------
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 0 "ready installer preflight exit code"
validate_host_schema "$out" "ready installer preflight"
if ! jq -e '
  .schema == 1 and .kind == "tom-installer-preflight"
  and .ready == true
  and .checks == {host: "ok", inputs: "ok"}
  and .blocking == [] and .warnings == []
  and .host.ready == true and .host.checks.arch_route == "ok"
  and .inputs.ready == true and .inputs.errors == []
  and .inputs.details.platform == "aarch64"
  and .inputs.details.arch == "aarch64"
  and .inputs.details.profile == "recommended"
  and .inputs.details.image_profile == "desktop"
  and .inputs.details.boot == "systemd-boot"
  and .inputs.details.encrypt == false
  and .inputs.details.packages_mode == "fixture"
  and .inputs.details.mirror == "'"$TMP"'/mirror"
  and .inputs.details.mirror_packages == 8
  and .inputs.details.mirror_signed == false
  and .inputs.details.disk == "/dev/vda"
  and .inputs.details.user == "alice"
  and .inputs.details.config_source == "defaults"
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ready installer preflight JSON fields"
fi
assert_not_contains "$out" "fixture-secret-key" "installer preflight JSON secrets"
pass "ready installer preflight reports host and config inputs ready"

code=0
out_again=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 0 "repeat installer preflight exit code"
assert_eq "$out_again" "$out" "installer preflight JSON deterministic"

human=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight "${INSTALL_ARGS[@]}")
assert_contains "$human" "Tom installer preflight" "installer human header"
assert_contains "$human" "host: READY" "installer human host"
assert_contains "$human" "host checks: host=ok" "installer human host checks"
assert_contains "$human" "inputs: OK" "installer human inputs"
assert_contains "$human" "profile=recommended" "installer human summary"
assert_contains "$human" "result: READY" "installer human result"
assert_not_contains "$human" "fixture-secret-key" "installer human secrets"
assert_eq "$human" "$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight "${INSTALL_ARGS[@]}")" "installer human deterministic"
pass "installer preflight human output matches JSON state and is deterministic"

# --- valid --config file + missing signing key warning ----------------------
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json --config "$TMP/install-preflight.json") || code=$?
assert_eq "$code" 0 "config-file installer preflight exit code"
if ! jq -e '
  .ready == true and .checks.inputs == "ok"
  and .inputs.details.config_source == "'"$TMP"'/install-preflight.json"
  and .inputs.details.profile == "recommended"
  and .inputs.details.packages_mode == "fixture"
  and .inputs.details.password_kind == "crypt-hash"
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "config-file installer preflight JSON fields"
fi
pass "installer --preflight validates a --config file without writing"

no_key_env=(
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1
  TOM_TEST_FREE_KB=20971520 TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0
  TOM_TEST_PODMAN_RC=0
)
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${no_key_env[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 0 "missing signing key warning exit code"
if ! jq -e '
  .ready == true and .checks.host == "ok" and .checks.inputs == "ok"
  and .warnings == ["signing_key"] and .blocking == []
  and (.hints | map(select(contains("TOM_RELEASE_SIGN_KEY"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing signing key warning JSON fields"
fi
human=$(run_world "$TMP/ready" "$TMP/cache-ok" "${no_key_env[@]}" \
  "$INSTALLER" --preflight "${INSTALL_ARGS[@]}")
assert_contains "$human" "warnings: signing_key" "signing key warning human"
pass "host warnings pass through installer preflight without blocking"

# --- missing host tooling: exit 1, host blocking, hints ---------------------
code=0
out=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 1 "missing tooling installer preflight exit code"
validate_host_schema "$out" "missing tooling installer preflight"
if ! jq -e '
  .ready == false
  and .checks == {host: "fail", inputs: "ok"}
  and .blocking == ["host"]
  and .host.ready == false and .host.checks.arch_route == "fail"
  and .host.blocking == ["arch_route"]
  and .inputs.ready == true and .inputs.errors == []
  and (.hints | map(select(contains("Arch tooling"))) | length) == 1
  and (.hints | map(select(contains("colima start"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing tooling installer preflight JSON fields"
fi
human=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$INSTALLER" --preflight "${INSTALL_ARGS[@]}" 2>&1 || true)
assert_contains "$human" "host: NOT READY (blocking: arch_route)" "missing tooling human host"
assert_contains "$human" "inputs: OK" "missing tooling human inputs"
assert_contains "$human" "result: NOT READY (blocking: host)" "missing tooling human result"
assert_contains "$human" "Install the Arch tooling" "missing tooling human hint"
pass "missing host tooling fails installer preflight with host blocking and hints"

# --- invalid installer config/profile inputs: exit 1, inputs blocking ------
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json --config "$TMP/bad-config.json") || code=$?
assert_eq "$code" 1 "bad config file installer preflight exit code"
if ! jq -e '
  .ready == false and .checks == {host: "ok", inputs: "fail"}
  and .blocking == ["inputs"]
  and .inputs.ready == false and (.inputs.errors | length) == 1
  and (.inputs.errors[0] | contains("unknown install config key"))
  and (.inputs.hints | length) == 1
  and (.inputs.hints[0] | contains("install-config.example.json"))
  and .inputs.details == {}
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "bad config file installer preflight JSON fields"
fi

bad_disk_args=()
for arg in "${INSTALL_ARGS[@]}"; do
  if [[ $arg == /dev/vda ]]; then
    bad_disk_args+=("bad disk")
  else
    bad_disk_args+=("$arg")
  fi
done
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json "${bad_disk_args[@]}") || code=$?
assert_eq "$code" 1 "invalid disk installer preflight exit code"
if ! jq -e '
  .ready == false and .checks.host == "ok" and .checks.inputs == "fail"
  and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("invalid target disk"))
  and (.inputs.hints | map(select(contains("--preflight"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "invalid disk installer preflight JSON fields"
fi
human=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight "${bad_disk_args[@]}" 2>&1 || true)
assert_contains "$human" "input error: invalid target disk" "invalid disk human error"
assert_contains "$human" "result: NOT READY (blocking: inputs)" "invalid disk human result"
assert_contains "$human" "Fix the installer configuration/profile validation error" "invalid disk human hint"
pass "invalid installer config fails preflight with actionable input errors"

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json --profile recommended --module demo --no-encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice) || code=$?
assert_eq "$code" 1 "invalid profile module selector exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("selects no modules"))
  and (.inputs.hints | map(select(contains("--profile"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "invalid profile module selector JSON fields"
fi

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json --platform aarch64 --profile recommended \
  --no-encrypt --disk /dev/vda --mountpoint "$TMP/mnt" \
  --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" \
  --mirror "$TMP/missing-mirror" --fixture --packages-mode fixture --user alice) || code=$?
assert_eq "$code" 1 "missing mirror installer preflight exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("offline mirror directory not found"))
  and (.inputs.hints | map(select(contains("offline mirror"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing mirror installer preflight JSON fields"
fi

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}" \
  --password-hash-file "$TMP/plain.hash") || code=$?
assert_eq "$code" 1 "plaintext password installer preflight exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("plaintext passwords are never accepted"))
  and (.inputs.hints | map(select(contains("crypt hash"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "plaintext password installer preflight JSON fields"
fi
assert_not_contains "$out" "plaintextsecret" "installer preflight plaintext secrecy"
pass "installer preflight rejects invalid profiles/mirror/password with hints"

# Both host and inputs failing -> blocking lists both.
code=0
out=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$INSTALLER" --preflight --json "${bad_disk_args[@]}") || code=$?
assert_eq "$code" 1 "host+inputs failure exit code"
if ! jq -e '
  .ready == false and .checks == {host: "fail", inputs: "fail"}
  and .blocking == ["host", "inputs"]
  and .host.blocking == ["arch_route"]
  and (.inputs.errors[0] | contains("invalid target disk"))
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "host+inputs failure JSON fields"
fi
human=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$INSTALLER" --preflight "${bad_disk_args[@]}" 2>&1 || true)
assert_contains "$human" "host: NOT READY (blocking: arch_route)" "host+inputs human host"
assert_contains "$human" "input error: invalid target disk" "host+inputs human input"
assert_contains "$human" "result: NOT READY (blocking: host, inputs)" "host+inputs human result"
pass "combined host and input failures report both blocking categories"

# --- disk threshold passthrough ---------------------------------------------
low_disk_env=(
  TOM_TEST_OS=Darwin TOM_TEST_ARCH=arm64 TOM_TEST_HV=1
  TOM_TEST_FREE_KB=2097152 TOM_TEST_DOCKER_RC=0 TOM_TEST_COLIMA_RC=0
  TOM_TEST_PODMAN_RC=0 TOM_RELEASE_SIGN_KEY=fixture-secret-key
)
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${low_disk_env[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 1 "default disk threshold exit code"
if ! jq -e '
  .ready == false and .host.blocking == ["disk"] and .blocking == ["host"]
  and (.hints | map(select(contains("Free at least"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "default disk threshold JSON fields"
fi
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${low_disk_env[@]}" \
  "$INSTALLER" --preflight --json --min-free-gb 1 "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 0 "--min-free-gb installer preflight exit code"
if ! jq -e '
  .ready == true and .checks == {host: "ok", inputs: "ok"}
  and .host.disk.minimum_kb == 1048576 and .host.disk.available_kb == 2097152
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "--min-free-gb installer preflight JSON fields"
fi
pass "installer --preflight passes --min-free-gb through to host preflight"

# --- exit code 2: usage and host preflight internal errors ------------------
code=0
out=$(run_world "$TMP/no-jq" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --json "${INSTALL_ARGS[@]}" 2>&1) || code=$?
assert_eq "$code" 2 "missing jq installer preflight exit code"
assert_contains "$out" "jq not found" "missing jq installer error"
assert_contains "$out" "tom-installer:" "missing jq installer prefix"

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$INSTALLER" --preflight --min-free-gb 0 "${INSTALL_ARGS[@]}" 2>&1) || code=$?
assert_eq "$code" 2 "invalid min-free-gb exit code"
assert_contains "$out" "invalid --min-free-gb: 0" "invalid min-free-gb error"

code=0
out=$("$INSTALLER" --json --plan 2>&1) || code=$?
assert_eq "$code" 2 "--json without --preflight exit code"
assert_contains "$out" "--json requires --preflight" "--json usage error"
code=0
out=$("$INSTALLER" --min-free-gb 1 --plan 2>&1) || code=$?
assert_eq "$code" 2 "--min-free-gb without --preflight exit code"
assert_contains "$out" "--min-free-gb requires --preflight" "--min-free-gb usage error"
code=0
out=$("$ISO_BUILD" --preflight --verify "$TMP" 2>&1) || code=$?
assert_eq "$code" 2 "ISO preflight+verify usage error exit code"
assert_contains "$out" "cannot be combined with --verify" "ISO preflight+verify usage error"
code=0
out=$("$ISO_BUILD" --preflight --dry-run 2>&1) || code=$?
assert_eq "$code" 2 "ISO preflight+dry-run usage error exit code"
assert_contains "$out" "cannot be combined with --dry-run" "ISO preflight+dry-run usage error"
pass "usage and host preflight internal errors exit 2 with clear messages"

# --- ISO build preflight: full inputs + profiles-only -----------------------
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json "${ISO_ARGS[@]}") || code=$?
assert_eq "$code" 0 "ready ISO preflight exit code"
validate_host_schema "$out" "ready ISO preflight"
if ! jq -e '
  .schema == 1 and .kind == "tom-arch-iso-preflight"
  and .ready == true
  and .checks == {host: "ok", inputs: "ok"}
  and .blocking == [] and .warnings == []
  and .inputs.ready == true and .inputs.errors == []
  and .inputs.details.mode == "full"
  and .inputs.details.platform == "aarch64"
  and .inputs.details.arch == "aarch64"
  and .inputs.details.boot == "systemd-boot"
  and .inputs.details.label == "TOM_ARCH"
  and .inputs.details.profiles == ["custom", "full", "recommended"]
  and .inputs.details.mirror_packages == 8
  and .inputs.details.mirror_signed == false
  and .inputs.details.fixture == true
  and .inputs.details.root_profile == "recommended"
  and .inputs.details.root_encrypted == false
  and .inputs.details.root == "'"$TMP"'/root"
  and .inputs.details.mirror == "'"$TMP"'/mirror"
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ready ISO preflight JSON fields"
fi
assert_not_contains "$out" "fixture-secret-key" "ISO preflight JSON secrets"
[[ ! -e $TMP/iso-never && ! -e $TMP/never.iso ]] ||
  fail "ISO preflight must not write output or ISO"

code=0
out_again=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json "${ISO_ARGS[@]}") || code=$?
assert_eq "$code" 0 "repeat ISO preflight exit code"
assert_eq "$out_again" "$out" "ISO preflight JSON deterministic"

human=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight "${ISO_ARGS[@]}")
assert_contains "$human" "Tom ISO build preflight" "ISO human header"
assert_contains "$human" "host: READY" "ISO human host"
assert_contains "$human" "inputs: OK" "ISO human inputs"
assert_contains "$human" "platform=aarch64" "ISO human summary"
assert_contains "$human" "result: READY" "ISO human result"
assert_not_contains "$human" "fixture-secret-key" "ISO human secrets"
pass "ISO preflight validates full inputs in JSON and human form without writing"

# Profiles/assets-only mode does not need root/mirror.
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json --platform aarch64 --boot systemd-boot) || code=$?
assert_eq "$code" 0 "profiles-only ISO preflight exit code"
if ! jq -e '
  .ready == true and .checks == {host: "ok", inputs: "ok"}
  and .inputs.details.mode == "profiles"
  and .inputs.details.platform == "aarch64"
  and .inputs.details.arch == "aarch64"
  and .inputs.details.boot == "systemd-boot"
  and .inputs.details.label == "TOM_ARCH"
  and .inputs.details.profiles == ["custom", "full", "recommended"]
  and .inputs.details.root == null and .inputs.details.mirror == null
  and .inputs.details.mirror_packages == null
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "profiles-only ISO preflight JSON fields"
fi
pass "ISO preflight profiles/assets-only mode reports profiles without inputs"

# ISO input validation errors.
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json --root "$TMP/root" --mirror "$TMP/mirror" \
  --fixture --platform x86) || code=$?
assert_eq "$code" 1 "ISO platform mismatch exit code"
if ! jq -e '
  .ready == false and .checks == {host: "ok", inputs: "fail"}
  and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("does not match root image platform"))
  and (.inputs.hints | map(select(contains("--platform"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ISO platform mismatch JSON fields"
fi

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json --root "$TMP/root" --mirror "$TMP/mirror" \
  --fixture --boot limine) || code=$?
assert_eq "$code" 1 "ISO boot mismatch exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("does not match root image boot backend"))
  and (.inputs.hints | map(select(contains("--boot"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ISO boot mismatch JSON fields"
fi

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json --root "$TMP/root") || code=$?
assert_eq "$code" 1 "ISO root without mirror exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("both --root DIR and --mirror DIR"))
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ISO root without mirror JSON fields"
fi

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json --root "$TMP/root" --mirror "$TMP/mirror") || code=$?
assert_eq "$code" 1 "ISO missing live payload exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("--efi-stub FILE is required"))
  and (.inputs.hints | map(select(contains("--fixture"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ISO missing live payload JSON fields"
fi

code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --json --label 'bad label!') || code=$?
assert_eq "$code" 1 "ISO invalid label exit code"
if ! jq -e '
  .ready == false and .blocking == ["inputs"]
  and (.inputs.errors[0] | contains("invalid ISO label"))
  and (.inputs.hints | map(select(contains("ISO label"))) | length) == 1
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ISO invalid label JSON fields"
fi
human=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$ISO_BUILD" --preflight --root "$TMP/root" --mirror "$TMP/mirror" \
  --fixture --platform x86 2>&1 || true)
assert_contains "$human" "input error: platform 'x86' does not match root image platform" \
  "ISO human input error"
assert_contains "$human" "result: NOT READY (blocking: inputs)" "ISO human input result"
pass "ISO preflight rejects platform/boot/payload/label/pair errors with hints"

# --- missing tools blocks preflight but not dry-run/plan --------------------
code=0
out=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$ISO_BUILD" --preflight --json "${ISO_ARGS[@]}") || code=$?
assert_eq "$code" 1 "missing tooling ISO preflight exit code"
if ! jq -e '
  .ready == false and .checks == {host: "fail", inputs: "ok"}
  and .blocking == ["host"]
  and .inputs.details.mode == "full"
  and .inputs.details.platform == "aarch64"
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "missing tooling ISO preflight JSON fields"
fi

code=0
dry=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/iso-never" --fixture --iso "$TMP/never.iso" --dry-run) || code=$?
assert_eq "$code" 0 "ISO dry-run under missing-tool host exit code"
assert_contains "$dry" "dry-run: Tom Arch ISO TOM_ARCH for aarch64 (aarch64)" "ISO dry-run header"
assert_contains "$dry" "root: $TMP/root (profile recommended, 8 packages, encrypted: no)" \
  "ISO dry-run root"
[[ ! -e $TMP/iso-never && ! -e $TMP/never.iso ]] ||
  fail "ISO dry-run must not write output or ISO"

code=0
plan=$(run_world "$TMP/no-tools" "$TMP/cache-ok" "${NO_TOOLS_ENV[@]}" \
  "$INSTALLER" --plan --config "$TMP/install-preflight.json") || code=$?
assert_eq "$code" 0 "installer plan under missing-tool host exit code"
if ! jq -e '
  .kind == "tom-install-plan" and .dry_run == true
  and .platform == "aarch64" and .arch == "aarch64"
  and .installer_profile.profile == "recommended"
  and .encrypted == false and .boot_backend == "systemd-boot"
' <<<"$plan" >/dev/null; then
  jq . <<<"$plan" >&2
  fail "installer plan fields unchanged under missing-tool host"
fi
[[ ! -e $TMP/mnt && ! -e $TMP/stage-root ]] ||
  fail "installer plan must not create mountpoint/staging"
pass "missing host tools gate --preflight but installer plan and ISO dry-run stay unchanged"

# --- no writes anywhere in the workspace ------------------------------------
after_snapshot=$(snapshot_tmp)
assert_eq "$after_snapshot" "$before_snapshot" "preflight workspace unchanged"
[[ ! -e $TMP/iso-never && ! -e $TMP/never.iso ]] ||
  fail "preflight/dry-run created output artifacts"
pass "preflight integration leaves workspace, fixtures, cache and home untouched"

# --- self-contained ISO bundle can run installer --preflight ----------------
"$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/iso-out" --fixture >/dev/null
iso="$TMP/iso-out/iso"
for rel in \
  tom/installer/bin/tom-hw-preflight tom/installer/bin/tom-hw-platform \
  tom/installer/lib/tom/preflight.py tom/installer/lib/tom/hw-preflight.sh; do
  assert_file "$iso/$rel"
done
code=0
out=$(run_world "$TMP/ready" "$TMP/cache-ok" "${READY_ENV[@]}" \
  "$iso/tom/installer/bin/tom-installer" --preflight --json "${INSTALL_ARGS[@]}") || code=$?
assert_eq "$code" 0 "ISO bundle installer preflight exit code"
validate_host_schema "$out" "ISO bundle installer preflight"
if ! jq -e '
  .kind == "tom-installer-preflight" and .ready == true
  and .checks == {host: "ok", inputs: "ok"}
  and .inputs.details.profile == "recommended"
' <<<"$out" >/dev/null; then
  jq . <<<"$out" >&2
  fail "ISO bundle installer preflight JSON fields"
fi
pass "self-contained ISO installer bundle runs --preflight with bundled host probe"

printf '\nS0 preflight integration checks passed.\n'
