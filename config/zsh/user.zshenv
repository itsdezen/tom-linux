# ~/.zshenv — loaded first, in every shell context (interactive, non-interactive, scripts).
# Only variables that must be available in all contexts belong here.

# Keep the user's locale chosen in the installer; these are only fallbacks.
: "${LANG:=C.UTF-8}"
export LANG

# XDG Base Directories
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"

# Machine-local env vars (API keys, tokens) for CLI tools and scripts.
# Kept as a real file outside the shell defaults, mode 600.
[[ -f "${XDG_CONFIG_HOME}/zsh/env.local" ]] && source "${XDG_CONFIG_HOME}/zsh/env.local"
