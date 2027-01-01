#!/bin/bash
# Package backends. The mock backend (default, and what tests use) records
# installed packages in a plain text file and materializes/removes optional
# package payload files in the root-prefixed target. The pacman backend
# (TOM_PACKAGE_BACKEND=pacman) calls the real pacman for installed queries,
# installs and removals; tests never invoke real pacman, they stub it in PATH.

# shellcheck shell=bash

# shellcheck source=online.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/online.sh"

tom_backend_pacman_available() {
  if ! command -v pacman >/dev/null 2>&1; then
    echo "Error: pacman backend requested but pacman was not found in PATH" >&2
    return 1
  fi
}

tom_backend_validate_packages() {
  local package
  for package in "$@"; do
    if [[ ! $package =~ ^[a-z0-9][a-z0-9@._+-]*$ ]]; then
      echo "Error: invalid package name: '$package'" >&2
      return 1
    fi
  done
}

tom_mock_payload_install() {
  local package=$1 payload file rel dest
  payload="$TOM_MOCK_PAYLOADS_DIR/$package"
  [[ -d $payload ]] || return 0
  while IFS= read -r file; do
    [[ -n $file ]] || continue
    rel=${file#"$payload"/}
    dest=$(tom_target_path "$rel")
    mkdir -p "$(dirname -- "$dest")" || return 1
    cp "$file" "$dest" || return 1
  done < <(find "$payload" -type f | LC_ALL=C sort)
}

tom_mock_payload_remove() {
  local package=$1 payload file rel dest dir root
  payload="$TOM_MOCK_PAYLOADS_DIR/$package"
  [[ -d $payload ]] || return 0
  root=${TOM_TARGET_ROOT%/}
  while IFS= read -r file; do
    [[ -n $file ]] || continue
    rel=${file#"$payload"/}
    dest=$(tom_target_path "$rel")
    if [[ -f $dest || -L $dest ]]; then
      rm -f "$dest" || return 1
    fi
    if [[ -n $root ]]; then
      dir=$(dirname -- "$dest")
      while [[ $dir == "$root"/* && $dir != "$root" ]]; do
        rmdir "$dir" 2>/dev/null || break
        dir=$(dirname -- "$dir")
      done
    fi
  done < <(find "$payload" -type f | LC_ALL=C sort)
}

# Pretending is for tests and other roots. A module or app command that works
# on this computer uses pacman and systemctl, unless a backend was chosen:
# otherwise it would record things that were never installed. With "change" it
# stops where such a change is not possible.
tom_backend_real_system() { # [change [<what> <command that asks for permission>]]
  [[ -z $TOM_TARGET_ROOT && $TOM_STATE_FILE == /etc/tom/modules.json ]] || return 0
  if [[ -n ${TOM_PACKAGE_BACKEND_DEFAULTED:-} ]]; then
    if command -v pacman >/dev/null 2>&1; then
      TOM_PACKAGE_BACKEND=pacman
    elif [[ ${1:-} == change ]]; then
      tom_die "this computer has no pacman, so ${2:-modules} cannot be changed"
    fi
  fi
  [[ $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  # shellcheck disable=SC2034
  [[ -z ${TOM_SERVICE_BACKEND_DEFAULTED:-} ]] || TOM_SERVICE_BACKEND=systemctl
  if [[ ${1:-} == change ]] && ((EUID != 0)); then
    tom_die "this needs an administrator: use sudo, or '${3:-tom modules}', which asks for permission"
  fi
}

tom_backend_installed() {
  case "$TOM_PACKAGE_BACKEND" in
    mock)
      if [[ -f $TOM_MOCK_PACKAGES_FILE ]]; then
        sed '/^$/d' "$TOM_MOCK_PACKAGES_FILE" | LC_ALL=C sort -u
      fi
      ;;
    pacman)
      tom_backend_pacman_available || return 1
      local installed
      if ! installed=$(pacman -Qq); then
        echo "Error: pacman failed to list installed packages" >&2
        return 1
      fi
      printf '%s\n' "$installed" | sed '/^$/d' | LC_ALL=C sort -u
      ;;
    *)
      tom_die "unsupported package backend: '$TOM_PACKAGE_BACKEND' (use 'mock' or 'pacman')"
      ;;
  esac
}

# Install packages that the package lists have.
tom_backend_install_listed() {
  local packages=$1 packages_list=() package
  tom_backend_pacman_available || return 1
  while IFS= read -r package; do
    [[ -n $package ]] || continue
    packages_list+=("$package")
  done <<<"$packages"
  (( ${#packages_list[@]} > 0 )) || return 0
  tom_backend_validate_packages "${packages_list[@]}" || return 1
  if ! pacman -S --needed --noconfirm "${packages_list[@]}"; then
    echo "Error: pacman failed to install: ${packages_list[*]}" >&2
    return 1
  fi
}

# Packages that were declared to come from the AUR (tom_aur_declare) are built,
# unless the package lists have them.
tom_backend_install() {
  local packages=$1 dir tmp package aur
  [[ -n $packages ]] || return 0
  case "$TOM_PACKAGE_BACKEND" in
    mock)
      while IFS= read -r package; do
        [[ -n $package ]] || continue
        tom_mock_payload_install "$package" || return 1
      done <<<"$packages"
      dir=$(dirname -- "$TOM_MOCK_PACKAGES_FILE")
      mkdir -p "$dir"
      tmp=$(mktemp "$dir/.mock-packages.XXXXXX")
      {
        if [[ -f $TOM_MOCK_PACKAGES_FILE ]]; then
          cat "$TOM_MOCK_PACKAGES_FILE"
        fi
        printf '%s\n' "$packages"
      } | sed '/^$/d' | LC_ALL=C sort -u >"$tmp"
      if ! mv "$tmp" "$TOM_MOCK_PACKAGES_FILE"; then
        rm -f "$tmp"
        return 1
      fi
      ;;
    pacman)
      aur=$(tom_aur_among "$packages")
      if [[ -n $aur ]]; then
        while IFS= read -r package; do
          tom_backend_validate_packages "$package" || return 1
        done <<<"$(sed '/^$/d' <<<"$packages")"
        tom_aur_install "$aur" "$(tom_lines_subtract "$packages" "$aur")"
      else
        tom_backend_install_listed "$packages"
      fi
      ;;
    *)
      tom_die "unsupported package backend: '$TOM_PACKAGE_BACKEND' (use 'mock' or 'pacman')"
      ;;
  esac
}

# With "unneeded" as $2, packages that others still need stay instead of making
# the removal fail.
tom_backend_remove() {
  local packages=$1 dir tmp installed package flags=-Rns
  [[ ${2:-} != unneeded ]] || flags=-Rnsu
  [[ -n $packages ]] || return 0
  case "$TOM_PACKAGE_BACKEND" in
    mock)
      [[ -f $TOM_MOCK_PACKAGES_FILE ]] || return 0
      while IFS= read -r package; do
        [[ -n $package ]] || continue
        tom_mock_payload_remove "$package" || return 1
      done <<<"$packages"
      dir=$(dirname -- "$TOM_MOCK_PACKAGES_FILE")
      tmp=$(mktemp "$dir/.mock-packages.XXXXXX")
      installed=$(tom_backend_installed)
      tom_lines_subtract "$installed" "$packages" >"$tmp"
      if ! mv "$tmp" "$TOM_MOCK_PACKAGES_FILE"; then
        rm -f "$tmp"
        return 1
      fi
      ;;
    pacman)
      local packages_list=() package
      tom_backend_pacman_available || return 1
      while IFS= read -r package; do
        [[ -n $package ]] || continue
        packages_list+=("$package")
      done <<<"$packages"
      (( ${#packages_list[@]} > 0 )) || return 0
      tom_backend_validate_packages "${packages_list[@]}" || return 1
      if ! pacman "$flags" --noconfirm "${packages_list[@]}"; then
        echo "Error: pacman failed to remove: ${packages_list[*]}" >&2
        return 1
      fi
      ;;
    *)
      tom_die "unsupported package backend: '$TOM_PACKAGE_BACKEND' (use 'mock' or 'pacman')"
      ;;
  esac
}

# What removing the packages in $1 would take away: those of them that no other
# package needs, and dependencies that only they needed. Changes nothing.
tom_backend_leaving() {
  local names=() package output
  while IFS= read -r package; do [[ -z $package ]] || names+=("$package"); done <<<"$1"
  ((${#names[@]})) || return 0
  if [[ $TOM_PACKAGE_BACKEND != pacman ]]; then
    printf '%s\n' "${names[@]}"
    return
  fi
  tom_backend_validate_packages "${names[@]}" || return 1
  output=$(LC_ALL=C pacman -Rsup --print-format %n "${names[@]}") || return 1
  # It also says so here when there is nothing to do.
  { grep -E '^[a-z0-9][a-z0-9@._+-]*$' <<<"$output" || true; } | LC_ALL=C sort -u
}

# The installed packages that need package $1.
tom_backend_needed_by() {
  [[ $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  LC_ALL=C pacman -Qi "$1" 2>/dev/null | awk '
    /^[^ ]/ { here = /^Required By/; if (here) sub(/^[^:]*: */, "") }
    here { for (i = 1; i <= NF; i++) if ($0 != "None") print $i }' | LC_ALL=C sort -u
}

# The installed packages that are there only for others.
tom_backend_dependencies() {
  [[ $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  # It fails if there are none.
  { pacman -Qdq 2>/dev/null || true; } | LC_ALL=C sort -u
}

# Note that the packages in $2 are there for others ("asdeps") or because
# someone chose them ("asexplicit").
tom_backend_mark() {
  local names=() package
  while IFS= read -r package; do [[ -z $package ]] || names+=("$package"); done <<<"$2"
  ((${#names[@]})) && [[ $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  pacman -D "--$1" "${names[@]}" >/dev/null
}

# The installed package that systemd unit $1 comes from, or nothing.
tom_backend_unit_owner() {
  [[ $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  pacman -Qqo "/usr/lib/systemd/system/$1" 2>/dev/null || true
}
