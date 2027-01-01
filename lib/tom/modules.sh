#!/bin/bash
# Modules for people: what there is, what a change would do in plain words, and
# the change itself with the permission, lock and progress of `tom catalog`. The
# work is done by the engine behind `tom module`.

# shellcheck shell=bash

# common.sh fills in a default, and the difference matters here.
TOM_MODULES_SERVICES=${TOM_SERVICE_BACKEND:-}
# shellcheck source=catalog-jobs.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/catalog-jobs.sh"
for part in manifest state services resolver materialize plan; do
  # shellcheck source=/dev/null
  source "$TOM_CATALOG_LIB/$part.sh"
done
unset part

tom_modules_init() {
  tom_catalog_init
  # Like the package manager, services are only pretended if a test asks for it.
  if [[ -n $TOM_MODULES_SERVICES ]]; then
    TOM_SERVICE_BACKEND=$TOM_MODULES_SERVICES
  elif [[ $TOM_PACKAGE_BACKEND == pacman ]]; then
    TOM_SERVICE_BACKEND=systemctl
  fi
}

# Why nothing can be changed here, or nothing.
tom_modules_obstacle() {
  local obstacle
  obstacle=$(tom_catalog_obstacle)
  if [[ -n $obstacle ]]; then
    printf '%s' "${obstacle/apps cannot be installed or removed/modules cannot be added or removed}"
  elif [[ $TOM_SERVICE_BACKEND == systemctl ]] && ! tom_update_has systemctl; then
    printf 'This computer has no systemd, so modules cannot be added or removed.'
  fi
}

tom_modules_name() { tom_manifest_field "$1" name "$1"; }

# "A, B and C" from lines of module ids.
tom_modules_names() {
  local id
  while IFS= read -r id; do
    if [[ -n $id ]]; then tom_modules_name "$id"; fi
  done <<<"$1" | awk '{ name[NR] = $0 }
    END { for (i = 1; i <= NR; i++) printf "%s%s", name[i], (i == NR ? "" : (i == NR - 1 ? " and " : ", ")) }'
}

# Which of the modules in $2 need module $1, itself or what it provides.
tom_modules_needing() {
  local id=$1 other offered needs
  offered=$(tom_lines_union "$id" "$(tom_manifest_array "$id" provides)")
  while IFS= read -r other; do
    [[ -n $other && $other != "$id" ]] || continue
    needs=$(tom_manifest_array "$other" requires)
    [[ -z $(tom_lines_intersect "$needs" "$offered") ]] || printf '%s\n' "$other"
  done <<<"$2"
}

# Those of the modules in $1 that belong to Tom itself.
tom_modules_hidden() {
  local id
  while IFS= read -r id; do
    [[ -n $id && $(tom_manifest_field "$id" hidden false) == true ]] || continue
    printf '%s\n' "$id"
  done <<<"$1"
}

# --- what there is -------------------------------------------------------------

# Every module, also hidden ones because others may need them. `state` is
# "available", "installed", or "incomplete" if something of it is gone;
# `selected` tells those that were chosen from those that others brought along.
# The manifests decide what exists. The generated catalog/modules.json only adds
# whether Tom's own media carry the packages for this kind of computer.
tom_modules_list() {
  local selected active installed problem="" errors rel lost="" manifests metadata
  tom_catalog_load || return 1
  selected=$(tom_state_modules) || return 1
  installed=$(tom_catalog_installed) || return 1
  errors=$(mktemp) || return 1
  if ! active=$(tom_resolve_add "$selected" "" 2>"$errors"); then
    problem=$(tom_modules_explain "$(cat "$errors")" "" "$selected" | cut -f 2)
    active=$selected
  fi
  rm -f "$errors"
  while IFS= read -r rel; do
    if [[ -n $rel ]] && ! tom_fragment_owned_link "$rel"; then lost=$(tom_lines_union "$lost" "$rel"); fi
  done <<<"$(tom_fragments_for_modules "$(tom_lines_intersect "$active" "$TOM_CATALOG_IDS")")"
  manifests=$(while IFS= read -r rel; do
    if [[ -n $rel ]]; then cat "$(tom_manifest_path "$rel")"; fi
  done <<<"$TOM_CATALOG_IDS")
  metadata=$(jq -c 'select(.version == 1 and (.modules | type) == "array")' "${TOM_CATALOG_FILE%/*}/modules.json" 2>/dev/null) || metadata=""
  jq -sc --arg selected "$selected" --arg active "$active" --arg installed "$installed" --arg lost "$lost" \
    --arg backend "$TOM_PACKAGE_BACKEND" --arg obstacle "$(tom_modules_obstacle)" --arg problem "$problem" \
    --arg record "$TOM_STATE_FILE" --arg arch "$(uname -m)" --argjson metadata "${metadata:-null}" '
    def set: split("\n") | map(select(. != "") | {(.): true}) | add // {};
    def given: if . == "" then null else . end;
    ($selected | set) as $chosen | ($active | set) as $on | ($installed | set) as $has | ($lost | split("\n")) as $lost
    | ([$metadata.modules[]? | {(.id): .}] | add // {}) as $known
    | {backend: $backend, obstacle: ($obstacle | given), problem: ($problem | given), record: $record, modules: [.[]
      | .id as $id | (.packages // []) as $packages | (.offline != false) as $offline | {
        id, name, description, category: (.category // "other"), size: (.size // null),
        recommended: (.recommended // false), hidden: (.hidden // false),
        requires: (.requires // []), conflicts: (.conflicts // []), provides: (.provides // []), packages: $packages,
        services: {enable: (.services.enable // []), disable: (.services.disable // [])},
        files: [(.fragments // [])[] | "/etc/tom/fragments/\($id)/\(ltrimstr("fragments/"))"],
        scripts: ([(.hooks // [])[] | select(.event == "install" or .event == "remove")] != []),
        choices: [(.choices // {})[].description],
        aur: (.aur // []),
        offline: ($offline and $known[$id] != null and
          ([$packages[] as $name | any($known[$id].package_availability[]?; .package == $name and any(.architectures[]?; . == $arch))] | all)),
        selected: ($chosen[$id] // false),
        state: (if $on[$id] | not then "available"
          elif ($backend != "none" and any($packages[]; $has[.] | not)) or any($lost[]; startswith("etc/tom/fragments/\($id)/")) then "incomplete"
          else "installed" end)}]}' <<<"$manifests"
}

# --- what a change would do ------------------------------------------------------

# A complaint of the engine or of pacman for people: "kind<tab>message". $1 is
# all that was printed, $2 the name of the module, $3 the modules there are now.
tom_modules_explain() {
  local output=$1 name=${2:-"One of your modules"} now=$3 line first second
  # The first line that names a module, without its beginning.
  line=$(grep -m 1 "^tom: " <<<"$output" | sed 's/^tom: //') || line=""
  first=$(sed -n "s/^module '\([^']*\)'.*/\1/p" <<<"$line")
  case "$output" in
    *"not everything could be undone"*)
      printf 'undo\tChanging %s failed, and not everything could be undone. Repair your modules: tom modules apply.' "$name"
      ;;
    *"interrupted; changes rolled back"*) printf 'interrupted\tThis was interrupted, so the changes were undone.' ;;
    *"conflicts with"*)
      line=$(grep -m 1 "conflicts with" <<<"$output")
      first=$(sed "s/.*module '\([^']*\)' conflicts.*/\1/" <<<"$line")
      second=$(sed "s/.*conflicts with '\([^']*\)'.*/\1/" <<<"$line")
      printf 'conflict\t%s and %s cannot be here together.' "$(tom_modules_name "$first")" "$(tom_modules_name "$second")"
      if tom_lines_contains "$now" "$first" && ! tom_lines_contains "$now" "$second"; then second=$first; fi
      if tom_lines_contains "$now" "$second"; then printf ' Remove %s first.' "$(tom_modules_name "$second")"; fi
      ;;
    *"but no module provides it"*)
      printf 'needs\t%s needs "%s", which no module of Tom offers yet.' "$(tom_modules_name "$first")" \
        "$(sed "s/.*requires '\([^']*\)'.*/\1/" <<<"$line")"
      ;;
    *"but multiple modules provide it"*)
      printf 'needs\t%s needs "%s". Add one of these first: %s.' "$(tom_modules_name "$first")" \
        "$(sed "s/.*capability '\([^']*\)'.*/\1/" <<<"$line")" "$(tom_modules_names "$(sed 's/.*provide it: //' <<<"$line" | tr ' ' '\n')")"
      ;;
    *"does not exist in"*)
      printf 'gone\tThe module "%s" was added before, but this version of Tom does not have it.' "$(sed "s/.*module '\([^']*\)' does not.*/\1/" <<<"$line")"
      ;;
    *"already exists and is not owned"*)
      printf 'file\tThe file %s is in the way, and it is not from Tom. Move it elsewhere, then try again.' "$(sed -n 's/.*not owned by Tom: //p' <<<"$output" | head -n 1)"
      ;;
    *"remove hooks failed"*) printf 'script\tA script of %s that cleans up failed, so nothing was changed.' "$name" ;;
    *"install hooks failed"*) printf 'script\tA script of %s that sets it up failed, so the changes were undone.' "$name" ;;
    *"failed to enable service"* | *"failed to disable service"*)
      printf 'service\tThe service %s could not be turned on or off, so the changes were undone.' "$(sed -n 's/.*failed to [a-z]* service: //p' <<<"$output" | head -n 1)"
      ;;
    *"dependency cycle"* | *"hook script not found"* | *"fragment source missing"* | *"invalid fragment"* | *"conflict on service state"*)
      printf 'mistake\tThis cannot be done because of a mistake in the modules: %s.' "$line"
      ;;
    *"invalid state file"* | *"cannot read state file"*) printf 'record\tThe list of your modules (%s) is damaged.' "$TOM_STATE_FILE" ;;
    *"target not found"*)
      printf 'lists\t%s needs packages that are not in the package lists of this computer: %s. They may be out of date: install the updates first.' "$name" \
        "$(sed -n 's/^error: target not found: //p' <<<"$output" | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//; s/ /, /g')"
      ;;
    *) tom_catalog_explain "$output" "$name" ;;
  esac
}

# What the engine would do, as JSON. Its complaints end only this subshell.
tom_modules_changes() (
  verb=$1 id=$2 now=$3 selected=$4 chosen=$selected
  case "$verb" in
    add) chosen=$(tom_lines_union "$selected" "$id") ;;
    remove) chosen=$(tom_lines_subtract "$selected" "$id") ;;
  esac
  wanted=$(tom_resolve_add "$chosen" "") || exit 1
  tom_plan_build "$now" "$wanted" "$(tom_state_packages)" "$chosen" \
    "$(tom_state_fragments)" "$(tom_state_services_enabled)" "$(tom_state_services_disabled)" || exit 1
  jq -nc --arg online "$PLAN_ONLINE_MODULES" --arg aur "$PLAN_AUR_PACKAGES" --arg kept "$(tom_plan_kept)" --arg add "$PLAN_ADD_MODULES" --arg remove "$PLAN_REMOVE_MODULES" --arg install "$PLAN_INSTALL_PACKAGES" --arg uninstall "$PLAN_REMOVE_PACKAGES" \
    --arg link "$PLAN_FRAGMENTS_TO_LINK" --arg unlink "$PLAN_FRAGMENTS_TO_UNLINK" --arg enable "$PLAN_SERVICES_ENABLE" --arg disable "$PLAN_SERVICES_DISABLE" \
    --arg scripts "$(tom_lines_union "$PLAN_HOOKS_INSTALL" "$PLAN_HOOKS_REMOVE")" '
    def lines: split("\n") | map(select(. != ""));
    {online: ($online + $aur != ""), modules: {add: ($add | lines), remove: ($remove | lines)}, install: ($install | lines), uninstall: ($uninstall | lines),
      kept: ($kept | lines | map(split("\t") | {name: .[0], needed_by: (.[1] | split(" "))})),
      files: {add: ($link | lines | map("/" + .)), remove: ($unlink | lines | map("/" + .))},
      services: {enable: ($enable | lines), disable: ($disable | lines)}, scripts: ($scripts | lines)}'
)

# Lines "change|name|version|bytes|repository" for the packages in $2.
tom_modules_packages() {
  local verb=$1 packages=() name rows
  while IFS= read -r name; do [[ -z $name ]] || packages+=("$name"); done <<<"$2"
  ((${#packages[@]})) || return 0
  tom_backend_validate_packages "${packages[@]}" || return 1
  rows=$(tom_catalog_affected "$verb" "${packages[@]}") || return 1
  [[ -z $rows ]] || sed "s/^/$verb|/" <<<"$rows"
}

# What adding or removing a module changes, or with "apply" what repairing them
# all does, as JSON like that of tom_catalog_plan.
tom_modules_plan() {
  local verb=$1 id=$2 name="Your modules" selected now installed changes="" rows="" kind="" message="" needing unpacked="" errors digest
  tom_catalog_load || return 1
  if [[ $verb != apply ]]; then
    tom_catalog_has "$id" || tom_die "there is no module '$id' (run: tom modules list)"
    name=$(tom_modules_name "$id")
    [[ $(tom_manifest_field "$id" hidden false) != true ]] || tom_die "$name belongs to Tom itself and cannot be added or removed"
  fi
  selected=$(tom_state_modules) || return 1
  installed=$(tom_catalog_installed) || return 1
  message=$(tom_modules_obstacle)
  # The engine does this for itself, but in a subshell.
  tom_plan_declare_aur
  errors=$(mktemp) || return 1
  if [[ -n $message ]]; then
    kind=system
  elif ! now=$(tom_resolve_add "$selected" "" 2>"$errors"); then
    IFS=$'\t' read -r kind message <<<"$(tom_modules_explain "$(cat "$errors")" "" "$selected")"
  else
    needing=""
    [[ $verb == apply ]] || needing=$(tom_modules_needing "$id" "$now")
    if [[ $verb == add ]] && tom_lines_contains "$now" "$id"; then
      kind=state message="$name is already here."
    elif [[ $verb == remove ]] && ! tom_lines_contains "$now" "$id"; then
      kind=state message="$name is not here."
    elif [[ $verb == remove && -n $needing ]]; then
      kind=needed message="$name is needed by $(tom_modules_names "$needing"), and so it stays."
    elif changes=$(tom_modules_changes "$verb" "$id" "$now" "$selected" 2>"$errors") &&
      [[ $TOM_PACKAGE_BACKEND == pacman && $(jq -r .online <<<"$changes") == true ]] && message=$(tom_online_problem) && [[ -n $message ]]; then
      kind=offline changes=""
    elif [[ -n $changes ]] &&
      rows=$(tom_modules_packages install "$(jq -r '.install[]' <<<"$changes")" 2>"$errors" &&
        tom_modules_packages remove "$(jq -r '.uninstall[]' <<<"$changes")" 2>"$errors"); then
      if [[ $verb == apply ]] && jq -e '[.. | arrays | select(. != [])] == []' <<<"$changes" >/dev/null; then
        kind=state message="Nothing of your modules is missing."
      fi
      # The engine drops a hidden module like any other that nobody needs any
      # more. Unless the record names it, that could take the desktop along.
      needing=$(tom_modules_hidden "$(jq -r '.modules.remove[]' <<<"$changes")")
      if [[ -n $needing ]]; then
        kind=core message="$name cannot be removed, because a part of Tom itself would go with it: $(tom_modules_names "$needing")."
        changes="" rows=""
      fi
    else
      IFS=$'\t' read -r kind message <<<"$(tom_modules_explain "$(cat "$errors")" "$name" "$now")"
      message=${message:-"What would change could not be found out."}
      changes="" rows=""
    fi
  fi
  rm -f "$errors"
  # Nobody knows the sizes of what is yet to be built.
  if [[ $rows == install* && $TOM_PACKAGE_BACKEND == pacman && $rows != *"|aur"* && $rows != *$'\n'remove* ]]; then
    unpacked=$(tom_catalog_unpacked "$(cut -d '|' -f 2- <<<"$rows")")
  fi
  digest=$(printf '%s\n' "$verb" "$id" "$changes" "$(cut -d '|' -f 1-3 <<<"$rows")" | cksum)
  jq -Rnc --arg verb "$verb" --arg id "$id" --arg name "$name" --arg kind "$kind" --arg message "$message" --argjson changes "${changes:-null}" \
    --arg unpacked "$unpacked" --arg digest "${digest%% *}" --arg installed "$installed" '
    def sum: if any(. != null) then map(. // 0) | add else null end;
    ($installed | split("\n") | map({(.): true}) | add // {}) as $has
    | [inputs | select(. != "") | split("|") | {name: .[1], version: .[2], bytes: (.[3] | tonumber? // null), source: .[4],
        change: (if .[0] == "remove" then "remove" elif $has[.[1]] then "update" else "add" end)}] as $all
    | [$all[] | select(.source | . == "aur" or . == "aur-build") | .name] as $built
    | [$all[] | select(.source != "aur-build")] as $packages
    | ($packages | map(select(.change != "remove"))) as $coming | ($packages | map(select(.change == "remove"))) as $going
    | {kind: "module", verb: $verb, id: $id, name: $name, digest: $digest,
      blocked: (if $kind == "" then null else {kind: $kind, message: $message} end),
      packages: ($packages | sort_by(.change == "remove", .name)), built: $built,
      # Known only if everything goes the same way.
      download_bytes: (if $built == [] then [$coming[].bytes] | sum else null end),
      disk_bytes: (if $coming == [] then [$going[].bytes] | sum else $unpacked | tonumber? // null end),
      kept: ($changes.kept // []),
      modules: ($changes.modules // {add: [], remove: []} | map_values(map(select(. != $id)))),
      files: ($changes.files // {add: [], remove: []}),
      services: ($changes.services // {enable: [], disable: []}),
      scripts: ($changes.scripts // [])}' <<<"$rows" | tom_modules_named
}

# The other modules in a plan by name, for people.
tom_modules_named() {
  local manifests id
  manifests=$(while IFS= read -r id; do
    if [[ -n $id ]]; then cat "$(tom_manifest_path "$id")"; fi
  done <<<"$TOM_CATALOG_IDS" | jq -sc 'map({(.id): .name}) | add // {}')
  jq -c --argjson names "$manifests" '.modules |= map_values(map($names[.] // .)) | .scripts |= map($names[.] // .)'
}

tom_modules_describe() {
  jq -r "$TOM_CATALOG_SIZE$TOM_CATALOG_BUILT"'
    def all(words): if . == [] then empty else "\(words): \(join(", "))" end;
    if .blocked then .blocked.message else
      "\({add: "Add", remove: "Remove", apply: "Repair"}[.verb]) \(.name):",
      (.modules.add | all("Also adds")), (.modules.remove | all("Also removes")),
      (.packages[] | "  \({add: "+", update: "^", remove: "-"}[.change]) \(.name) \(.version)"), built,
      (.kept[] | "  = \(.name) stays, needed by \(.needed_by | join(", "))"),
      (.services.enable | all("Turns on, from the next start")), (.services.disable | all("Turns off, from the next start")),
      (.files.add | all("Adds files")), (.files.remove | all("Removes files")),
      (.scripts | all("Runs scripts of")),
      (if .download_bytes then "Download: \(.download_bytes | size)" else empty end),
      (if .disk_bytes then "\(if .verb == "remove" then "Frees" else "Needs" end) on the disk: \(.disk_bytes | size)" else empty end) end'
}
