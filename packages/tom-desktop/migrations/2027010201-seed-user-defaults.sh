#!/bin/bash
# Seed Tom's current default user configuration into an existing user's home
# and install default packages that were added after the system was installed.
# Safe to run repeatedly: missing files are added, known unmodified Tom
# defaults are replaced in place, customized files and unrelated packages or
# configs are left untouched, and package installation is additive only.
set -euo pipefail

prefix=${TOM_UPDATE_ROOT:-/usr/share/tom}
prefix=${prefix%/}

# The update pipeline may run as root through sudo; act on the desktop user's
# home in that case, unless a caller explicitly names the target home.
home=${TOM_MIGRATION_HOME:-}
if [[ -z $home ]] && (( EUID == 0 )) && [[ -n ${SUDO_USER:-} && ${SUDO_USER:-} != root ]]; then
  home=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6) || home=""
fi
if [[ -z $home ]]; then
  home=${HOME:-}
fi
[[ -n $home && $home == /* && $home != / ]] || exit 0
home=${home%/}

owner=""
if (( EUID == 0 )); then
  owner=$(stat -c '%u:%g' -- "$home" 2>/dev/null) || owner=""
fi

old_tmux_sha=1caa36afd0c6ca11abbd10f92bbe5d57376e3fc939a8216233f6b85b0bd6f7e0

sha_of() {
  sha256sum -- "$1" 2>/dev/null | awk '{print $1}'
}

fix_owner() {
  [[ -z $owner ]] || chown -- "$owner" "$1"
}

ensure_parent() {
  local dir=$1 parent missing=()
  parent=$dir
  while [[ ! -e $parent ]]; do
    missing=("$parent" "${missing[@]}")
    if [[ $parent == "$home" || $parent == / || -z $parent ]]; then
      break
    fi
    parent=${parent%/*}
    [[ -n $parent ]] || parent=/
  done
  mkdir -p -- "$dir"
  local path
  for path in "${missing[@]}"; do
    fix_owner "$path"
  done
}

install_if_missing_or_old() {
  local src=$1 old_sha=${3:-} dest=$home/$2 dir tmp current
  [[ -f $src ]] || return 0
  if [[ ! -e $dest ]]; then
    dir=$(dirname -- "$dest")
    ensure_parent "$dir"
    tmp=$(mktemp "$dir/.${dest##*/}.tom-new.XXXXXX")
    if cp -- "$src" "$tmp" && chmod 0644 "$tmp" && fix_owner "$tmp" && mv -f -- "$tmp" "$dest"; then
      return 0
    fi
    rm -f -- "$tmp"
    return 1
  fi
  [[ -f $dest && ! -L $dest ]] || return 0
  if cmp -s -- "$src" "$dest"; then
    return 0
  fi
  [[ -n $old_sha ]] || return 0
  current=$(sha_of "$dest")
  [[ $current == "$old_sha" ]] || return 0
  dir=$(dirname -- "$dest")
  tmp=$(mktemp "$dir/.${dest##*/}.tom-new.XXXXXX")
  if cp -- "$src" "$tmp" && chmod 0644 "$tmp" && fix_owner "$tmp" && mv -f -- "$tmp" "$dest"; then
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

seed_configs() {
  install_if_missing_or_old "$prefix/config/zsh/user.zshenv" ".zshenv"
  install_if_missing_or_old "$prefix/config/zsh/user.zshrc" ".zshrc" \
    7d6aa257f71d04a0f01f893a3305189828ec7dd33e01e7a96b58f9211b0aabfd
  install_if_missing_or_old "$prefix/config/user-defaults/starship.toml" \
    ".config/starship.toml" 886f8c24233c14d0ef5b3f25e2b7e205ac4ee7fdce6d5436ccb2214c6e418b71
  install_if_missing_or_old "$prefix/config/user-defaults/tmux.conf" \
    ".tmux.conf" "$old_tmux_sha"
  install_if_missing_or_old "$prefix/config/user-defaults/btop.conf" \
    ".config/btop/btop.conf" 4bd05ca7eae9dadaf8d429dac840524e04799c3199992290089b90357f383d37
  install_if_missing_or_old "$prefix/config/user-defaults/superfile/config.toml" \
    ".config/superfile/config.toml" eb61618df0a9440c4df3a95437d1c5c90581b067dcd722608355ce0802eb5fc0
  install_if_missing_or_old "$prefix/config/user-defaults/superfile/hotkeys.toml" \
    ".config/superfile/hotkeys.toml" d06773b17eb036193dcb43f4ca849641c53ffa150942be43032f8d682e605725
  install_if_missing_or_old "$prefix/config/user-defaults/nvim/.config/nvim/init.lua" \
    ".config/nvim/init.lua" 3b2d6e9976a515b7c8df08ed7c7f61a5751e9c08a6ff5579d621b87312c9e2c6
  install_if_missing_or_old "$prefix/config/user-defaults/nvim/.config/nvim/lua/config/lazy.lua" \
    ".config/nvim/lua/config/lazy.lua" 14653a615b10689aa91915f45c284d07d5e7cb6c5f21fdbbf82c7664b9db4eb0
  install_if_missing_or_old "$prefix/config/user-defaults/nvim/.config/nvim/lua/plugins/example.lua" \
    ".config/nvim/lua/plugins/example.lua" 63cab8b37a319da640b073b6d654b11952776eac8cb55d8a6ac00e5f171366ba
  install_if_missing_or_old "$prefix/config/user-defaults/mise/config.toml" \
    ".config/mise/config.toml"
}

sync_default_packages() {
  local pacman=${TOM_MIGRATION_PACMAN:-pacman}
  local lists=$prefix/bin/tom-pkg-defaults
  local install_json=${TOM_MIGRATION_ROOT:-}/etc/tom/install.json
  local platform="" defaults="" installed pkg missing=() available=()
  command -v "$pacman" >/dev/null 2>&1 || return 0
  [[ -x $lists ]] || return 0
  if [[ -r $install_json ]] && command -v jq >/dev/null 2>&1; then
    platform=$(jq -r '.platform // empty' "$install_json" 2>/dev/null || true)
  fi
  if [[ -z $platform ]]; then
    platform=$(uname -m)
  fi
  case "$platform" in
    x86_64 | amd64) platform=x86 ;;
    aarch64 | arm64) platform=aarch64 ;;
  esac
  defaults=$("$lists" "$platform" 2>/dev/null) || return 0
  installed=$("$pacman" -Qq 2>/dev/null) || return 0
  while IFS= read -r pkg; do
    [[ -n $pkg ]] || continue
    grep -qxF -- "$pkg" <<<"$installed" || missing+=("$pkg")
  done <<<"$defaults"
  (( ${#missing[@]} > 0 )) || return 0
  for pkg in "${missing[@]}"; do
    if "$pacman" -Si -- "$pkg" >/dev/null 2>&1; then
      available+=("$pkg")
    else
      echo "tom: default package not available in repositories, skipped: $pkg" >&2
    fi
  done
  (( ${#available[@]} > 0 )) || return 0
  "$pacman" -S --needed --noconfirm -- "${available[@]}"
}

seed_configs
sync_default_packages
