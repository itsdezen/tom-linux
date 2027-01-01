#!/bin/bash
# S0 (fish) — what a new user who chose fish gets: a start without errors or
# words, Tom's defaults, and the user's own lines last.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.config/fish" "$TMP/bin"
python3 -B - "$PROJECT_ROOT" >"$TMP/home/.config/fish/config.fish" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import choices
table = choices.load(Path(sys.argv[1]))
chosen = {**choices.defaults(table), "shell": "fish", "tools": [item["id"] for item in table["tools"]["options"]]}
lines = choices.shell_lines(table, chosen)
text = choices.shell_rc(choices.FISH_RC, lines)
assert len(lines) == 3 and choices.shell_rc(text, lines) == text and choices.shell_rc(text, []).strip() == choices.FISH_RC.strip()
print(text, end="")
PY
pass "the file of a new user has the chosen tools once"

if ! command -v fish >/dev/null; then
  skip "fish defaults" "fish is not installed"
  exit 0
fi
printf '#!/bin/sh\n' >"$TMP/bin/nvim"
chmod +x "$TMP/bin/nvim"
fish --no-execute "$PROJECT_ROOT/config/fish/config.fish" "$TMP/home/.config/fish/config.fish"
shell() { # <command>
  (cd "$TMP/home" && env -i HOME="$TMP/home" PATH="$TMP/bin:$(dirname "$(command -v fish)"):/usr/bin:/bin" \
    TERM=xterm-256color TOM_PATH="$PROJECT_ROOT" LC_ALL=C fish -ic "$1" 2>&1 </dev/null)
}
assert_eq "$(shell 'echo ready')" "ready" "it starts without a word, also without the tools"
assert_eq "$(shell 'echo $EDITOR $VISUAL')" "nvim nvim" "editor"
assert_contains "$(shell 'bind ctrl-alt-l')" "_tom_clear_all" "Super+K clears what scrolled away too"
assert_contains "$(shell 'bind ctrl-u')" "backward-kill-line" "Super+Backspace keeps what follows"
printf 'set -gx EDITOR mine\n' >>"$TMP/home/.config/fish/config.fish"
assert_eq "$(shell 'echo $EDITOR')" "mine" "the user's own lines win"
pass "fish starts with Tom's defaults"
