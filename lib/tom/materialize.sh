#!/bin/bash
# Module materialization: fragment symlinks, service enablement and hooks.

# shellcheck shell=bash

tom_fragment_rel_target() {
  local id=$1 fragment_path=$2 relative
  [[ $fragment_path == fragments/* ]] || return 1
  relative=${fragment_path#fragments/}
  [[ -n $relative && $relative != *..* ]] || return 1
  printf 'etc/tom/fragments/%s/%s' "$id" "$relative"
}

tom_fragment_expected_source() {
  local rel=$1 prefix=etc/tom/fragments/ rest id sub
  [[ $rel == "$prefix"* ]] || return 1
  rest=${rel#"$prefix"}
  id=${rest%%/*}
  [[ $id != "$rest" ]] || return 1
  sub=${rest#*/}
  [[ -n $id && -n $sub ]] || return 1
  printf '%s/%s/fragments/%s' "$TOM_MODULES_DIR" "$id" "$sub"
}

tom_fragment_target_path() {
  tom_target_path "$1"
}

tom_fragment_owned_link() {
  local rel=$1 source target
  source=$(tom_fragment_expected_source "$rel") || return 1
  target=$(tom_target_path "$rel")
  [[ -L $target && $(readlink "$target") == "$source" ]]
}

tom_fragments_for_modules() {
  local modules=$1 id fragment rel result
  result=""
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    while IFS= read -r fragment; do
      [[ -n $fragment ]] || continue
      rel=$(tom_fragment_rel_target "$id" "$fragment") || tom_die "module '$id': invalid fragment path '$fragment'"
      result=$(tom_lines_union "$result" "$rel")
    done <<<"$(tom_manifest_array "$id" fragments)"
  done <<<"$modules"
  if [[ -n $result ]]; then
    printf '%s\n' "$result"
  fi
}

tom_fragment_link_rel() {
  local rel=$1 source target
  source=$(tom_fragment_expected_source "$rel") || return 1
  [[ -f $source ]] || {
    echo "tom: fragment source missing: $source" >&2
    return 1
  }
  target=$(tom_target_path "$rel")
  if [[ -L $target ]]; then
    if [[ $(readlink "$target") == "$source" ]]; then
      return 0
    fi
    echo "tom: fragment target already exists and is not owned by Tom: $target" >&2
    return 1
  fi
  if [[ -e $target ]]; then
    echo "tom: fragment target already exists and is not owned by Tom: $target" >&2
    return 1
  fi
  mkdir -p "$(dirname -- "$target")" || return 1
  ln -s "$source" "$target"
}

tom_fragment_unlink_rel() {
  local rel=$1 target dir stop
  target=$(tom_target_path "$rel")
  if tom_fragment_owned_link "$rel"; then
    rm -f "$target" || return 1
  fi
  stop=$(tom_target_path "etc/tom/fragments")
  dir=$(dirname -- "$target")
  while [[ $dir == "$stop"/* ]]; do
    rmdir "$dir" 2>/dev/null || break
    dir=$(dirname -- "$dir")
  done
  return 0
}

tom_services_for_modules() {
  local modules=$1 action=$2 id service result
  result=""
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    while IFS= read -r service; do
      [[ -n $service ]] || continue
      result=$(tom_lines_union "$result" "$service")
    done <<<"$(tom_manifest_service "$id" "$action")"
  done <<<"$modules"
  if [[ -n $result ]]; then
    printf '%s\n' "$result"
  fi
}

tom_plan_services() {
  local desired_modules=$1 old_enabled=$2 old_disabled=$3
  local module_enable module_disable conflict services svc
  local in_me in_md old_e old_d enabled
  local new_enabled="" new_disabled="" calls_enable="" calls_disable=""

  module_enable=$(tom_services_for_modules "$desired_modules" enable)
  module_disable=$(tom_services_for_modules "$desired_modules" disable)
  conflict=$(tom_lines_intersect "$module_enable" "$module_disable")
  if [[ -n $conflict ]]; then
    tom_die "active modules conflict on service state: $(tom_lines_inline "$conflict")"
  fi

  services=$(tom_lines_union "$(tom_lines_union "$module_enable" "$module_disable")" \
    "$(tom_lines_union "$old_enabled" "$old_disabled")")
  while IFS= read -r svc; do
    [[ -n $svc ]] || continue
    in_me=0
    tom_lines_contains "$module_enable" "$svc" && in_me=1
    in_md=0
    tom_lines_contains "$module_disable" "$svc" && in_md=1
    old_e=0
    tom_lines_contains "$old_enabled" "$svc" && old_e=1
    old_d=0
    tom_lines_contains "$old_disabled" "$svc" && old_d=1
    enabled=0
    if tom_service_is_enabled "$svc"; then
      enabled=1
    fi

    if ((in_me)); then
      if ((old_e)); then
        if ((enabled)); then
          new_enabled=$(tom_lines_union "$new_enabled" "$svc")
        else
          calls_enable=$(tom_lines_union "$calls_enable" "$svc")
          new_enabled=$(tom_lines_union "$new_enabled" "$svc")
        fi
      elif ((enabled)); then
        :
      else
        calls_enable=$(tom_lines_union "$calls_enable" "$svc")
        new_enabled=$(tom_lines_union "$new_enabled" "$svc")
      fi
    elif ((in_md)); then
      if ((old_d)); then
        if ((enabled)); then
          calls_disable=$(tom_lines_union "$calls_disable" "$svc")
        fi
        new_disabled=$(tom_lines_union "$new_disabled" "$svc")
      elif ((enabled)); then
        calls_disable=$(tom_lines_union "$calls_disable" "$svc")
        new_disabled=$(tom_lines_union "$new_disabled" "$svc")
      fi
    else
      if ((old_e)); then
        if ((enabled)); then
          calls_disable=$(tom_lines_union "$calls_disable" "$svc")
        fi
      elif ((old_d)); then
        if ((!enabled)); then
          calls_enable=$(tom_lines_union "$calls_enable" "$svc")
        fi
      fi
    fi
  done <<<"$services"

  PLAN_STATE_SERVICES_ENABLED=$new_enabled
  PLAN_STATE_SERVICES_DISABLED=$new_disabled
  PLAN_SERVICES_ENABLE=$calls_enable
  PLAN_SERVICES_DISABLE=$calls_disable
}

# A service that was on before its module came is not in the record, but it must
# not stay on without the package that brings it.
tom_plan_leaving_services() {
  local desired=$1 removed=$2 leaving=$3 wanted svc owner
  [[ -n $removed && -n $leaving ]] || return 0
  wanted=$(tom_services_for_modules "$desired" enable)
  while IFS= read -r svc; do
    [[ -n $svc ]] || continue
    if tom_lines_contains "$wanted" "$svc" || tom_lines_contains "$PLAN_SERVICES_DISABLE" "$svc"; then continue; fi
    owner=$(tom_backend_unit_owner "$svc")
    if [[ -n $owner ]] && tom_lines_contains "$leaving" "$owner" && tom_service_is_enabled "$svc"; then
      PLAN_SERVICES_DISABLE=$(tom_lines_union "$PLAN_SERVICES_DISABLE" "$svc")
    fi
  done <<<"$(tom_services_for_modules "$removed" enable)"
}

tom_module_hooks_scripts() {
  local id=$1 event=$2 file
  file=$(tom_manifest_path "$id")
  jq -r --arg e "$event" '(.hooks // [])[] | select(.event == $e) | .script' "$file"
}

tom_module_has_hooks() {
  local scripts
  scripts=$(tom_module_hooks_scripts "$1" "$2")
  [[ -n $scripts ]]
}

tom_hooks_for_modules() {
  local modules=$1 event=$2 id result
  result=""
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    if tom_module_has_hooks "$id" "$event"; then
      result=$(tom_lines_union "$result" "$id")
    fi
  done <<<"$modules"
  if [[ -n $result ]]; then
    printf '%s\n' "$result"
  fi
}

tom_preflight_hooks() {
  local modules=$1 event=$2 id script path
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    while IFS= read -r script; do
      [[ -n $script ]] || continue
      path="$TOM_MODULES_DIR/$id/$script"
      if [[ ! -f $path ]]; then
        tom_die "module '$id': $event hook script not found: $path"
      fi
    done <<<"$(tom_module_hooks_scripts "$id" "$event")"
  done <<<"$modules"
}

tom_topological_order() {
  local remaining=$1 ordered="" id blocked req reqs progressed
  while [[ -n $remaining ]]; do
    progressed=0
    while IFS= read -r id; do
      [[ -n $id ]] || continue
      blocked=0
      reqs=$(tom_manifest_array "$id" requires)
      while IFS= read -r req; do
        [[ -n $req ]] || continue
        if tom_requirement_satisfied "$req" "$remaining"; then
          blocked=1
          break
        fi
      done <<<"$reqs"
      if ((!blocked)); then
        if [[ -n $ordered ]]; then
          ordered="$ordered"$'\n'"$id"
        else
          ordered=$id
        fi
        remaining=$(tom_lines_subtract "$remaining" "$id")
        progressed=1
        break
      fi
    done <<<"$remaining"
    if ((!progressed)); then
      tom_die "dependency cycle detected while ordering modules: $(tom_lines_inline "$remaining")"
    fi
  done
  if [[ -n $ordered ]]; then
    printf '%s\n' "$ordered"
  fi
}

tom_reverse_lines() {
  awk '{ lines[NR] = $0 } END { for (i = NR; i >= 1; i--) print lines[i] }'
}

tom_run_module_hooks() {
  local id=$1 event=$2 script path
  while IFS= read -r script; do
    [[ -n $script ]] || continue
    path="$TOM_MODULES_DIR/$id/$script"
    if ! (
      cd "$TOM_MODULES_DIR/$id" || exit 1
      TOM_MODULE_ID="$id" \
        TOM_MODULE_DIR="$TOM_MODULES_DIR/$id" \
        TOM_MODULE_EVENT="$event" \
        TOM_HOOK_SCRIPT="$script" \
        TOM_TARGET_ROOT="$TOM_TARGET_ROOT" \
        TOM_STATE_FILE="$TOM_STATE_FILE" \
        bash "$path"
    ); then
      echo "tom: hook failed: module '$id' event '$event' script '$script'" >&2
      return 1
    fi
  done <<<"$(tom_module_hooks_scripts "$id" "$event")"
}

tom_run_hooks_for_modules() {
  local modules=$1 event=$2 order=${3:-forward} ordered id
  [[ -n $modules ]] || return 0
  ordered=$(tom_topological_order "$modules")
  if [[ $order == reverse ]]; then
    ordered=$(printf '%s\n' "$ordered" | tom_reverse_lines)
  fi
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    tom_run_module_hooks "$id" "$event" || return 1
  done <<<"$ordered"
}

# What the running change has begun. Each step is noted before it is tried, and
# undoing looks at what is there, so that half a step is undone, too.
tom_txn_reset() {
  TXN_SVC_DISABLED=""
  TXN_FRAGS_UNLINKED=""
  TXN_PKGS_REMOVED=""
  TXN_PKGS_KEPT=""
  TXN_PKGS_INSTALLED=""
  TXN_PKGS_CLAIMED=""
  TXN_FRAGS_LINKED=""
  TXN_SVC_ENABLED=""
}
tom_txn_reset

# Undo the steps, the last one first. Fails if something could not be undone.
tom_txn_rollback() {
  local rel svc installed failed=0
  while IFS= read -r svc; do
    [[ -n $svc ]] && tom_service_is_enabled "$svc" || continue
    tom_service_disable "$svc" || failed=1
  done <<<"$TXN_SVC_ENABLED"
  while IFS= read -r rel; do
    [[ -n $rel ]] || continue
    tom_fragment_unlink_rel "$rel" || failed=1
  done <<<"$TXN_FRAGS_LINKED"
  tom_backend_mark asdeps "$TXN_PKGS_CLAIMED" || true
  if [[ -n $TXN_PKGS_INSTALLED$TXN_PKGS_REMOVED ]]; then
    if installed=$(tom_backend_installed); then
      tom_backend_remove "$(tom_lines_intersect "$TXN_PKGS_INSTALLED" "$installed")" unneeded || failed=1
      tom_backend_install "$(tom_lines_subtract "$TXN_PKGS_REMOVED" "$installed")" || failed=1
    else
      failed=1
    fi
  fi
  tom_backend_mark asexplicit "$TXN_PKGS_KEPT" || true
  while IFS= read -r rel; do
    [[ -n $rel ]] || continue
    tom_fragment_link_rel "$rel" || failed=1
  done <<<"$TXN_FRAGS_UNLINKED"
  while IFS= read -r svc; do
    [[ -n $svc ]] || continue
    if ! tom_service_is_enabled "$svc"; then tom_service_enable "$svc" || failed=1; fi
  done <<<"$TXN_SVC_DISABLED"
  tom_txn_reset
  return "$failed"
}

tom_txn_fail() {
  # Interrupting this would leave things half done.
  trap '' INT TERM HUP
  if ! tom_txn_rollback; then
    echo "tom: not everything could be undone (run: tom module apply)" >&2
  fi
  tom_die "$1"
}

tom_apply_execute() {
  local rel svc

  tom_txn_reset

  # Remove hooks run before any destructive change; a failure leaves the
  # previous state fully intact so the idempotent hook can be retried.
  if [[ -n $PLAN_HOOKS_REMOVE ]]; then
    if ! tom_run_hooks_for_modules "$PLAN_HOOKS_REMOVE" remove reverse; then
      tom_die "remove hooks failed; no changes were applied"
    fi
  fi

  # systemctl knows a service only while its package is there: services go off
  # before packages leave, and on after packages have come.
  trap 'tom_txn_fail "interrupted; changes rolled back"' INT TERM HUP

  while IFS= read -r svc; do
    [[ -n $svc ]] || continue
    TXN_SVC_DISABLED=$(tom_lines_union "$TXN_SVC_DISABLED" "$svc")
    tom_service_disable "$svc" || tom_txn_fail "failed to disable service: $svc"
  done <<<"$PLAN_SERVICES_DISABLE"

  while IFS= read -r rel; do
    [[ -n $rel ]] && tom_fragment_owned_link "$rel" || continue
    TXN_FRAGS_UNLINKED=$(tom_lines_union "$TXN_FRAGS_UNLINKED" "$rel")
    tom_fragment_unlink_rel "$rel" || tom_txn_fail "failed to remove fragment: $rel"
  done <<<"$PLAN_FRAGMENTS_TO_UNLINK"

  if [[ -n $PLAN_REMOVE_PACKAGES ]]; then
    TXN_PKGS_REMOVED=$PLAN_REMOVE_PACKAGES
    tom_backend_remove "$PLAN_REMOVE_PACKAGES" unneeded || tom_txn_fail "failed to remove packages"
  fi
  # So that they go together with what needs them. Not worth undoing a change for.
  TXN_PKGS_KEPT=$(tom_lines_subtract "$PLAN_KEEP_PACKAGES" "$(tom_backend_dependencies)")
  tom_backend_mark asdeps "$TXN_PKGS_KEPT" || tom_warn "packages that others need stay marked as chosen"

  if [[ -n $PLAN_INSTALL_PACKAGES ]]; then
    TXN_PKGS_INSTALLED=$PLAN_INSTALL_PACKAGES
    tom_backend_install "$PLAN_INSTALL_PACKAGES" || tom_txn_fail "failed to install packages"
  fi
  TXN_PKGS_CLAIMED=$PLAN_CLAIM_PACKAGES
  tom_backend_mark asexplicit "$PLAN_CLAIM_PACKAGES" || tom_warn "packages of modules stay marked as dependencies"

  while IFS= read -r rel; do
    [[ -n $rel ]] || continue
    # Not noted before: what is in the way there may be someone else's.
    tom_fragment_link_rel "$rel" || tom_txn_fail "failed to link fragment: $rel"
    TXN_FRAGS_LINKED=$(tom_lines_union "$TXN_FRAGS_LINKED" "$rel")
  done <<<"$PLAN_FRAGMENTS_TO_LINK"

  while IFS= read -r svc; do
    [[ -n $svc ]] || continue
    TXN_SVC_ENABLED=$(tom_lines_union "$TXN_SVC_ENABLED" "$svc")
    tom_service_enable "$svc" || tom_txn_fail "failed to enable service: $svc"
  done <<<"$PLAN_SERVICES_ENABLE"

  if [[ -n $PLAN_HOOKS_INSTALL ]]; then
    tom_run_hooks_for_modules "$PLAN_HOOKS_INSTALL" install forward ||
      tom_txn_fail "install hooks failed; changes rolled back"
  fi

  # Once this is written, there is nothing to undo any more.
  trap '' INT TERM HUP
  tom_state_write \
    "$PLAN_STATE_MODULES" \
    "$PLAN_DESIRED_PACKAGES" \
    "$PLAN_DESIRED_FRAGMENTS" \
    "$PLAN_STATE_SERVICES_ENABLED" \
    "$PLAN_STATE_SERVICES_DISABLED" || tom_txn_fail "failed to write state; changes rolled back"
  tom_txn_reset
  trap - INT TERM HUP
}
