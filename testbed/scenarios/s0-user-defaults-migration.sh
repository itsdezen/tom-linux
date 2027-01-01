#!/bin/bash
# S0 (user defaults migration) — the one-time migration shares Tom's default
# user files with an existing account and adds missing default packages without
# removing or changing unrelated installed packages or configs. Covers missing
# seeds, in-place replacement of an unmodified old tmux default, customized
# files, unavailable packages, idempotence, `tom migrate` recording and the
# absence of AI/herdr/git identity/secret seeds. Hermetic: temp homes, fake
# prefix/config root and a PATH pacman stub; no network or host mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

if [[ $(id -u) -eq 0 ]]; then
  skip "user defaults migration" "ownership assertions require a non-root user"
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

MIGRATION="$PROJECT_ROOT/packages/tom-desktop/migrations/2027010201-seed-user-defaults.sh"
OLD_TMUX="$PROJECT_ROOT/testbed/fixtures/old-user-defaults/tmux.conf"
assert_file "$MIGRATION"
assert_file "$OLD_TMUX"
[[ -x $MIGRATION ]] || fail "migration must be executable"
bash -n "$MIGRATION"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning "$MIGRATION"
fi
if grep -q 'tom-backup' "$MIGRATION"; then
  fail "migration must replace old defaults directly without a backup file"
fi
pass "migration script is executable, lint-clean and never creates backups"

mkdir -p "$TMP/bin" "$TMP/root/etc/tom" "$TMP/migrations" "$TMP/state" "$TMP/cli-home"
printf '{"platform":"x86"}\n' >"$TMP/root/etc/tom/install.json"
cp "$MIGRATION" "$TMP/migrations/${MIGRATION##*/}"
chmod 0755 "$TMP/migrations/${MIGRATION##*/}"

INSTALLED="$TMP/installed"
AVAILABLE="$TMP/available"
PACMAN_LOG="$TMP/pacman.log"
export MOCK_INSTALLED="$INSTALLED" MOCK_AVAILABLE="$AVAILABLE" MOCK_PACMAN_LOG="$PACMAN_LOG"
cat >"$TMP/bin/pacman" <<'SH'
#!/bin/bash
set -euo pipefail
printf '%s\n' "$*" >>"$MOCK_PACMAN_LOG"
case "${1:-}" in
  -Qq)
    cat "$MOCK_INSTALLED"
    ;;
  -Si)
    pkg=${3:-}
    grep -qxF -- "$pkg" "$MOCK_AVAILABLE"
    ;;
  -S)
    shift
    added=()
    while (($#)); do
      case "$1" in
        -- | -*) ;;
        *) added+=("$1") ;;
      esac
      shift
    done
    ((${#added[@]})) || exit 0
    printf '%s\n' "${added[@]}" >>"$MOCK_INSTALLED"
    ;;
  *) exit 1 ;;
esac
SH
chmod +x "$TMP/bin/pacman"

defaults=$("$PROJECT_ROOT/bin/tom-pkg-defaults" x86)
printf '%s\n' "$defaults" >"$TMP/defaults"
grep -vxF cloudflare-warp-bin "$TMP/defaults" >"$AVAILABLE"
missing_available=(mise docker tmux github-cli)
printf '%s\n' "$defaults" | grep -vxF \
  -e cloudflare-warp-bin -e mise -e docker -e tmux -e github-cli >"$INSTALLED"
printf 'user-app\nother-tool\n' >>"$INSTALLED"

snapshot() {
  python3 - "$1" <<'PY'
import hashlib, os, sys
root = sys.argv[1]
for dirpath, dirnames, filenames in os.walk(root):
    dirnames.sort()
    filenames.sort()
    for name in filenames:
        path = os.path.join(dirpath, name)
        rel = os.path.relpath(path, root)
        st = os.stat(path)
        digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
        print(f"{rel} {st.st_mode & 0o777:o} {st.st_mtime_ns} {digest}")
PY
}

# --- existing account: missing seeds, old default and custom files -----------
home="$TMP/home"
mkdir -p "$home/.config/nvim" "$home/.config/superfile" "$home/.config/btop" \
  "$home/.config/zsh" "$home/.config/opencode" "$home/.config/herdr" "$home/.claude"
cp "$OLD_TMUX" "$home/.tmux.conf"
printf '# my starship\n' >"$home/.config/starship.toml"
printf '# my btop\n' >"$home/.config/btop/btop.conf"
printf '# my nvim\n' >"$home/.config/nvim/init.lua"
printf '# my superfile\n' >"$home/.config/superfile/config.toml"
printf 'source ~/my-zshrc\n' >"$home/.zshrc"
printf 'TOM_SECRET=keep\n' >"$home/.config/zsh/env.local"
chmod 600 "$home/.config/zsh/env.local"
printf '{"mine":true}\n' >"$home/.config/opencode/cli.json"
printf 'herdr: mine\n' >"$home/.config/herdr/config.toml"
printf '{"user":{"name":"Ada"}}\n' >"$home/.gitconfig"
printf '{"claude":"mine"}\n' >"$home/.claude/settings.json"
printf 'keep\n' >"$home/.config/unrelated.conf"
printf '#!/bin/sh\n' >"$home/.local-tool"

migrate_env=(
  env -u TOM_TARGET_ROOT
  HOME="$TMP/cli-home"
  XDG_CONFIG_HOME="$TMP/cli-home/.config"
  XDG_STATE_HOME="$TMP/state"
  XDG_DATA_HOME="$TMP/cli-home/.local/share"
  TOM_UPDATE_MIGRATIONS_DIR="$TMP/migrations"
  TOM_MIGRATION_HOME="$home"
  TOM_MIGRATION_ROOT="$TMP/root"
  TOM_MIGRATION_PACMAN="$TMP/bin/pacman"
  PATH="$TMP/bin:$PATH"
)
run_migrate() {
  "${migrate_env[@]}" "$PROJECT_ROOT/bin/tom" migrate
}

out=$(run_migrate 2>"$TMP/run1.err")
assert_contains "$out" "2027010201-seed-user-defaults.sh" "tom migrate runs the seed migration"
assert_file "$TMP/state/tom/migrations.json"
assert_contains "$(cat "$TMP/state/tom/migrations.json")" "2027010201-seed-user-defaults.sh" \
  "migration is recorded once"
for rel in .zshenv .config/mise/config.toml .config/superfile/hotkeys.toml \
  .config/nvim/lua/config/lazy.lua .config/nvim/lua/plugins/example.lua; do
  case "$rel" in
    .zshenv) src=config/zsh/user.zshenv ;;
    .config/mise/config.toml) src=config/user-defaults/mise/config.toml ;;
    .config/superfile/hotkeys.toml) src=config/user-defaults/superfile/hotkeys.toml ;;
    .config/nvim/lua/config/lazy.lua) src=config/user-defaults/nvim/.config/nvim/lua/config/lazy.lua ;;
    .config/nvim/lua/plugins/example.lua) src=config/user-defaults/nvim/.config/nvim/lua/plugins/example.lua ;;
  esac
  cmp -s "$PROJECT_ROOT/$src" "$home/$rel" || fail "missing seed not installed: $rel"
  [[ $(stat -c '%a' "$home/$rel") == 644 ]] || fail "seed mode is 0644: $rel"
done
cmp -s "$PROJECT_ROOT/config/user-defaults/tmux.conf" "$home/.tmux.conf" ||
  fail "old unmodified tmux default must be replaced in place"
[[ ! -e $home/.tmux.conf.tom-backup ]] || fail "tmux replacement must not keep a backup"
[[ -z $(find "$home" -name '*.tom-backup' -print -quit) ]] || fail "no backup files anywhere"
if grep -qE '@plugin|tmux-plugins|tpm' "$home/.tmux.conf"; then
  fail "replaced tmux default must not load plugins"
fi
assert_eq "$(cat "$home/.config/starship.toml")" "# my starship" "custom starship preserved"
assert_eq "$(cat "$home/.config/btop/btop.conf")" "# my btop" "custom btop preserved"
assert_eq "$(cat "$home/.config/nvim/init.lua")" "# my nvim" "custom nvim init preserved"
assert_eq "$(cat "$home/.config/superfile/config.toml")" "# my superfile" "custom superfile preserved"
assert_eq "$(cat "$home/.zshrc")" "source ~/my-zshrc" "custom zshrc preserved"
assert_eq "$(cat "$home/.config/zsh/env.local")" "TOM_SECRET=keep" "local env file preserved"
assert_eq "$(stat -c '%a' "$home/.config/zsh/env.local")" "600" "local env mode preserved"
assert_eq "$(cat "$home/.config/opencode/cli.json")" '{"mine":true}' "unrelated opencode config untouched"
assert_eq "$(cat "$home/.config/herdr/config.toml")" "herdr: mine" "unrelated herdr config untouched"
assert_eq "$(cat "$home/.gitconfig")" '{"user":{"name":"Ada"}}' "user git identity untouched"
assert_eq "$(cat "$home/.claude/settings.json")" '{"claude":"mine"}' "unrelated claude config untouched"
assert_eq "$(cat "$home/.config/unrelated.conf")" "keep" "unrelated config untouched"
assert_eq "$(cat "$home/.local-tool")" '#!/bin/sh' "unrelated home file untouched"

s_line=$(grep '^-S ' "$PACMAN_LOG" || true)
[[ -n $s_line ]] || fail "migration installs missing default packages"
assert_contains "$s_line" "--needed --noconfirm --" "package install is additive"
for pkg in "${missing_available[@]}"; do
  assert_contains "$s_line" "$pkg" "missing default installed: $pkg"
done
assert_not_contains "$s_line" "cloudflare-warp-bin" "unavailable package is not requested"
assert_not_contains "$s_line" "user-app" "unrelated installed package untouched"
assert_not_contains "$s_line" "other-tool" "other installed package untouched"
if grep -q -- 'cloudflare-warp-bin' <<<"$s_line"; then
  fail "unavailable package must be skipped"
fi
if grep -Eq '^-R|^-Syu| -R| -Syu' "$PACMAN_LOG"; then
  fail "migration must never remove or upgrade packages"
fi
pass "missing seeds, old tmux default and additive package sync work without touching custom configs"

# --- idempotent second run directly through the script ------------------------
before=$(snapshot "$home")
: >"$PACMAN_LOG"
env -u TOM_TARGET_ROOT HOME="$TMP/cli-home" TOM_UPDATE_ROOT="$PROJECT_ROOT" \
  XDG_CONFIG_HOME="$TMP/cli-home/.config" XDG_STATE_HOME="$TMP/state" \
  XDG_DATA_HOME="$TMP/cli-home/.local/share" \
  TOM_MIGRATION_HOME="$home" TOM_MIGRATION_ROOT="$TMP/root" \
  TOM_MIGRATION_PACMAN="$TMP/bin/pacman" \
  PATH="$TMP/bin:$PATH" bash "$MIGRATION" >"$TMP/run2.out" 2>"$TMP/run2.err" || {
    cat "$TMP/run2.err" >&2
    fail "second migration run must succeed"
  }
after=$(snapshot "$home")
assert_eq "$after" "$before" "second run leaves every home file unchanged"
if grep -q '^-S ' "$PACMAN_LOG"; then
  fail "second run must not install packages again"
fi
assert_contains "$(cat "$TMP/run2.err")" "skipped: cloudflare-warp-bin" \
  "still-unavailable package stays skipped"
pass "migration is idempotent on a second direct run"

# --- empty account: exact default seed set, no AI/git/secret files ----------
empty="$TMP/empty-home"
mkdir -p "$empty"
cp "$TMP/defaults" "$INSTALLED"
: >"$PACMAN_LOG"
env -u TOM_TARGET_ROOT HOME="$TMP/cli-home" TOM_UPDATE_ROOT="$PROJECT_ROOT" \
  XDG_CONFIG_HOME="$TMP/cli-home/.config" XDG_STATE_HOME="$TMP/state" \
  XDG_DATA_HOME="$TMP/cli-home/.local/share" \
  TOM_MIGRATION_HOME="$empty" TOM_MIGRATION_ROOT="$TMP/root" \
  TOM_MIGRATION_PACMAN="$TMP/bin/pacman" \
  PATH="$TMP/bin:$PATH" bash "$MIGRATION" >"$TMP/run3.out" 2>"$TMP/run3.err" || {
    cat "$TMP/run3.err" >&2
    fail "empty-home migration must succeed"
  }
if grep -q '^-S ' "$PACMAN_LOG"; then
  fail "complete installation must not install packages"
fi
python3 - "$empty" "$PROJECT_ROOT" <<'PY'
import hashlib, os, sys
from pathlib import Path
home = Path(sys.argv[1])
root = Path(sys.argv[2])
expected = {
    ".zshenv": "config/zsh/user.zshenv",
    ".zshrc": "config/zsh/user.zshrc",
    ".config/starship.toml": "config/user-defaults/starship.toml",
    ".tmux.conf": "config/user-defaults/tmux.conf",
    ".config/btop/btop.conf": "config/user-defaults/btop.conf",
    ".config/superfile/config.toml": "config/user-defaults/superfile/config.toml",
    ".config/superfile/hotkeys.toml": "config/user-defaults/superfile/hotkeys.toml",
    ".config/nvim/init.lua": "config/user-defaults/nvim/.config/nvim/init.lua",
    ".config/nvim/lua/config/lazy.lua": "config/user-defaults/nvim/.config/nvim/lua/config/lazy.lua",
    ".config/nvim/lua/plugins/example.lua": "config/user-defaults/nvim/.config/nvim/lua/plugins/example.lua",
    ".config/mise/config.toml": "config/user-defaults/mise/config.toml",
}
actual = {
    p.relative_to(home).as_posix()
    for p in home.rglob("*") if p.is_file() or p.is_symlink()
}
assert actual == set(expected), f"seed set differs: {sorted(actual ^ set(expected))}"
for rel, source in expected.items():
    dest = home / rel
    assert not dest.is_symlink(), rel
    assert dest.stat().st_mode & 0o777 == 0o644, (rel, oct(dest.stat().st_mode))
    data = dest.read_bytes()
    assert data == (root / source).read_bytes(), rel
    text = data.decode("utf-8", "replace")
    for forbidden in ("ghp_", "github_pat_", "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "PRIVATE KEY"):
        assert forbidden not in text, (rel, forbidden)
for rel in (
    ".config/opencode", ".config/herdr", ".claude", ".config/git", ".gitconfig",
    ".ssh", ".config/zsh/env.local", ".tmux.conf.tom-backup",
):
    assert not (home / rel).exists(), rel
print("ok - empty home receives exactly the 11 Tom seed files and no AI/git/secret data")
PY
pass "empty-user seed set is exact and free of AI agents, git identity and secrets"

echo
echo "S0 user defaults migration checks passed."
