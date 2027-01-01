#!/bin/bash
# How far the welcome has come: one small file that the shell reads and these
# commands write. Without it, the welcome opens at the next login.

# shellcheck shell=bash

TOM_WELCOME_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=common.sh
source "$TOM_WELCOME_LIB/common.sh"
# shellcheck source=theme-files.sh
source "$TOM_WELCOME_LIB/theme-files.sh"
# shellcheck source=backend.sh
source "$TOM_WELCOME_LIB/backend.sh"

# started: open, or interrupted; opens again at the next login
# closed:  left before the end; the menu still offers it
# done:    finished or dismissed
TOM_WELCOME_STATES="started closed done"

# The first-online guard of the seeded template tools. `pending` is the
# absence of the file; once offered, the guard does not open Welcome by itself
# again unless the user installs or declines the step.
TOM_WELCOME_TOOLS_STATES="pending offered dismissed installed complete"
TOM_WELCOME_TEMPLATE_REL="config/tom/template-packages.json"

tom_welcome_init() {
  tom_user_paths_init
  # shellcheck disable=SC2034 # also used by the commands
  TOM_WELCOME_FILE=$TOM_STATE_HOME/tom/welcome.json
  # shellcheck disable=SC2034
  TOM_WELCOME_TOOLS_FILE=$TOM_STATE_HOME/tom/welcome-tools.json
  TOM_WELCOME_TEMPLATE_FILE=${TOM_WELCOME_TEMPLATE_FILE:-$TOM_ROOT/$TOM_WELCOME_TEMPLATE_REL}
}

# tom_welcome_record <state> [<step>]
tom_welcome_record() {
  local state=$1 step=${2:-} content
  tom_lines_contains "${TOM_WELCOME_STATES// /$'\n'}" "$state" ||
    { echo "tom: unknown state: $state (use ${TOM_WELCOME_STATES// /, })" >&2; return 1; }
  [[ $step =~ ^[a-z-]{0,32}$ ]] || { echo "tom: not a step: $step" >&2; return 1; }
  content=$(mktemp) || return 1
  if jq -n --arg state "$state" --arg step "$step" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{state: $state} + (if $step == "" then {} else {step: $step} end) + {changed_at: $at}' >"$content" &&
    tom_write_atomic "$TOM_WELCOME_FILE" "$content"; then
    rm -f -- "$content"
    return 0
  fi
  rm -f -- "$content"
  echo "tom: could not write $TOM_WELCOME_FILE" >&2
  return 1
}

# --- template tools -----------------------------------------------------------

tom_welcome_arch() {
  local arch=${TOM_WELCOME_ARCH:-$(uname -m)}
  case "$arch" in
    x86_64 | amd64) printf 'x86_64' ;;
    aarch64 | arm64) printf 'aarch64' ;;
    *) printf '%s' "$arch" ;;
  esac
}

tom_welcome_template_file() {
  local file=${TOM_WELCOME_TEMPLATE_FILE:-${TOM_ROOT:-}/$TOM_WELCOME_TEMPLATE_REL}
  [[ -f $file ]] || { echo "tom: template package list not found: $file" >&2; return 1; }
  jq -e 'type == "object" and .version == 1 and (.packages | type) == "array" and
    ([.packages[].package] | length == (unique | length)) and
    all(.packages[]; (.package | type) == "string" and (.package | test("^[a-z0-9][a-z0-9@._+-]*$")))' \
    "$file" >/dev/null 2>&1 ||
    { echo "tom: invalid template package list: $file" >&2; return 1; }
  printf '%s' "$file"
}

# JSON array of the template entries that apply to this architecture.
tom_welcome_template_entries() {
  local file arch
  file=$(tom_welcome_template_file) || return 1
  arch=$(tom_welcome_arch)
  jq -c --arg arch "$arch" '
    [.packages[] | select((.architectures == null) or (.architectures | index($arch)))
      | {id: (.id // .package), package, configs: (.configs // [])}]' "$file"
}

tom_welcome_template_packages() {
  local file arch
  file=$(tom_welcome_template_file) || return 1
  arch=$(tom_welcome_arch)
  jq -r --arg arch "$arch" '
    .packages[] | select((.architectures == null) or (.architectures | index($arch)))
    | .package' "$file"
}

tom_welcome_tools_state() {
  local state
  if [[ ! -f $TOM_WELCOME_TOOLS_FILE ]]; then
    printf 'pending'
    return 0
  fi
  state=$(jq -r '.state // ""' "$TOM_WELCOME_TOOLS_FILE" 2>/dev/null) || state=""
  if [[ -n $state ]] && tom_lines_contains "${TOM_WELCOME_TOOLS_STATES// /$'\n'}" "$state"; then
    printf '%s' "$state"
  else
    # A damaged record must not open Welcome at every login.
    printf 'complete'
  fi
}

tom_welcome_tools_record() {
  local state=$1 content
  tom_lines_contains "${TOM_WELCOME_TOOLS_STATES// /$'\n'}" "$state" ||
    { echo "tom: unknown tools state: $state (use ${TOM_WELCOME_TOOLS_STATES// /, })" >&2; return 1; }
  content=$(mktemp) || return 1
  if jq -n --arg state "$state" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{version: 1, state: $state, changed_at: $at}' >"$content" &&
    tom_write_atomic "$TOM_WELCOME_TOOLS_FILE" "$content"; then
    rm -f -- "$content"
    return 0
  fi
  rm -f -- "$content"
  echo "tom: could not write $TOM_WELCOME_TOOLS_FILE" >&2
  return 1
}

# Fill TOM_WELCOME_TOOLS_MISSING and TOM_WELCOME_TOOLS_PRESENT (newline lists).
tom_welcome_tools_scan() {
  local template installed package
  template=$(tom_welcome_template_packages) || return 1
  tom_welcome_backend_init
  installed=$(tom_backend_installed) || return 1
  TOM_WELCOME_TOOLS_MISSING=""
  TOM_WELCOME_TOOLS_PRESENT=""
  while IFS= read -r package; do
    [[ -n $package ]] || continue
    if tom_lines_contains "$installed" "$package"; then
      TOM_WELCOME_TOOLS_PRESENT="${TOM_WELCOME_TOOLS_PRESENT}${package}"$'\n'
    else
      TOM_WELCOME_TOOLS_MISSING="${TOM_WELCOME_TOOLS_MISSING}${package}"$'\n'
    fi
  done <<<"$template"
  TOM_WELCOME_TOOLS_MISSING=${TOM_WELCOME_TOOLS_MISSING%$'\n'}
  TOM_WELCOME_TOOLS_PRESENT=${TOM_WELCOME_TOOLS_PRESENT%$'\n'}
}

tom_welcome_backend_init() {
  tom_backend_real_system
}

tom_welcome_tools_status_json() {
  local state arch missing_json present_json entries changed_at
  tom_welcome_tools_scan || return 1
  state=$(tom_welcome_tools_state)
  arch=$(tom_welcome_arch)
  missing_json=$(tom_lines_json "$TOM_WELCOME_TOOLS_MISSING")
  present_json=$(tom_lines_json "$TOM_WELCOME_TOOLS_PRESENT")
  entries=$(tom_welcome_template_entries) || return 1
  changed_at=$(jq -r '.changed_at // ""' "$TOM_WELCOME_TOOLS_FILE" 2>/dev/null || true)
  jq -n --arg state "$state" --arg arch "$arch" --argjson missing "$missing_json" \
    --argjson present "$present_json" --argjson packages "$entries" --arg changed_at "$changed_at" '
    {version: 1, state: $state, arch: $arch, missing: $missing, present: $present,
     packages: $packages, needs_install: (($missing | length) > 0)}
    + (if $changed_at == "" then {} else {changed_at: $changed_at} end)'
}

# Install the missing template packages. The user asks for this (Welcome's
# button or this command); nothing runs it at login by itself.
tom_welcome_tools_install() {
  local root package missing=() installed=()
  tom_welcome_tools_scan || return 1
  mapfile -t missing < <(printf '%s\n' "$TOM_WELCOME_TOOLS_MISSING" | sed '/^$/d')
  if (( ${#missing[@]} == 0 )); then
    tom_welcome_tools_record installed
    return 0
  fi
  tom_backend_validate_packages "${missing[@]}" || return 1
  if [[ $TOM_PACKAGE_BACKEND == pacman ]] && ((EUID != 0)); then
    command -v pkexec >/dev/null 2>&1 ||
      { echo "tom: installing the recommended tools needs an administrator (pkexec is not available)" >&2; return 4; }
    root=$(cd -- "$TOM_WELCOME_LIB/../.." && pwd)
    pkexec "$root/bin/tom-welcome-tools" install-root "${missing[@]}" || return $?
  else
    tom_backend_install "$TOM_WELCOME_TOOLS_MISSING" || return 1
  fi
  tom_welcome_tools_scan || return 1
  mapfile -t installed < <(printf '%s\n' "$TOM_WELCOME_TOOLS_MISSING" | sed '/^$/d')
  if (( ${#installed[@]} > 0 )); then
    echo "tom: still missing after installing: ${installed[*]}" >&2
    return 1
  fi
  tom_welcome_tools_record installed
}

# Root side of the install, called through pkexec with package names only.
tom_welcome_tools_install_root() {
  local allowed package content
  (( EUID == 0 )) ||
    { echo "tom: welcome tools: only root can do this" >&2; return 1; }
  (($# > 0)) || { echo "tom: usage: tom-welcome-tools install-root <packages...>" >&2; return 1; }
  TOM_WELCOME_TEMPLATE_FILE=${TOM_WELCOME_TEMPLATE_FILE:-$TOM_ROOT/$TOM_WELCOME_TEMPLATE_REL}
  allowed=$(tom_welcome_template_packages) || return 1
  for package in "$@"; do
    [[ $package =~ ^[a-z0-9][a-z0-9@._+-]*$ ]] ||
      { echo "tom: invalid package: $package" >&2; return 1; }
    tom_lines_contains "$allowed" "$package" ||
      { echo "tom: not a template package: $package" >&2; return 1; }
  done
  # The helper always uses the system package manager on the real root.
  unset TOM_TARGET_ROOT TOM_IMAGE_ROOT TOM_PKG_STATE_FILE TOM_MOCK_PACKAGES_FILE TOM_MOCK_PAYLOADS_DIR TOM_STATE_DIR
  TOM_PACKAGE_BACKEND=pacman
  tom_backend_pacman_available || return 1
  content=$(printf '%s\n' "$@")
  tom_backend_install "$content"
}
