#!/bin/bash
# Dependency, conflict and capability resolver for Tom modules.

# shellcheck shell=bash

tom_providers_for_capability() {
  local capability=$1 id provides
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    provides=$(tom_manifest_array "$id" provides)
    if tom_lines_contains "$provides" "$capability"; then
      printf '%s\n' "$id"
    fi
  done <<<"$TOM_CATALOG_IDS" | LC_ALL=C sort -u
}

tom_requirement_satisfied() {
  local requirement=$1 set=$2 id provides
  if tom_lines_contains "$set" "$requirement"; then
    return 0
  fi
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    provides=$(tom_manifest_array "$id" provides)
    if tom_lines_contains "$provides" "$requirement"; then
      return 0
    fi
  done <<<"$set"
  return 1
}

tom_check_conflicts() {
  local set=$1 id other conflicts other_provides
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    conflicts=$(tom_manifest_array "$id" conflicts)
    [[ -n $conflicts ]] || continue
    while IFS= read -r other; do
      [[ -n $other && $other != "$id" ]] || continue
      other_provides=$(tom_manifest_array "$other" provides)
      if tom_lines_contains "$conflicts" "$other" ||
        [[ -n $(tom_lines_intersect "$conflicts" "$other_provides") ]]; then
        tom_die "module '$id' conflicts with '$other'"
      fi
    done <<<"$set"
  done <<<"$set"
}

TOM_GRAPH_VISITED=""

tom_cycle_visit() {
  local node=$1 set=$2 path=$3 path_with_node req reqs deps dep candidate provides
  TOM_GRAPH_VISITED=$(tom_lines_union "$TOM_GRAPH_VISITED" "$node")
  path_with_node=$(tom_lines_union "$path" "$node")
  reqs=$(tom_manifest_array "$node" requires)
  while IFS= read -r req; do
    [[ -n $req ]] || continue
    deps=""
    if tom_lines_contains "$set" "$req"; then
      deps=$(tom_lines_union "$deps" "$req")
    fi
    while IFS= read -r candidate; do
      [[ -n $candidate ]] || continue
      provides=$(tom_manifest_array "$candidate" provides)
      if tom_lines_contains "$provides" "$req"; then
        deps=$(tom_lines_union "$deps" "$candidate")
      fi
    done <<<"$set"
    while IFS= read -r dep; do
      [[ -n $dep ]] || continue
      if tom_lines_contains "$path_with_node" "$dep"; then
        tom_die "dependency cycle detected involving '$node' and '$dep'"
      fi
      if ! tom_lines_contains "$TOM_GRAPH_VISITED" "$dep"; then
        tom_cycle_visit "$dep" "$set" "$path_with_node"
      fi
    done <<<"$deps"
  done <<<"$reqs"
}

tom_check_cycles() {
  local set=$1 node
  TOM_GRAPH_VISITED=""
  while IFS= read -r node; do
    [[ -n $node ]] || continue
    if ! tom_lines_contains "$TOM_GRAPH_VISITED" "$node"; then
      tom_cycle_visit "$node" "$set" ""
    fi
  done <<<"$set"
}

tom_resolve_add() {
  local base=$1 additions=$2 id req reqs providers count result changed snapshot hidden
  result=$(tom_lines_union "$base" "$additions")

  while IFS= read -r id; do
    [[ -n $id ]] || continue
    if ! tom_catalog_has "$id"; then
      tom_die "module '$id' does not exist in $TOM_MODULES_DIR"
    fi
  done <<<"$result"

  while IFS= read -r id; do
    [[ -n $id ]] || continue
    hidden=$(tom_manifest_field "$id" hidden false)
    if [[ $hidden == true ]]; then
      tom_die "module '$id' is hidden and cannot be selected directly"
    fi
  done <<<"$additions"

  changed=1
  while ((changed)); do
    changed=0
    snapshot=$result
    while IFS= read -r id; do
      [[ -n $id ]] || continue
      reqs=$(tom_manifest_array "$id" requires)
      while IFS= read -r req; do
        [[ -n $req ]] || continue
        if tom_requirement_satisfied "$req" "$result"; then
          continue
        fi
        if tom_catalog_has "$req"; then
          result=$(tom_lines_union "$result" "$req")
          changed=1
          continue
        fi
        providers=$(tom_providers_for_capability "$req")
        count=$(printf '%s\n' "$providers" | sed '/^$/d' | wc -l | tr -d '[:space:]')
        case $count in
          1)
            result=$(tom_lines_union "$result" "$providers")
            changed=1
            ;;
          0)
            tom_die "module '$id' requires '$req', but no module provides it"
            ;;
          *)
            tom_die "module '$id' requires capability '$req', but multiple modules provide it: $(tom_lines_inline "$providers")"
            ;;
        esac
      done <<<"$reqs"
    done <<<"$snapshot"
  done

  tom_check_cycles "$result"
  tom_check_conflicts "$result"
  printf '%s\n' "$result"
}

tom_resolve_removal() {
  local selected=$1 removals=$2 id removed remaining hidden
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    if ! tom_catalog_has "$id"; then
      tom_die "selected module '$id' does not exist in $TOM_MODULES_DIR"
    fi
  done <<<"$selected"

  while IFS= read -r removed; do
    [[ -n $removed ]] || continue
    if ! tom_lines_contains "$selected" "$removed"; then
      tom_die "module '$removed' is not selected"
    fi
    hidden=$(tom_manifest_field "$removed" hidden false)
    if [[ $hidden == true ]]; then
      tom_die "module '$removed' is hidden and cannot be removed"
    fi
  done <<<"$removals"

  remaining=$(tom_lines_subtract "$selected" "$removals")
  printf '%s\n' "$remaining"
}
