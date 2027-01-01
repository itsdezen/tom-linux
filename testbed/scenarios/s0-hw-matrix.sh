#!/bin/bash
# S0 (T6 hardware fixture matrix) — every platform/family and package-selection
# row in docs/architecture.md is mapped to platform/leaf fixture cases and
# checked against the real detector, tom-pkg-defaults, T7 closure and the
# platform profile meta recipes. Hermetic: reads repo files and temp dirs only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

for f in testbed/fixtures/hardware/matrix-cases.json \
  testbed/fixtures/hardware/platform-cases.json \
  testbed/fixtures/hardware/leaf-cases.json \
  testbed/lib/hw-fixture-runner.py; do
  assert_file "$PROJECT_ROOT/$f"
done

python3 -m json.tool "$PROJECT_ROOT/testbed/fixtures/hardware/matrix-cases.json" >/dev/null ||
  fail "matrix-cases.json is not valid JSON"
pass "T6 matrix fixture data parses"

if (( EUID == 0 )); then
  skip "T6 hardware matrix" "root ignores fixture roots; run fast as an unprivileged user"
else
  out=$(python3 "$PROJECT_ROOT/testbed/lib/hw-fixture-runner.py" matrix) ||
    fail "T6 matrix checks failed"
  printf '%s\n' "$out"
  assert_contains "$out" "6 platform rows" "T6 matrix platform row coverage"
  assert_contains "$out" "15 package-selection rows" "T6 matrix package-selection coverage"
  assert_contains "$out" "3 meta recipes" "T6 matrix meta recipe coverage"
  assert_contains "$out" "9 kernel/driver/firmware meta recipes" "T6 matrix KDF meta recipe coverage"
  assert_contains "$out" "141 total leaf cases" "T6 matrix leaf fixture count"
  pass "T6 matrix maps every documented platform/family and package-selection row to fixtures"
fi

echo
echo "S0 hardware T6 matrix checks passed."
