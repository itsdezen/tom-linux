#!/bin/bash
# S0 (hardware candidates) — candidate package list contract and leaf dry-run.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

general="$PROJECT_ROOT/install/tom-hardware-candidates.packages"
x86_64="$PROJECT_ROOT/install/tom-hardware-candidates-x86_64.packages"
aarch64="$PROJECT_ROOT/install/tom-hardware-candidates-aarch64.packages"
assert_file "$general"
assert_file "$x86_64"
assert_file "$aarch64"

for leaf in install/hardware/lib.sh install/hardware/vulkan.sh install/hardware/nvidia.sh \
  install/hardware/low-memory.sh install/hardware/speaker-tuning.sh \
  install/hardware/intel/video-acceleration.sh install/hardware/all.sh; do
  assert_file "$PROJECT_ROOT/$leaf"
done

package_names() {
  sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' "$1"
}

validate_list() {
  local file=$1 name=$2 line
  local invalid=0
  while IFS= read -r line; do
    if [[ ! $line =~ ^[a-z0-9][a-z0-9@._+-]*$ ]]; then
      printf 'invalid package line in %s: %q\n' "$name" "$line" >&2
      invalid=1
    fi
  done < <(package_names "$file")
  (( invalid == 0 )) || fail "$name package list syntax"
  local dups
  dups=$(package_names "$file" | LC_ALL=C sort | uniq -d)
  [[ -z $dups ]] || fail "$name has duplicate entries: $dups"
  pass "$name package list syntax and uniqueness"
}

validate_list "$general" "hardware candidates"
validate_list "$x86_64" "x86_64 hardware candidates"
validate_list "$aarch64" "aarch64 hardware candidates"

for pair in "$general:$x86_64" "$general:$aarch64" "$x86_64:$aarch64"; do
  left=${pair%%:*}
  right=${pair#*:}
  overlap=$(LC_ALL=C comm -12 <(package_names "$left" | LC_ALL=C sort) <(package_names "$right" | LC_ALL=C sort))
  [[ -z $overlap ]] || fail "$(basename "$left") and $(basename "$right") overlap: $overlap"
done
pass "general, x86_64 and aarch64 candidate lists do not overlap"

# Hardware candidates are never part of a core/base package list. Core lists
# are validated in s0-pkg-lists too; this guard checks them here as well.
core_lists=()
[[ -f $PROJECT_ROOT/install/tom-base.packages ]] && core_lists+=("$PROJECT_ROOT/install/tom-base.packages")
shopt -s nullglob
for core in "$PROJECT_ROOT"/install/tom-core*.packages; do
  core_lists+=("$core")
done
shopt -u nullglob
if (( ${#core_lists[@]} > 0 )); then
  for core in "${core_lists[@]}"; do
    bad=$(LC_ALL=C comm -12 <(package_names "$core" | LC_ALL=C sort) \
      <({ package_names "$general"; package_names "$x86_64"; package_names "$aarch64"; } | LC_ALL=C sort) | LC_ALL=C sort -u)
    [[ -z $bad ]] || fail "$(basename "$core") contains hardware candidates: $bad"
  done
  pass "hardware candidates are absent from core package lists"
else
  pass "no core package lists found; candidate lists are separate files"
fi

# Every package the ported first-slice leaves can install is carried offline.
all_candidates=$(package_names "$general"; package_names "$x86_64"; package_names "$aarch64")
for pkg in vulkan-intel vulkan-radeon vulkan-asahi vulkan-freedreno vulkan-panfrost \
  intel-media-driver libvpl vpl-gpu-rt libva-intel-driver \
  linux-tom-nvidia-open nvidia-utils libva-nvidia-driver nvidia-container-toolkit \
  nvidia-580xx-dkms nvidia-580xx-utils linux-tom-nvidia-580xx \
  linux-tom-eevdf-nvidia-580xx linux-tom-muqss-nvidia-580xx \
  lsp-plugins-lv2; do
  grep -qxF -- "$pkg" <<<"$all_candidates" || fail "candidate lists missing first-slice package: $pkg"
done
pass "first-slice leaf packages are present in the candidate lists"

# Network drivers: Broadcom wl DKMS and linux-headers stay in the x86_64-only
# carrier and never leak into the general or aarch64 lists.
grep -qxF -- "broadcom-wl-dkms" <<<"$(package_names "$x86_64")" ||
  fail "x86_64 candidate list missing broadcom-wl-dkms"
grep -qxF -- "linux-headers" <<<"$(package_names "$x86_64")" ||
  fail "x86_64 candidate list missing linux-headers"
for pkg in broadcom-wl-dkms linux-headers; do
  if grep -qxF -- "$pkg" <<<"$(package_names "$general")" ||
    grep -qxF -- "$pkg" <<<"$(package_names "$aarch64")"; then
    fail "$pkg must stay in the x86_64 candidate list only"
  fi
done
grep -qxF -- "linux-firmware-marvell" <<<"$(package_names "$general")" ||
  fail "general candidate list missing linux-firmware-marvell"
pass "network driver candidates are architecture-restricted and offline"

# Leaf dry run: mock tom-pkg-add / tom-pkg-present, fixture roots, target root
# under temp; nothing is installed and no host path is written.
if (( EUID == 0 )); then
  skip "hardware leaves dry-run matrix" "root ignores fixture roots; run fast as an unprivileged user"
else
  if ! leaves_out=$(python3 "$PROJECT_ROOT/testbed/lib/hw-fixture-runner.py" leaves); then
    printf '%s\n' "$leaves_out" >&2
    fail "hardware leaves dry-run cases"
  fi
  printf '%s\n' "$leaves_out"
  pass "hardware leaves dry-run with mock package helper"
fi

echo
echo "S0 hardware candidate and leaf checks passed."
