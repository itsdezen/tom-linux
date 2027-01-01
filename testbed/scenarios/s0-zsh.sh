#!/bin/bash
# S0 (zsh) — what a new user's ~/.zshrc gives an interactive zsh: no errors, no
# questions, and the user's own lines last.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

if ! command -v zsh >/dev/null; then
  skip "zsh defaults" "zsh is not installed"
  exit 0
fi

TMP=$(cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/a b%é" "$TMP/bin" "$TMP/system"
cp "$PROJECT_ROOT/config/zsh/user.zshrc" "$TMP/home/.zshrc"
cp "$PROJECT_ROOT/config/zsh/user.zshenv" "$TMP/home/.zshenv"
printf '#!/bin/sh\n' >"$TMP/bin/nvim"
chmod +x "$TMP/bin/nvim"
ln -s "$(command -v zsh)" "$TMP/bin/zsh"
# A host PATH without starship, so the fallback prompt path stays testable.
for f in /usr/bin/*; do
  [[ ${f##*/} == starship ]] || ln -s "$f" "$TMP/system/${f##*/}"
done
# Keep the interactive shell hermetic: a pre-seeded zinit stub prevents the
# first-shell network clone and records zinit plugin requests without fetching.
mkdir -p "$TMP/home/.local/share/zinit/zinit.git"
cat >"$TMP/home/.local/share/zinit/zinit.git/zinit.zsh" <<'STUB'
zinit() { printf '%s\n' "$*" >>"$HOME/.zinit-calls"; }
STUB

zsh -n "$PROJECT_ROOT/config/zsh/zshrc"
zsh -n "$PROJECT_ROOT/config/zsh/user.zshrc"

# Run in an interactive zsh of a new user; errors are part of the output.
shell() { # <command>
  (cd "$TMP/home" && env -i HOME="$TMP/home" PATH="$TMP/bin:$TMP/system" TERM=xterm-256color TOM_PATH="$PROJECT_ROOT" \
    LC_ALL="${LOCALE:-C}" zsh -o no_global_rcs -ic "$1" 2>&1 </dev/null)
}
assert_eq "$(shell 'print ready')" "ready" "it starts without a word"
assert_eq "$(shell 'print $HISTFILE $SAVEHIST $EDITOR; [[ -o share_history && ! -o vi ]] && print shared')" \
  "$TMP/home/.zsh_history 50000 nvim
shared" "history and editor"
assert_eq "$(shell 'print -r -- "$LANG|$XDG_CONFIG_HOME|$XDG_DATA_HOME|$XDG_CACHE_HOME|$XDG_STATE_HOME"')" \
  "C.UTF-8|$TMP/home/.config|$TMP/home/.local/share|$TMP/home/.cache|$TMP/home/.local/state" \
  ".zshenv sets locale and XDG paths"
mkdir -p "$TMP/home/.config/zsh"
printf 'TOM_TEST_ENV_LOCAL=loaded\n' >"$TMP/home/.config/zsh/env.local"
chmod 600 "$TMP/home/.config/zsh/env.local"
assert_eq "$(shell 'print -r -- $TOM_TEST_ENV_LOCAL')" "loaded" ".zshenv loads the local environment file"
rm -f "$TMP/home/.config/zsh/env.local"

# zinit loads the expected plugin set from the shell defaults.
: >"$TMP/home/.zinit-calls"
shell 'print zinit-ready' >/dev/null
zinit_calls=$(cat "$TMP/home/.zinit-calls")
for plugin in git.plugin.zsh zsh-autosuggestions zsh-completions fast-syntax-highlighting; do
  assert_contains "$zinit_calls" "$plugin" "zinit loads $plugin"
done

# Generic aliases stay; personal/macOS shortcuts and AI tool aliases do not.
for alias_name in v t ta tl zrc reload; do
  assert_eq "$(shell "alias $alias_name >/dev/null 2>&1 && print present || print none")" "present" "alias $alias_name"
done
for alias_name in oc h dots dots-sync icloud dev; do
  assert_eq "$(shell "alias $alias_name >/dev/null 2>&1 && print present || print none")" "none" "no alias $alias_name"
done
[[ -n $(find "$TMP/home/.cache/zsh" -name 'zcompdump-*') ]] || fail "the completion cache is in ~/.cache"
[[ ! -e $TMP/home/.zcompdump ]] || fail "nothing extra in the home folder"
assert_contains "$(shell "bindkey '^[[A'")" "up-line-or-beginning-search" "Up searches the history"
assert_contains "$(shell "bindkey '^[[1;5D'")" "backward-word" "Ctrl+Left moves by words"
assert_contains "$(shell "bindkey '^[OF'")" "end-of-line" "every pair of a line counts"
assert_contains "$(shell "bindkey '^A'")" "beginning-of-line" "emacs keys, although the editor is a vi"
assert_contains "$(shell "bindkey '^[[3;3~'")" "kill-word" "Alt+Delete removes a word"
assert_contains "$(shell "bindkey '^U'")" "backward-kill-line" "Super+Backspace, sent as Ctrl+U, keeps what follows"
assert_eq "$(shell 'for hook in $precmd_functions; do $hook; done; false; print -P -- "$PROMPT"' | sed $'s/\x1b\\[[0-9;]*m//g')" \
  "~ % " "the prompt"
echo 'alias ll=mine; HISTSIZE=5' >>"$TMP/home/.zshrc"
assert_eq "$(shell 'alias ll; print $HISTSIZE')" $'ll=mine\n5' "the user's own lines win"

# Starship owns the prompt when installed; the plain fallback must not replace it.
mkdir -p "$TMP/starship-bin"
cat >"$TMP/starship-bin/starship" <<'SH'
#!/bin/sh
[[ ${1:-} == init ]] && printf "PROMPT='starship>'\n"
SH
chmod +x "$TMP/starship-bin/starship"
assert_eq "$(cd "$TMP/home" && env -i HOME="$TMP/home" PATH="$TMP/bin:$TMP/starship-bin:$TMP/system" TERM=xterm-256color TOM_PATH="$PROJECT_ROOT" \
  LC_ALL="${LOCALE:-C}" zsh -o no_global_rcs -ic 'print -r -- "$PROMPT"' 2>&1 </dev/null)" \
  "starship>" "starship prompt is not overridden"

# The folder is told to a terminal as an address.
if command -v python3 >/dev/null; then
  out=$(cd "$TMP/home" && env -i HOME="$TMP/home" PATH="$TMP/bin:$TMP/system" TERM=xterm TOM_PATH="$PROJECT_ROOT" \
    python3 - <<'PY'
import os, pty
data = b""
pid, fd = pty.fork()
if pid == 0:
    os.execvp("zsh", ["zsh", "-o", "no_global_rcs", "-ic", "cd 'a b%é' && _tom_terminal_folder"])
while True:
    try:
        chunk = os.read(fd, 1024)
    except OSError:
        break
    if not chunk:
        break
    data += chunk
os.waitpid(pid, 0)
print(data.split(b"\x1b]7;")[1].split(b"\x1b")[0].decode())
PY
  )
  assert_contains "$out" "/home/a%20b%25%C3%A9" "the folder for new windows"

  # Type into the line editor and print the line that results.
  cat >"$TMP/type.py" <<'PY'
import os, pty, re, select, sys, time
def run(keys):
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp("zsh", ["zsh", "-o", "no_global_rcs", "-i"])
    seen = b""
    def read(until):
        nonlocal seen
        end = time.time() + 20
        while until not in seen and time.time() < end:
            if select.select([fd], [], [], 0.2)[0]:
                seen += os.read(fd, 4096)
        return until in seen
    os.write(fd, b"_tom_out() { print -r -- $'\\n'\"<$BUFFER|$CURSOR>\"; BUFFER= }; zle -N _tom_out; bindkey '^O' _tom_out; print re''ady\n")
    assert read(b"\nready"), seen
    seen = seen.split(b"\nready")[1]
    # The line editor is listening.
    assert read(b"\x1b[?2004h"), seen
    seen = b""
    os.write(fd, b"one two-x three" + keys.encode().decode("unicode_escape").encode("utf-8") + b"\x0f")
    assert read(b">"), seen
    found = re.findall(rb"<([^<>|]*)\|(\d+)>", seen)
    os.write(fd, b"exit\n")
    time.sleep(0.05)
    os.close(fd)
    os.waitpid(pid, 0)
    return "%s|%s" % (found[-1][0].decode(), found[-1][1].decode())
print(run(sys.argv[1]))
PY
  edit() { # <keys>
    (cd "$TMP/home" && env -i HOME="$TMP/home" PATH="$TMP/bin:$TMP/system" TERM=xterm-256color TOM_PATH="$PROJECT_ROOT" LC_ALL=en_US.UTF-8 \
      /usr/bin/python3 "$TMP/type.py" "$1")
  }
  assert_eq "$(edit '')" "one two-x three|15" "typing"
  assert_eq "$(edit '\x1b[1;4D\x7f')" "one two-x |10" "Alt+Shift+Left and Backspace delete a word"
  assert_eq "$(edit '\x1b[1;4DX')" "one two-x X|11" "typing replaces the selection"
  assert_eq "$(edit '\x1b[1;4D\x1b[DX')" "one two-xX three|10" "an arrow lets go of it"
  assert_eq "$(edit '\x1b[1;4H\x1b[3~')" "|0" "to the start of the line"
  assert_eq "$(edit '\x1b[H\x1b[1;4F\x1b[1;2D\x7f')" "e|0" "back and forth is one selection"
  assert_eq "$(edit '\x1b[1;3D\x15')" "three|0" "Super+Backspace deletes to the start"
  assert_eq "$(edit '\x1b[H\x1b[3;3~')" " two-x three|0" "Alt+Delete deletes the next word"
fi
pass "zsh defaults"
