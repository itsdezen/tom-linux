#!/bin/bash
# Build the Tom packages into OUT for a release repository.
# Runs in an Arch environment as a non-root user (makepkg refuses root).
# Usage: install/release/ci-build-repo.sh OUT_DIR
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
OUT=${1:-$ROOT/build/pkgs}
cd "$ROOT"
[[ $EUID -ne 0 ]] || { echo "ci-build-repo: run as a non-root user (makepkg refuses root)" >&2; exit 1; }
mkdir -p "$OUT"
SOURCE_TAR=${TOM_SOURCE_TAR:-}
cleanup=""
if [[ -z $SOURCE_TAR ]]; then
  SOURCE_TAR=$(mktemp "${TMPDIR:-/tmp}/tom-src.XXXXXX.tar.gz")
  cleanup=$SOURCE_TAR
  tar --exclude=.git --exclude=testbed/cache --exclude=testbed/runs \
    --exclude=build --exclude=.agents --transform='s#^\./#tom-linux-0.1.0dev/#' \
    -czf "$SOURCE_TAR" .
fi
trap '[[ -z $cleanup ]] || rm -f "$cleanup"' EXIT

packages=(
  tom linux-tom tom-boot tom-boot-secure tom-cursors tom-desktop
  tom-drivers-x86 tom-firmware-x86 tom-font-maple-mono tom-hw
  tom-kernel-x86 tom-keyring tom-oh-my-zsh tom-platform-x86
  tom-settings tom-splash
)
for pkg in "${packages[@]}"; do
  bin/tom-package-build --out "$OUT" --source-tar "$SOURCE_TAR" "$pkg"
done
echo "built ${#packages[@]} Tom packages into $OUT"
