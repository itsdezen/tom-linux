#!/bin/bash
# S0 (ownership coverage + docs audit) — every shipped asset under shell/**,
# styles/**, themes/**, cursors/**, config/**, i18n/**, docs/**, bin/tom-* and
# lib/tom/* is owned exactly once by packages/install-files.sh or explicitly
# listed as dev/test-only in packages/dev-only.list; package recipes/installed
# files are consistent; future tom-settings path/edit/diff/refresh globs are
# placeholder-aware; README/AGENTS/docs links and anchors resolve; owned docs
# carry accurate completed-slice claims without overclaiming real evidence.
# Hermetic: repository reads plus temporary package/fixture directories only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for path in packages/install-files.sh packages/dev-only.list \
  testbed/lib/ownership_coverage.py bin/tom-package-render \
  README.md AGENTS.md docs/architecture.md docs/manual.md docs/development.md docs/status.md; do
  assert_file "$PROJECT_ROOT/$path"
done
[[ -x $PROJECT_ROOT/bin/tom-package-render ]] || fail "tom-package-render must be executable"
python3 -B -c 'import py_compile, sys; py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)' \
  "$PROJECT_ROOT/testbed/lib/ownership_coverage.py" "$TMP/ownership_coverage.pyc"

PYTHONDONTWRITEBYTECODE=1 python3 -B "$PROJECT_ROOT/testbed/lib/ownership_coverage.py" "$PROJECT_ROOT"

printf '\nS0 ownership coverage checks passed.\n'
