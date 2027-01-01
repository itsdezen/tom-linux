#!/bin/bash
# S0 (bash env) — interactive bash defaults, env bootstrap references, PAM SSH
# PATH defaults and skel bashrc wiring, all with temp roots only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

for f in default/bash/envs default/bash/env-bootstrap config/i18n/plural.jq default/i18n/plural.jq; do
  assert_file "$PROJECT_ROOT/$f"
done
bash -n "$PROJECT_ROOT/default/bash/envs" "$PROJECT_ROOT/default/bash/env-bootstrap" ||
  fail "bash env files parse"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning "$PROJECT_ROOT/default/bash/envs" "$PROJECT_ROOT/default/bash/env-bootstrap"
fi
! grep -q "install/config/ssh-command-path.sh" "$PROJECT_ROOT/default/bash/env-bootstrap" ||
  fail "env-bootstrap has no stale foreign script reference"
! grep -q "Plural.js\|i18n-test.sh" "$PROJECT_ROOT/config/i18n/plural.jq" \
  "$PROJECT_ROOT/default/i18n/plural.jq" ||
  fail "plural rules have no stale missing-file references"
pass "bash env defaults exist, parse and stale references are fixed"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin"
for tool in nvim xdg-open bat; do
  printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/$tool"
done
chmod +x "$TMP/bin/"*
cat >"$TMP/home/.bashrc" <<RC1
# test user bashrc
. "$PROJECT_ROOT/default/bash/envs"
RC1
shell() { # <command>
  (cd "$TMP/home" && env -i HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" TERM=xterm-256color \
    TOM_PATH="$PROJECT_ROOT" bash -ic "$1" 2>/dev/null </dev/null)
}
out=$(shell 'printf "%s|%s|%s|%s|%s|%s\n" "$EDITOR" "$VISUAL" "$SUDO_EDITOR" "$BROWSER" "$BAT_THEME" "$MANPAGER"')
assert_eq "$out" "nvim|nvim|nvim|xdg-open|ansi|sh -c 'col -bx | bat -l man -p'" \
  "interactive bash gets Tom editor, browser and bat man defaults"
[[ -n $(shell 'printf "%s" "${LANG:-}"') ]] || fail "LANG is filled for non-login bash"
case "$(shell 'printf ":%s:" "$PATH"')" in
  *":$TMP/home/.local/bin:"*) ;;
  *) fail "HOME/.local/bin is on PATH" ;;
esac
[[ $(shell 'printf "%s" "${_TOM_ENV_BOOTSTRAPPED:-}"') == 1 ]] ||
  fail "env-bootstrap ran through the bash env chain"
# User values win and sourcing again does not duplicate PATH entries.
cat >"$TMP/home/.bashrc" <<RC2
export EDITOR=mine BROWSER=custom-browser
. "$PROJECT_ROOT/default/bash/envs"
. "$PROJECT_ROOT/default/bash/envs"
RC2
out=$(shell 'printf "%s|%s\n" "$EDITOR" "$BROWSER"')
assert_eq "$out" "mine|custom-browser" "a pre-set editor and browser stay"
count=$(shell 'printf "%s" "$PATH"' | tr ':' '\n' | grep -Fxc "$TMP/home/.local/bin")
[[ $count -le 1 ]] || fail "sourcing bash envs again does not duplicate ~/.local/bin"
pass "interactive bash envs provide defaults without overwriting user values"

PYTHONDONTWRITEBYTECODE=1 python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1]); tmp = Path(sys.argv[2])
sys.path.insert(0, str(root / "lib/tom"))
import root_build as r
for name in ("pam", "pam-existing", "skel"):
    (tmp / name).mkdir()
pam = tmp / "pam"
r.configure_pam_env_path(pam, 1700000000)
text = (pam / r.PAM_ENV_REL).read_text()
assert r.PAM_ENV_PATH in text
assert text.count(r.PAM_ENV_PATH) == 1
assert (pam / r.PAM_ENV_REL).stat().st_mode & 0o777 == 0o644
r.configure_pam_env_path(pam, 1700000001)
assert (pam / r.PAM_ENV_REL).read_text() == text
existing = tmp / "pam-existing"
(existing / "etc/security").mkdir(parents=True)
(existing / r.PAM_ENV_REL).write_text("# existing\nPATH DEFAULT=/custom/bin\n")
r.configure_pam_env_path(existing, 1700000000)
assert (existing / r.PAM_ENV_REL).read_text() == "# existing\nPATH DEFAULT=/custom/bin\n"
skel = tmp / "skel"
(skel / "etc/skel").mkdir(parents=True)
(skel / r.BASH_SKEL_REL).write_text("alias ls='ls --color=auto'\n")
r.configure_bash_defaults(skel, 1700000000)
text = (skel / r.BASH_SKEL_REL).read_text()
assert "alias ls='ls --color=auto'" in text and r.BASH_DEFAULTS_LINE in text
r.configure_bash_defaults(skel, 1700000001)
assert (skel / r.BASH_SKEL_REL).read_text() == text
missing = tmp / "missing-skel"
r.configure_bash_defaults(missing, 1700000000)
assert r.BASH_DEFAULTS_LINE in (missing / r.BASH_SKEL_REL).read_text()
print("ok - PAM PATH default and skel bashrc wiring are created once and preserve existing content")
PY
pass "PAM SSH PATH default and skel bash env wiring are idempotent"

echo
echo "S0 bash environment checks passed."
