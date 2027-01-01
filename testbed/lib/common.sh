#!/bin/bash
# Shared helpers for Tom testbed scenarios.

set -euo pipefail

TESTBED_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
PROJECT_ROOT=$(cd -- "$TESTBED_DIR/.." && pwd)

pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s\n' "$1" >&2; exit 1; }
skip() { printf 'ok - %s # SKIP %s\n' "$1" "${2:-}"; }

assert_file() {
  local path=$1
  [[ -f $path ]] || fail "expected file: $path"
  pass "file exists: ${path#"$PROJECT_ROOT"/}"
}

assert_dir() {
  local path=$1
  [[ -d $path ]] || fail "expected directory: $path"
  pass "directory exists: ${path#"$PROJECT_ROOT"/}"
}

assert_contains() {
  local haystack=$1 needle=$2 label=${3:-output}
  grep -qF -- "$needle" <<<"$haystack" || fail "$label does not contain: $needle"
  pass "$label contains: $needle"
}

assert_not_contains() {
  local haystack=$1 needle=$2 label=${3:-output}
  if grep -qF -- "$needle" <<<"$haystack"; then
    fail "$label unexpectedly contains: $needle"
  fi
  pass "$label does not contain: $needle"
}

assert_eq() {
  local actual=$1 expected=$2 label=${3:-value}
  if [[ $actual != "$expected" ]]; then
    printf 'expected %s:\n--- expected ---\n%s\n--- actual ---\n%s\n' "$label" "$expected" "$actual" >&2
    fail "$label mismatch"
  fi
  pass "$label matches"
}

assert_cmd_fails() {
  local label=$1
  shift
  if "$@" >/dev/null 2>&1; then
    fail "$label (command unexpectedly succeeded: $*)"
  fi
  pass "$label"
}
