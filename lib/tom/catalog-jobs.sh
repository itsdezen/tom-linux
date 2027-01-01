#!/bin/bash
# The app catalog for people: what there is, what a change would do, and one
# change at a time with its progress in a file that the shell watches. The
# change itself is `tom app install` or `tom app remove`. Modules go the same way,
# see modules.sh.

# shellcheck shell=bash

# common.sh fills in a default, and the difference matters here.
TOM_CATALOG_BACKEND=${TOM_PACKAGE_BACKEND:-${TOM_PKG_BACKEND:-}}
TOM_CATALOG_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=update.sh
source "$TOM_CATALOG_LIB/update.sh"
# shellcheck source=backend.sh
source "$TOM_CATALOG_LIB/backend.sh"
# shellcheck source=catalog.sh
source "$TOM_CATALOG_LIB/catalog.sh"

# Exit status of a change that someone decided against.
TOM_CATALOG_CANCELLED=2

tom_catalog_init() {
  tom_user_paths_init
  TOM_CATALOG_ROOT=$(cd -- "$TOM_CATALOG_LIB/../.." && pwd)
  TOM_CATALOG_JOB=$TOM_STATE_HOME/tom/catalog-job.json
  TOM_CATALOG_LOG=$TOM_STATE_HOME/tom/catalog-job.log
  TOM_CATALOG_LOCK=$TOM_STATE_HOME/tom/catalog-job.lock
  # A pretended package manager is for tests, and only if they ask for it:
  # nobody must be told that an app was installed when it was not.
  if [[ -n $TOM_CATALOG_BACKEND ]]; then
    TOM_PACKAGE_BACKEND=$TOM_CATALOG_BACKEND
  elif tom_update_has pacman; then
    TOM_PACKAGE_BACKEND=pacman
  else
    TOM_PACKAGE_BACKEND=none
  fi
}

tom_catalog_installed() {
  [[ $TOM_PACKAGE_BACKEND != none ]] || return 0
  tom_backend_installed
}

# Why nothing can be changed here, or nothing.
tom_catalog_obstacle() {
  if [[ $TOM_PACKAGE_BACKEND == none ]]; then
    printf 'This computer has no pacman, so apps cannot be installed or removed.'
  elif [[ $TOM_PACKAGE_BACKEND == pacman ]] && ((EUID != 0)) && ! tom_update_has pkexec; then
    printf 'Asking for an administrator needs the package polkit.'
  fi
}

# --- what there is -------------------------------------------------------------

# Every app with its state: "available", "installed", or "incomplete" for a
# package that is there without the entry that makes it an app.
tom_catalog_list() {
  local installed entries dir
  tom_app_catalog_load
  installed=$(tom_catalog_installed) || return 1
  dir=$(tom_target_path usr/share/applications)
  entries=$(cd -- "$dir" 2>/dev/null && find . -maxdepth 1 -name '*.desktop' | sed 's|^\./||') || entries=""
  jq -c --rawfile installed <(printf '%s\n' "$installed") --rawfile entries <(printf '%s\n' "$entries") \
    --arg backend "$TOM_PACKAGE_BACKEND" --arg obstacle "$(tom_catalog_obstacle)" '
    def set: split("\n") | map(select(. != "") | {(.): true}) | add // {};
    ($installed | set) as $has | ($entries | set) as $shown
    | {backend: $backend, obstacle: (if $obstacle == "" then null else $obstacle end), apps: [.apps[] | {
        id, name, description, package, desktop,
        category: (.category // "other"), size: (.size // null), source: (.source // null),
        offline: (.offline // false), recommended: (.recommended // false),
        state: (if $has[.package] | not then "available" elif $shown[.desktop] then "installed" else "incomplete" end)}]}
  ' <<<"$APP_CATALOG_JSON"
}

# --- what a change would do ------------------------------------------------------

# The first line of a complaint by pacman that says what is wrong, in words for
# people: "kind<tab>message". $1 is all it printed, $2 the name of the app.
tom_catalog_explain() {
  local output=$1 name=$2 needed
  case "$output" in
    *"needs the internet, so nothing was changed"* | *"the AUR could not be reached"*)
      needed=$(tom_online_problem)
      printf 'offline\t%s' "${needed:-The AUR could not be reached. Try again later.}"
      ;;
    *"the AUR does not have"* | *"neither in the package lists nor in the AUR"* | *"of the AUR need each other"*)
      printf 'lists\t%s cannot be built any more: something is missing in the AUR.' "$name"
      ;;
    *"another version of "*" is needed than the one that is installed"*)
      printf 'lists\tThe AUR needs other versions of what is installed. Install the updates first, then try again.'
      ;;
    *"is not made for this kind of computer"*) printf 'platform\t%s has a package that is not made for this kind of computer.' "$name" ;;
    *"another package is being built from the AUR"*) printf 'busy\tAnother package is being built. Try again when it has finished.' ;;
    *"could not be built"*) printf 'build\tA package of %s could not be built from the AUR. That is a mistake there, or its servers are busy.' "$name" ;;
    *"building packages from the AUR needs"* | *"the account "*" that builds packages is missing"*)
      printf 'system\tThis computer cannot build packages from the AUR: %s.' "$(sed -n 's/^Error: //p' <<<"$output" | head -n 1)"
      ;;
    *"breaks dependency"*)
      needed=$(sed -n "s/^:: removing .* breaks dependency .* required by \(.*\)$/\1/p" <<<"$output" | LC_ALL=C sort -u | head -n 4 | tr '\n' ' ')
      needed=${needed% }
      printf 'needed\t%s is needed by %s, and so it stays.' "$name" "${needed// /, }"
      ;;
    *"unable to lock database"*)
      printf 'busy\tAnother program is installing or updating software. Try again when it has finished.'
      ;;
    *"target not found"* | *"could not find database"* | *"database file for"*"does not exist"*)
      printf 'lists\t%s is not in the package lists of this computer. They may be out of date: install the updates first.' "$name"
      ;;
    *"error: 404"* | *"error 404"*)
      printf 'lists\tThe package servers have a newer version by now. Install the updates first, then try again.'
      ;;
    *"failed retrieving file"* | *"Could not resolve host"* | *"failed to retrieve"*)
      case "$(tom_update_connectivity)" in
        none | limited) printf 'offline\tThis computer is offline. Connect it, then try again.' ;;
        portal) printf 'offline\tThis network wants you to sign in first.' ;;
        *) printf 'offline\tThe package servers could not be reached. Try again later.' ;;
      esac
      ;;
    *"not enough free disk space"*) printf 'space\tThere is not enough free space on the disk. Make some, then try again.' ;;
    *"PGP signature"* | *"corrupted package"* | *"unknown trust"*)
      printf 'trust\tA downloaded file could not be verified, so nothing was installed. Install the updates first, then try again.'
      ;;
    *"are in conflict"* | *"conflicting dependencies"* | *"exists in filesystem"*)
      printf 'conflict\t%s cannot be installed next to something that is already here.' "$name"
      ;;
    *"unable to satisfy dependency"* | *"could not satisfy dependencies"*)
      printf 'lists\tSomething that %s needs cannot be found. Install the updates first, then try again.' "$name"
      ;;
    *"did not provide desktop entry"* | *"invokes an installer"*)
      printf 'entry\tThe package of %s contains no app, so it was removed again. This is a mistake in the catalog.' "$name"
      ;;
    *"desktop entry"*"is missing"*) printf 'entry\t%s is installed, but its app is missing. Remove it, then install it again.' "$name" ;;
    *) printf 'failed\t' ;;
  esac
}

# Like tom_catalog_affected for an installation with packages of the AUR, of which
# there are $1. The repository of those is "aur", or "aur-build" for one that only
# building others needs. This asks the AUR.
tom_catalog_affected_aur() {
  local aur=$1 name listed=()
  shift
  tom_aur_resolve "$aur" || return 1
  while IFS= read -r name; do [[ -z $name ]] || listed+=("$name"); done \
    <<<"$(tom_lines_union "$(tom_lines_subtract "$(printf '%s\n' "$@")" "$aur")" "$TOM_AUR_RUN")"
  if ((${#listed[@]})); then
    LC_ALL=C pacman -Sp --needed --print-format '%n|%v|%s|%r' -- "${listed[@]}" || return 1
  fi
  awk -F '|' '{ print $1 "|" $2 "||" ($4 == "run" ? "aur" : "aur-build") }' <<<"$TOM_AUR_ROWS"
}

# Lines "name|version|bytes|repository" of the packages that would change.
tom_catalog_affected() {
  local verb=$1 aur=""
  shift
  [[ $verb != install ]] || aur=$(tom_aur_among "$(printf '%s\n' "$@")")
  if [[ -n $aur ]]; then
    tom_catalog_affected_aur "$aur" "$@"
    return
  fi
  case "$TOM_PACKAGE_BACKEND:$verb" in
    pacman:install) LC_ALL=C pacman -Sp --needed --print-format '%n|%v|%s|%r' -- "$@" ;;
    # Without --nosave, which cannot be combined with --print and changes
    # nothing in the list.
    pacman:remove) LC_ALL=C pacman -Rsp --print-format '%n|%v|%s|' -- "$@" ;;
    *) printf '%s|||\n' "$@" ;;
  esac
}

# The sum of the installed sizes that the package lists give, in bytes.
tom_catalog_unpacked() {
  local names=()
  while IFS='|' read -r name _ _ repository; do names+=("$repository/$name"); done <<<"$1"
  LC_ALL=C pacman -Si -- "${names[@]}" 2>/dev/null | awk '
    BEGIN { unit["B"] = 1; unit["KiB"] = 1024; unit["MiB"] = 1048576; unit["GiB"] = 1073741824 }
    /^Installed Size/ { sum += $(NF - 1) * unit[$NF]; found = 1 }
    END { if (found) printf "%.0f", sum }'
}

# What installing or removing an app changes, as JSON. `blocked` says why it
# cannot be done; `digest` stands for exactly this answer.
tom_catalog_plan() {
  local verb=$1 id=$2 package name installed here=0 rows="" kind="" message="" unpacked="" errors digest
  tom_app_exists "$id" || tom_die "there is no app '$id' in the catalog (run: tom catalog list)"
  package=$(tom_app_field "$id" package)
  name=$(tom_app_field "$id" name)
  tom_backend_validate_packages "$package" || return 1
  installed=$(tom_catalog_installed) || return 1
  ! tom_lines_contains "$installed" "$package" || here=1
  if [[ $(tom_app_field "$id" source) == aur ]]; then tom_aur_declare "$package"; fi
  message=$(tom_catalog_obstacle)
  if [[ -n $message ]]; then
    kind=system
  elif [[ $verb == install ]] && ((here)); then
    kind=state message="$name is already installed."
  elif [[ $verb == remove ]] && ((!here)); then
    kind=state message="$name is not installed."
  elif [[ $verb == install && $TOM_PACKAGE_BACKEND == pacman && $(tom_app_field "$id" offline) != true ]] &&
    message=$(tom_online_problem) && [[ -n $message ]]; then
    kind=offline
  else
    errors=$(mktemp) || return 1
    if ! rows=$(tom_catalog_affected "$verb" "$package" 2>"$errors") || [[ -z $rows ]]; then
      IFS=$'\t' read -r kind message <<<"$(tom_catalog_explain "$(cat "$errors")" "$name")"
      message=${message:-"The package manager could not say what would change."}
      rows=""
    fi
    rm -f "$errors"
  fi
  # Nobody knows the sizes of what is yet to be built.
  if [[ -n $rows && $TOM_PACKAGE_BACKEND == pacman && $verb == install && $rows != *"|aur"* ]]; then unpacked=$(tom_catalog_unpacked "$rows"); fi
  digest=$(printf '%s\n' "$verb" "$id" "$(cut -d '|' -f 1,2 <<<"$rows")" | cksum)
  jq -Rnc --arg verb "$verb" --arg id "$id" --arg name "$name" --arg package "$package" --arg kind "$kind" --arg message "$message" \
    --arg unpacked "$unpacked" --arg digest "${digest%% *}" --rawfile installed <(printf '%s\n' "$installed") '
    ($installed | split("\n") | map({(.): true}) | add) as $has
    | [inputs | select(. != "") | split("|") | {name: .[0], version: .[1], bytes: (.[2] | tonumber? // null), source: .[3],
        change: (if $verb == "remove" then "remove" elif $has[.[0]] then "update" else "add" end)}] as $all
    | [$all[] | select(.source | . == "aur" or . == "aur-build") | .name] as $built
    | [$all[] | select(.source != "aur-build")] as $packages
    | {kind: "app", verb: $verb, id: $id, name: $name, package: $package, digest: $digest,
      blocked: (if $kind == "" then null else {kind: $kind, message: $message} end),
      # The app first, then what comes or goes with it.
      packages: ($packages | sort_by(.name != $package, .name)), built: $built,
      download_bytes: (if $verb == "install" and $built == [] and ($packages | any(.bytes != null)) then [$packages[].bytes // 0] | add else null end),
      disk_bytes: (if $verb == "remove" then (if $packages | any(.bytes != null) then [$packages[].bytes // 0] | add else null end)
        else $unpacked | tonumber? // null end)}' <<<"$rows"
}

# --- one change at a time --------------------------------------------------------

# Hold the lock on descriptor 8 for as long as this process and what it started
# in the background live. Fails while someone else does.
tom_catalog_lock() {
  tom_update_has flock || tom_die "flock is not installed (package util-linux)"
  mkdir -p "${TOM_CATALOG_LOCK%/*}" && exec 8>>"$TOM_CATALOG_LOCK" && flock -w 1 8
}

# Write the state of the change: a jq object that is merged into the last one.
tom_catalog_note() {
  local staged
  TOM_CATALOG_STATE=$(jq -c --argjson change "$1" '. + $change' <<<"${TOM_CATALOG_STATE:-"{}"}") || return 1
  staged=$(mktemp "${TOM_CATALOG_JOB%/*}/.catalog-job.XXXXXX") || return 1
  if printf '%s\n' "$TOM_CATALOG_STATE" >"$staged" && mv -f "$staged" "$TOM_CATALOG_JOB"; then return 0; fi
  rm -f "$staged"
  return 1
}

# How far pacman is, by its output: {phase, step, steps, package}. Of files
# that are downloaded it reports only the start; $1 says how many there are,
# because some may have been downloaded before.
tom_catalog_progress() {
  awk -v downloads="$1" '
    function at(name) { phase = name; package = $2; sub(/\.\.\.$/, "", package) }
    /^Packages \([0-9]+\)/ { steps = substr($2, 2) + 0; step = files = 0 }
    # What a build prints can look like pacman, which also runs in between.
    /^building [^ ]+ from the AUR \([0-9]+ of [0-9]+\)\.\.\.$/ {
      phase = "building"; package = $2; step = substr($6, 2) + 0; steps = $8 + 0
    }
    phase == "building" { next }
    # The first thing that the engine of modules says.
    /^modules to add:|^resolving dependencies|^checking dependencies/ { phase = "preparing" }
    /^ [^ ]+ downloading\.\.\.$/ { phase = "downloading"; files++; package = $1 }
    /^(checking|loading) (keyring|package|for file|available)/ { phase = "checking"; package = "" }
    /^(installing|upgrading|reinstalling|downgrading) [^ ]+\.\.\.$/ { at("installing"); step++ }
    /^removing [^ ]+\.\.\.$/ { at("removing"); step++ }
    /^:: Running post-transaction hooks/ { phase = "finishing"; package = "" }
    END { if (phase) printf "{\"phase\":\"%s\",\"step\":%d,\"steps\":%d,\"package\":\"%s\"}\n", phase, (phase == "downloading" ? files : step), (phase == "downloading" ? downloads : steps), package }
  ' "$TOM_CATALOG_LOG" | jq -c . 2>/dev/null
}

# Make the change that the lock is held for, and leave its outcome in the file.
tom_catalog_run() {
  local what=$1 verb=$2 id=$3 name=$4 downloads=$5 change status=0 last="" now kind message command=()
  case "$TOM_PACKAGE_BACKEND:$what" in
    mock:app) command=(env TOM_PACKAGE_BACKEND=mock "$TOM_CATALOG_ROOT/bin/tom-app-$verb") ;;
    mock:module) command=(env TOM_PACKAGE_BACKEND=mock TOM_SERVICE_BACKEND="$TOM_SERVICE_BACKEND" "$TOM_CATALOG_ROOT/bin/tom-module-$verb") ;;
    *:app) command=("$TOM_CATALOG_ROOT/bin/tom-catalog-transact" "$verb") ;;
    *:module) command=("$TOM_CATALOG_ROOT/bin/tom-modules-transact" "$verb") ;;
  esac
  [[ -z $id ]] || command+=("$id")
  if [[ $TOM_PACKAGE_BACKEND == pacman ]] && ((EUID != 0)); then command=(pkexec "${command[@]}"); fi

  # Not pkexec itself: it becomes root, and then `kill -0` is refused as if it
  # had ended.
  (LC_ALL=C "${command[@]}" || exit "$?"; exit 0) >"$TOM_CATALOG_LOG" 2>&1 </dev/null &
  change=$!
  while kill -0 "$change" 2>/dev/null; do
    sleep 0.3
    now=$(tom_catalog_progress "$downloads") || now=""
    [[ -z $now || $now == "$last" ]] || tom_catalog_note "$now" || true
    last=$now
  done
  wait "$change" || status=$?

  now=$(tom_update_now)
  if ((status == 0)); then
    tom_catalog_note "$(jq -nc --arg now "$now" '{phase: "done", ended_at: $now}')"
    return
  fi
  # pkexec: 126 for a dialog that was closed; 127 if permission was denied or
  # nobody could be asked, which it does not tell apart.
  if [[ ${command[0]} == pkexec ]] && ((status == 126)); then
    tom_catalog_note "$(jq -nc --arg now "$now" '{phase: "cancelled", ended_at: $now}')"
    return "$TOM_CATALOG_CANCELLED"
  fi
  if [[ ${command[0]} == pkexec ]] && ((status == 127)); then
    kind=permission message="This needs the permission of an administrator, which was not given."
  else
    if [[ $what == module ]]; then
      message=$(tom_modules_explain "$(tom_aur_said "$(cat "$TOM_CATALOG_LOG")")" "$name" "")
    else
      message=$(tom_catalog_explain "$(tom_aur_said "$(cat "$TOM_CATALOG_LOG")")" "$name")
    fi
    IFS=$'\t' read -r kind message <<<"$message"
    message=${message:-"$name could not be $(tom_catalog_done "$verb")."}
  fi
  tom_catalog_note "$(jq -nc --arg now "$now" --arg kind "$kind" --arg message "$message" \
    --arg output "$(tail -n 40 "$TOM_CATALOG_LOG" | tail -c 6000)" \
    '{phase: "failed", ended_at: $now, problem: {kind: $kind, message: $message, output: $output}}')"
  return 1
}

# "installed", "removed", … for a verb.
tom_catalog_done() {
  case "$1" in install) echo installed ;; add) echo added ;; apply) echo repaired ;; *) echo removed ;; esac
}

# The last change, or null. One that nobody works on any more was cut off.
tom_catalog_status() {
  local job
  if ! job=$(jq -ce 'select(type == "object" and (.phase | type) == "string")' "$TOM_CATALOG_JOB" 2>/dev/null); then
    echo null
    return
  fi
  if jq -e '.ended_at == null' <<<"$job" >/dev/null && tom_catalog_lock; then
    # It may have ended since it was read.
    TOM_CATALOG_STATE=$(cat "$TOM_CATALOG_JOB")
    if jq -e '.ended_at == null' <<<"$TOM_CATALOG_STATE" >/dev/null; then
      tom_catalog_note "$(jq -nc --arg now "$(tom_update_now)" '{phase: "failed", ended_at: $now, problem: {kind: "interrupted", output: "",
        message: "This was interrupted, so it may be half done. Try again."}}')" || return 1
    fi
    job=$TOM_CATALOG_STATE
    exec 8>&-
  fi
  printf '%s\n' "$job"
}

# --- the commands ----------------------------------------------------------------

# Said before every change that builds something.
TOM_CATALOG_BUILT='def built: if (.built // []) == [] then empty else
  "Built on this computer from the AUR, whose packages anyone can offer and Arch does not check: \(.built | join(", "))" end;'
TOM_CATALOG_SIZE='def size: if . >= 1073741824 then "\(. / 107374182.4 | round / 10) GiB"
  elif . >= 1048576 then "\(. / 104857.6 | round / 10) MiB" else "\(. / 1024 | ceil) KiB" end;'

tom_catalog_describe() {
  jq -r "$TOM_CATALOG_SIZE$TOM_CATALOG_BUILT"'
    if .blocked then .blocked.message else
      "\(if .verb == "install" then "Install" else "Remove" end) \(.name):",
      (.packages[] | "  \({add: "+", update: "^", remove: "-"}[.change]) \(.name) \(.version)"), built,
      (if .download_bytes then "Download: \(.download_bytes | size)" else empty end),
      (if .disk_bytes then "\(if .verb == "install" then "Needs" else "Frees" end) on the disk: \(.disk_bytes | size)" else empty end) end'
}

# `tom catalog install` and `remove`, and with "module" as $1 `tom modules add`,
# `remove` and `apply`, of which the last takes no id.
tom_catalog_change() {
  local what=$1 verb=$2 id="" yes=0 background=0 expected="" plan answer downloads name usage status=0
  shift 2
  usage="tom $([[ $what == module ]] && echo modules || echo catalog) $verb"
  while (($#)); do
    case "$1" in
      --yes) yes=1 ;;
      --background) background=1 ;;
      --if-plan)
        (($# >= 2)) || tom_die "--if-plan needs a digest"
        expected=$2
        shift
        ;;
      -*) tom_die "${usage#tom }: unknown argument: $1" ;;
      *)
        [[ -z $id && $verb != apply ]] || tom_die "usage: $usage [--yes]$([[ $verb == apply ]] || echo " <id>")"
        id=$1
        ;;
    esac
    shift
  done
  [[ -n $id || $verb == apply ]] || tom_die "usage: $usage [--yes] <id>"
  if [[ $what == module ]]; then
    tom_modules_init
  else
    tom_catalog_init
    tom_app_catalog_load
  fi
  # Before looking, so that nothing changes between the answer and the change.
  tom_catalog_lock || tom_die "something else is being installed or removed. Try again when it has finished"
  if [[ $what == module ]]; then
    plan=$(tom_modules_plan "$verb" "$id") || exit 1
  else
    plan=$(tom_catalog_plan "$verb" "$id") || exit 1
  fi
  if [[ $(jq -r '.blocked != null' <<<"$plan") == true ]]; then tom_die "$(jq -r .blocked.message <<<"$plan")"; fi
  if [[ -n $expected && $expected != "$(jq -r .digest <<<"$plan")" ]]; then
    tom_die "what would change is different by now. Look at it again"
  fi
  if ((!background)); then
    if [[ $what == module ]]; then tom_modules_describe <<<"$plan"; else tom_catalog_describe <<<"$plan"; fi
  fi
  if ((!yes)); then
    [[ -t 0 ]] || tom_die "nothing was changed: add --yes to go on without being asked"
    read -r -p "Go on? [y/N] " answer
    [[ $answer == [yY]* ]] || exit "$TOM_CATALOG_CANCELLED"
  fi
  TOM_CATALOG_STATE="{}"
  tom_catalog_note "$(jq -c --arg now "$(tom_update_now)" --arg key "$$-$RANDOM" '
    {key: $key, kind, verb, id, name, phase: "waiting", step: 0, steps: (.packages | length), package: "", started_at: $now, ended_at: null, problem: null}' <<<"$plan")" ||
    tom_die "the state of the change could not be written"
  name=$(jq -r .name <<<"$plan")
  downloads=$(jq '[.packages[] | select((.bytes // 0) > 0)] | length' <<<"$plan")
  if ((background)); then
    # It goes on when the shell is reloaded, or the terminal is closed.
    (trap '' HUP; tom_catalog_run "$what" "$verb" "$id" "$name" "$downloads") </dev/null >/dev/null 2>&1 &
    return
  fi
  tom_catalog_run "$what" "$verb" "$id" "$name" "$downloads" || status=$?
  case "$status" in
    0) echo "$name $([[ $verb == apply ]] && echo are || echo is) $(tom_catalog_done "$verb")." ;;
    "$TOM_CATALOG_CANCELLED") echo "Nothing was changed." ;;
    *) echo "tom: $(jq -r .problem.message "$TOM_CATALOG_JOB") (output: $TOM_CATALOG_LOG)" >&2 ;;
  esac
  return "$status"
}
