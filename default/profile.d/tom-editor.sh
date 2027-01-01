# Read by login shells and the desktop session: Neovim is the editor for
# programs that ask for one (git, sudoedit, systemctl edit). A value that is
# already set stays; set another in ~/.profile, ~/.zprofile or ~/.zshrc.
if command -v nvim >/dev/null 2>&1; then
  export EDITOR="${EDITOR:-nvim}"
  export VISUAL="${VISUAL:-$EDITOR}"
fi
