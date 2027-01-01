#!/bin/bash
# Package list composition and mockable package helper library.
#
# The default package set is composed from install/tom-base.packages, then
# tom-aarch64.packages on aarch64, then the platform family list. The
# tom-x86_64-only.packages list subtracts x86_64-only base packages on
# aarch64, and tom-boot-secure is left off Apple Silicon.

# shellcheck shell=bash

tom_pkg_lists_dir() {
  local repo=${TOM_REPO_ROOT:-${TOM_ROOT:-}}
  if (( EUID != 0 )) && [[ -n ${TOM_PKG_LISTS_DIR:-} ]]; then
    printf '%s' "${TOM_PKG_LISTS_DIR%/}"
  else
    printf '%s/install' "$repo"
  fi
}

# Strip full-line and trailing comments, trim whitespace, drop empty lines.
tom_pkg_names() {
  sed -e 's/[[:space:]]*#.*$//' -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' -e '/^[[:space:]]*$/d' "$@"
}

tom_pkg_normalize_platform() {
  case "$1" in
    apple-silicon) printf 'aarch64-apple' ;;
    generic-aarch64) printf 'aarch64' ;;
    generic) printf 'x86' ;;
    qualcomm) printf 'aarch64-qualcomm' ;;
    *) printf '%s' "$1" ;;
  esac
}

tom_pkg_known_platform() {
  case "$1" in
    x86 | aarch64 | aarch64-apple | aarch64-qualcomm | aarch64-n1x | aarch64-gb10) return 0 ;;
  esac
  return 1
}

# Print the composed default package set for a platform (one package per line,
# first occurrence in list order, duplicates removed).
tom_pkg_defaults_names() {
  local raw=${1:-} platform dir names skip_names
  local files=()

  platform=$(tom_pkg_normalize_platform "$raw")
  if ! tom_pkg_known_platform "$platform"; then
    echo "Error: unknown platform '$raw'" >&2
    return 1
  fi

  dir=$(tom_pkg_lists_dir)
  files+=("$dir/tom-base.packages")
  if [[ ! -f ${files[0]} ]]; then
    echo "Error: package list not found: ${files[0]}" >&2
    return 1
  fi
  if [[ $platform != "x86" ]]; then
    if [[ -f $dir/tom-aarch64.packages ]]; then
      files+=("$dir/tom-aarch64.packages")
    fi
    if [[ $platform != "aarch64" && -f $dir/tom-$platform.packages ]]; then
      files+=("$dir/tom-$platform.packages")
    fi
  fi

  names=$(tom_pkg_names "${files[@]}")
  if [[ $platform == "x86" ]]; then
    printf '%s\n' "$names" | awk 'length($0) && !seen[$0]++'
    return 0
  fi

  skip_names=""
  if [[ -f $dir/tom-x86_64-only.packages ]]; then
    skip_names=$(tom_pkg_names "$dir/tom-x86_64-only.packages")
  fi
  if [[ $platform == "aarch64-apple" ]]; then
    skip_names=$(printf '%s\n%s\n' "$skip_names" "tom-boot-secure" | sed '/^$/d')
  fi

  printf '%s\n' "$names" | TOM_PKG_SKIP=$skip_names awk '
    BEGIN {
      n = split(ENVIRON["TOM_PKG_SKIP"], skip_lines, "\n")
      for (i = 1; i <= n; i++) if (skip_lines[i] != "") skip[skip_lines[i]] = 1
    }
    length($0) && !skip[$0] && !seen[$0]++
  '
}

# Validate package tokens so they are safe to pass to package helpers and to
# use as mock payload directory names.
tom_pkg_valid_name() {
  [[ $1 =~ ^[a-z0-9][a-z0-9@._+-]*$ ]]
}

tom_pkg_validate_names() {
  local package
  for package in "$@"; do
    if ! tom_pkg_valid_name "$package"; then
      echo "Error: invalid package name: '$package'" >&2
      return 1
    fi
  done
}

# Configure and validate the backend, and keep mock state root-prefixed when
# TOM_TARGET_ROOT names a target root and the caller did not override state.
tom_pkg_init() {
  local backend=${TOM_PKG_BACKEND:-${TOM_PACKAGE_BACKEND:-mock}}

  case "$backend" in
    mock | pacman) export TOM_PACKAGE_BACKEND=$backend ;;
    *)
      echo "Error: unsupported package backend: '$backend' (use 'mock' or 'pacman')" >&2
      return 1
      ;;
  esac

  if [[ -n ${TOM_PKG_STATE_FILE:-} ]]; then
    export TOM_MOCK_PACKAGES_FILE=$TOM_PKG_STATE_FILE
  elif [[ -n ${TOM_TARGET_ROOT:-} && -z ${TOM_STATE_DIR:-} && ${TOM_MOCK_PACKAGES_FILE:-} == /etc/tom/mock-packages.txt ]]; then
    export TOM_MOCK_PACKAGES_FILE="${TOM_TARGET_ROOT%/}/etc/tom/mock-packages.txt"
  fi

  if [[ -n ${TOM_PKG_PAYLOADS_DIR:-} ]]; then
    export TOM_MOCK_PAYLOADS_DIR=$TOM_PKG_PAYLOADS_DIR
  elif [[ -n ${TOM_TARGET_ROOT:-} && -z ${TOM_STATE_DIR:-} && -z ${TOM_PKG_STATE_FILE:-} && ${TOM_MOCK_PAYLOADS_DIR:-} == /etc/tom/mock-payloads ]]; then
    export TOM_MOCK_PAYLOADS_DIR="${TOM_TARGET_ROOT%/}/etc/tom/mock-payloads"
  fi
  return 0
}
