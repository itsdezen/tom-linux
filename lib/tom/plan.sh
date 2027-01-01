#!/bin/bash
# Module change planning and reconciliation.

# shellcheck shell=bash
# shellcheck disable=SC2034 # plan globals are consumed by materialize.sh

PLAN_STATE_MODULES=""
PLAN_STATE_SERVICES_ENABLED=""
PLAN_STATE_SERVICES_DISABLED=""
PLAN_DESIRED_PACKAGES=""
PLAN_DESIRED_FRAGMENTS=""
PLAN_ADD_MODULES=""
PLAN_REMOVE_MODULES=""
PLAN_INSTALL_PACKAGES=""
PLAN_REMOVE_PACKAGES=""
PLAN_KEEP_PACKAGES=""
PLAN_CLAIM_PACKAGES=""
PLAN_AUR_PACKAGES=""
PLAN_ONLINE_MODULES=""
PLAN_FRAGMENTS_TO_LINK=""
PLAN_FRAGMENTS_TO_UNLINK=""
PLAN_SERVICES_ENABLE=""
PLAN_SERVICES_DISABLE=""
PLAN_HOOKS_INSTALL=""
PLAN_HOOKS_REMOVE=""

tom_packages_for_modules() {
  local modules=$1 id packages
  packages=""
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    packages=$(tom_lines_union "$packages" "$(tom_manifest_array "$id" packages)")
  done <<<"$modules"
  if [[ -n $packages ]]; then
    printf '%s\n' "$packages"
  fi
}

# Know which packages come from the AUR, for all modules: undoing a change may
# have to bring back those of a module that left.
tom_plan_declare_aur() {
  local id
  while IFS= read -r id; do
    if [[ -n $id ]]; then tom_aur_declare "$(tom_manifest_array "$id" aur)"; fi
  done <<<"$TOM_CATALOG_IDS"
}

# Those of the modules in $1 whose missing packages, of those in $2, are not on
# Tom's own media.
tom_plan_online_modules() {
  local id
  while IFS= read -r id; do
    [[ -n $id && $(tom_manifest_field "$id" offline true) == false ]] || continue
    [[ -z $(tom_lines_intersect "$(tom_manifest_array "$id" packages)" "$2") ]] || printf '%s\n' "$id"
  done <<<"$1"
}

tom_plan_build() {
  local current=$1 desired=$2 state_packages=$3 explicit_modules=${4:-$2}
  local old_fragments=${5:-} old_services_enabled=${6:-} old_services_disabled=${7:-}
  local installed desired_packages owned remove_packages added removed
  local rel source target to_link leaving

  installed=$(tom_backend_installed)
  desired_packages=$(tom_packages_for_modules "$desired")

  PLAN_STATE_MODULES=$explicit_modules
  PLAN_DESIRED_PACKAGES=$desired_packages
  PLAN_ADD_MODULES=$(tom_lines_subtract "$desired" "$current")
  PLAN_REMOVE_MODULES=$(tom_lines_subtract "$current" "$desired")
  PLAN_INSTALL_PACKAGES=$(tom_lines_subtract "$desired_packages" "$installed")

  tom_plan_declare_aur
  PLAN_AUR_PACKAGES=$(tom_aur_among "$PLAN_INSTALL_PACKAGES")
  PLAN_ONLINE_MODULES=$(tom_plan_online_modules "$desired" "$PLAN_INSTALL_PACKAGES")

  owned=$(tom_lines_union "$state_packages" "$(tom_packages_for_modules "$current")")
  remove_packages=$(tom_lines_subtract "$owned" "$desired_packages")
  remove_packages=$(tom_lines_intersect "$remove_packages" "$installed")
  # What something else needs stays, and is no longer the business of modules.
  leaving=$(tom_backend_leaving "$remove_packages") || tom_die "cannot find out which packages can be removed"
  PLAN_REMOVE_PACKAGES=$(tom_lines_intersect "$remove_packages" "$leaving")
  PLAN_KEEP_PACKAGES=$(tom_lines_subtract "$remove_packages" "$leaving")
  # Came with another package before: must not go with that one any more.
  PLAN_CLAIM_PACKAGES=""
  if [[ -n $desired_packages ]]; then
    PLAN_CLAIM_PACKAGES=$(tom_lines_intersect "$desired_packages" "$(tom_backend_dependencies)")
  fi

  PLAN_DESIRED_FRAGMENTS=$(tom_fragments_for_modules "$desired")
  PLAN_FRAGMENTS_TO_UNLINK=$(tom_lines_subtract "$old_fragments" "$PLAN_DESIRED_FRAGMENTS")
  to_link=""
  while IFS= read -r rel; do
    [[ -n $rel ]] || continue
    source=$(tom_fragment_expected_source "$rel") || tom_die "invalid fragment target: $rel"
    if [[ ! -f $source ]]; then
      tom_die "fragment source missing: $source"
    fi
    if ! tom_fragment_owned_link "$rel"; then
      target=$(tom_target_path "$rel")
      if [[ -e $target || -L $target ]]; then
        tom_die "fragment target already exists and is not owned by Tom: $target"
      fi
      to_link=$(tom_lines_union "$to_link" "$rel")
    fi
  done <<<"$PLAN_DESIRED_FRAGMENTS"
  PLAN_FRAGMENTS_TO_LINK=$to_link

  tom_plan_services "$desired" "$old_services_enabled" "$old_services_disabled"
  tom_plan_leaving_services "$desired" "$PLAN_REMOVE_MODULES" "$leaving"

  added=$(tom_lines_subtract "$desired" "$current")
  removed=$(tom_lines_subtract "$current" "$desired")
  PLAN_HOOKS_INSTALL=$(tom_hooks_for_modules "$added" install)
  PLAN_HOOKS_REMOVE=$(tom_hooks_for_modules "$removed" remove)
  tom_preflight_hooks "$PLAN_HOOKS_INSTALL" install
  tom_preflight_hooks "$PLAN_HOOKS_REMOVE" remove
}

# Lines "package<tab>packages that need it" for what stays.
tom_plan_kept() {
  local package
  while IFS= read -r package; do
    [[ -n $package ]] || continue
    printf '%s\t%s\n' "$package" "$(tom_lines_inline "$(tom_lines_subtract "$(tom_backend_needed_by "$package")" "$PLAN_REMOVE_PACKAGES")")"
  done <<<"$PLAN_KEEP_PACKAGES"
}

tom_plan_print() {
  printf 'modules to add: %s\n' "$(tom_lines_inline "$PLAN_ADD_MODULES")"
  printf 'modules to remove: %s\n' "$(tom_lines_inline "$PLAN_REMOVE_MODULES")"
  printf 'packages to install: %s\n' "$(tom_lines_inline "$PLAN_INSTALL_PACKAGES")"
  if [[ -n $PLAN_AUR_PACKAGES ]]; then
    printf 'packages to build from the AUR: %s\n' "$(tom_lines_inline "$PLAN_AUR_PACKAGES")"
  fi
  printf 'packages to remove: %s\n' "$(tom_lines_inline "$PLAN_REMOVE_PACKAGES")"
  if [[ -n $PLAN_KEEP_PACKAGES ]]; then
    printf 'packages to keep: %s\n' "$(tom_plan_kept | awk -F '\t' '{ printf "%s%s (needed by %s)", (NR > 1 ? ", " : ""), $1, $2 }')"
  fi
  printf 'fragments to link: %s\n' "$(tom_lines_inline "$PLAN_FRAGMENTS_TO_LINK")"
  printf 'fragments to unlink: %s\n' "$(tom_lines_inline "$PLAN_FRAGMENTS_TO_UNLINK")"
  printf 'services to enable: %s\n' "$(tom_lines_inline "$PLAN_SERVICES_ENABLE")"
  printf 'services to disable: %s\n' "$(tom_lines_inline "$PLAN_SERVICES_DISABLE")"
  printf 'hooks to install: %s\n' "$(tom_lines_inline "$PLAN_HOOKS_INSTALL")"
  printf 'hooks to remove: %s\n' "$(tom_lines_inline "$PLAN_HOOKS_REMOVE")"
}

tom_plan_apply() {
  # Before anything changes, not when half of it is done.
  if [[ -n $PLAN_AUR_PACKAGES ]]; then
    tom_aur_ready || tom_die "packages of the AUR cannot be built here; nothing was changed"
  fi
  if [[ -n $PLAN_AUR_PACKAGES$PLAN_ONLINE_MODULES ]]; then
    tom_online_require "this change"
  fi
  tom_apply_execute
}
