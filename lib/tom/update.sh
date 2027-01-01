#!/bin/bash
# Updates, recovery and their state. Checking is read-only and asks
# checkupdates; applying runs a guarded pipeline (snapshot, pacman, one-time
# migrations, restart prompt) behind mockable PATH/backend seams; rollback
# restores a pre-update snapshot through snapper. Tests stub pacman, snapper
# and checkupdates and never touch the real system.

# shellcheck shell=bash

TOM_UPDATE_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=common.sh
source "$TOM_UPDATE_LIB/common.sh"
# shellcheck source=theme-files.sh
source "$TOM_UPDATE_LIB/theme-files.sh"
# shellcheck source=i18n.sh
source "$TOM_UPDATE_LIB/i18n.sh"
# shellcheck source=online.sh
source "$TOM_UPDATE_LIB/online.sh"

# Exit status of a check that could not reach the package servers.
TOM_UPDATE_OFFLINE=2
TOM_UPDATE_NO_CHECK='{"checked_at": null, "tried_at": null, "problem": null, "packages": []}'
TOM_UPDATE_SNAPSHOT_DESCRIPTION="Tom: before update"

tom_update_init() {
  tom_user_paths_init
  TOM_UPDATE_ROOT=$(cd -- "$TOM_UPDATE_LIB/../.." && pwd)
  # Also read by the shell for the number in the Action Center.
  TOM_UPDATE_RECORD=$TOM_STATE_HOME/tom/updates.json
  TOM_UPDATE_RUN_RECORD=$TOM_STATE_HOME/tom/update-run.json
  TOM_UPDATE_ROLLBACK_RECORD=$TOM_STATE_HOME/tom/update-rollback.json
  TOM_UPDATE_MIGRATIONS_RECORD=$TOM_STATE_HOME/tom/migrations.json
  # The snapper configuration of the system's root and the snapper binary seam.
  TOM_UPDATE_SNAPPER=${TOM_SNAPPER_CONFIG:-root}
  TOM_UPDATE_SNAPPER_BIN=${TOM_UPDATE_SNAPPER_BIN:-snapper}
  # Seams for fixtures and explicit backends.
  TOM_UPDATE_PACMAN=${TOM_UPDATE_PACMAN:-pacman}
  TOM_UPDATE_PACMAN_LOCK=${TOM_UPDATE_PACMAN_LOCK:-/var/lib/pacman/db.lck}
  TOM_UPDATE_SNAPSHOT_BACKEND=${TOM_UPDATE_SNAPSHOT_BACKEND:-snapper}
  # Installed systems always start the subvolume @ and have their kernels on the
  # ESP, which `snapper rollback` does not know about.
  TOM_UPDATE_BOOT_STATE=${TOM_UPDATE_BOOT_STATE:-/var/lib/tom/boot-chain.json}
  TOM_UPDATE_ROLLBACK_TOOL=${TOM_UPDATE_ROLLBACK_TOOL:-$TOM_UPDATE_ROOT/bin/tom-boot-rollback}
  TOM_UPDATE_MIGRATIONS_DIR=${TOM_UPDATE_MIGRATIONS_DIR:-/usr/lib/tom/migrations}
  tom_i18n_init
}

tom_update_has() { command -v "$1" >/dev/null 2>&1; }

tom_update_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

tom_update_atomic_write() { # <file> <json>
  local file=$1 content=$2 dir staged
  jq -e . >/dev/null 2>&1 <<<"$content" || return 1
  dir=${file%/*}
  mkdir -p "$dir" || return 1
  staged=$(mktemp "$dir/.${file##*/}.XXXXXX") || return 1
  if printf '%s\n' "$content" >"$staged" && mv -f "$staged" "$file"; then
    return 0
  fi
  rm -f "$staged"
  return 1
}

tom_update_read_optional() { # <file>
  local file=$1
  if [[ -f $file ]] && jq -e 'type == "object"' "$file" >/dev/null 2>&1; then
    jq -c . "$file"
  else
    printf 'null\n'
  fi
}

# The record of the last check. A missing or damaged one means "never".
tom_update_read() {
  local record
  if record=$(jq -ce --argjson none "$TOM_UPDATE_NO_CHECK" '
    select(type == "object" and (.packages | type) == "array")
    | $none + {checked_at, tried_at, problem}
    | .packages = []' "$TOM_UPDATE_RECORD" 2>/dev/null) && [[ -n $record ]]; then
    jq -c --argjson record "$record" '$record + {packages: [.packages[] | select(type == "object" and (.name | type) == "string")]}' \
      "$TOM_UPDATE_RECORD" 2>/dev/null && return
  fi
  jq -nc "$TOM_UPDATE_NO_CHECK"
}

tom_update_write() {
  local dir=${TOM_UPDATE_RECORD%/*} staged
  mkdir -p "$dir" && staged=$(mktemp "$dir/.updates.XXXXXX") || return 1
  # Packages that are held back are listed, but not offered.
  if jq '{count: ([.packages[] | select(.held | not)] | length)} + .' <<<"$1" >"$staged" && mv -f "$staged" "$TOM_UPDATE_RECORD"; then
    return 0
  fi
  rm -f "$staged"
  return 1
}

# Leave out what has been installed, or removed, since the check.
tom_update_pending() {
  local record=$1 installed
  if ! tom_update_has pacman || ! installed=$(LC_ALL=C pacman -Q 2>/dev/null) || [[ -z $installed ]]; then
    printf '%s\n' "$record"
    return
  fi
  jq -c --rawfile installed <(printf '%s\n' "$installed") '
    ($installed | split("\n") | map(split(" ") | select(length == 2) | {(.[0]): .[1]}) | add // {}) as $now
    | .packages |= map(select(.from == $now[.name]))' <<<"$record"
}

tom_update_connectivity() { tom_online_state; }

# --- channel ------------------------------------------------------------------

tom_update_channel_get() {
  local channel=""
  channel=$("$TOM_UPDATE_ROOT/bin/tom-settings-get" updates.channel 2>/dev/null) || channel=""
  [[ -n $channel ]] || channel=stable
  printf '%s' "$channel"
}

tom_update_channel_valid() {
  case "${1:-}" in
    stable | edge | dev) return 0 ;;
    *) return 1 ;;
  esac
}

tom_update_tom_conf_path() {
  if [[ -n ${TOM_UPDATE_TOM_CONF:-} ]]; then
    printf '%s' "$TOM_UPDATE_TOM_CONF"
  elif (( EUID != 0 )) && [[ -n ${TOM_TARGET_ROOT:-} ]]; then
    printf '%s/etc/pacman.d/tom.conf' "${TOM_TARGET_ROOT%/}"
  else
    printf '%s' "/etc/pacman.d/tom.conf"
  fi
}

tom_update_channel_used() {
  local conf channel
  conf=$(tom_update_tom_conf_path)
  channel=$(tom_update_channel_get)
  [[ -r $conf ]] || return 1
  grep -Eq "^[[:space:]]*Server[[:space:]]*=.*/${channel}/(\\\$arch|[^[:space:]]+)([[:space:]]|$)" "$conf"
}

tom_update_channel_set() {
  local channel=$1 conf tmp
  if ! tom_update_channel_valid "$channel"; then
    echo "tom: $(tom_i18n_t update.channel.invalid channel="${channel:-}")" >&2
    return 1
  fi
  "$TOM_UPDATE_ROOT/bin/tom-settings-set" updates.channel "$channel" >/dev/null
  conf=$(tom_update_tom_conf_path)
  [[ -f $conf ]] || return 0
  if [[ ! -w $conf ]]; then
    echo "tom: warning: cannot rewrite $conf; run as root to switch the package repository channel" >&2
    return 0
  fi
  tmp=$(mktemp "${conf%/*}/.tom.conf.XXXXXX") || return 1
  if sed -E "s#(^[[:space:]]*Server[[:space:]]*=[[:space:]]*[^[:space:]]*/)(stable|edge|dev)(/)#\\1${channel}\\3#" "$conf" >"$tmp" \
    && mv -f "$tmp" "$conf"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Ask the package servers. checkupdates works on a copy of the package lists,
# so this needs no administrator and leaves the system's own lists alone.
tom_update_check() {
  local record previous found="" errors status=0 kind message limit=()
  previous=$(tom_update_read)
  if ! tom_update_has checkupdates; then
    kind=tool
    message=$(tom_i18n_t update.check.need_checkupdates)
  else
    errors=$(mktemp) || return 1
    ! tom_update_has timeout || limit=(timeout 180)
    found=$(LC_ALL=C ${limit[@]+"${limit[@]}"} checkupdates 2>"$errors") || status=$?
    # 0: updates; 2: none; anything else: no answer.
    if ((status == 0 || status == 2)); then
      kind=""
    else
      case "$(tom_update_connectivity)" in
        none | limited)
          kind=offline
          message=$(tom_i18n_t update.check.offline)
          ;;
        portal)
          kind=offline
          message=$(tom_i18n_t update.check.portal)
          ;;
        *)
          kind=failed
          message=$(sed -n 's/^\(==> \)\{0,1\}ERROR: //p; s/^error: //p' "$errors" | head -n 1)
          # Seen on Arch: checkupdates needs it, but does not install it.
          if [[ $message == *fakeroot* ]]; then
            kind=tool
            message=$(tom_i18n_t update.check.need_fakeroot)
          fi
          if ((status == 124)); then
            message=$(tom_i18n_t update.check.timeout)
          fi
          [[ -n $message ]] || message=$(tom_i18n_t update.check.failed)
          ;;
      esac
    fi
    rm -f "$errors"
  fi
  if [[ -z $kind ]]; then
    record=$(jq -Rnc --arg now "$(tom_update_now)" '
      {checked_at: $now, tried_at: $now, problem: null, packages: [
        inputs | capture("^(?<name>[^ ]+) (?<from>[^ ]+) -> (?<to>[^ ]+)(?<held> \\[ignored\\])?$")
        | .held = (.held != null)]}' <<<"$found") || return 1
    tom_update_write "$record"
    return
  fi
  # What was found before stays true enough to keep.
  record=$(jq -c --arg now "$(tom_update_now)" --arg kind "$kind" --arg message "$message" \
    '. + {tried_at: $now, problem: {kind: $kind, message: $message}}' <<<"$previous") || return 1
  tom_update_write "$record" || return 1
  echo "tom: $message" >&2
  [[ $kind != offline ]] || return "$TOM_UPDATE_OFFLINE"
  return 1
}

# How Tom itself got here: a package, a git checkout, or loose files.
tom_update_source() {
  local version kind=files owner="" branch="" commit="" changed=false
  version=$(cat "$TOM_UPDATE_ROOT/VERSION" 2>/dev/null) || version=""
  if tom_update_has pacman && owner=$(LC_ALL=C pacman -Qoq "$TOM_UPDATE_ROOT/bin/tom" 2>/dev/null) && [[ -n $owner ]]; then
    kind=package
    owner=${owner%%$'\n'*}
    version=$(LC_ALL=C pacman -Q "$owner" 2>/dev/null) && version=${version#* }
  elif [[ -e $TOM_UPDATE_ROOT/.git ]] && tom_update_has git && commit=$(git -C "$TOM_UPDATE_ROOT" rev-parse --short HEAD 2>/dev/null); then
    kind=checkout owner=""
    branch=$(git -C "$TOM_UPDATE_ROOT" symbolic-ref --short -q HEAD) || branch=""
    [[ -z $(git -C "$TOM_UPDATE_ROOT" --no-optional-locks status --porcelain 2>/dev/null | head -n 1) ]] || changed=true
  fi
  jq -nc --arg kind "$kind" --arg version "$version" --arg package "$owner" --arg branch "$branch" --arg commit "$commit" --argjson changed "$changed" '
    def known: if . == "" then null else . end;
    {kind: $kind, version: ($version | known), package: ($package | known), branch: ($branch | known), commit: ($commit | known), changed: $changed}'
}

# Snapshots, newest first; or why there are none to see. `configured` says that
# there may be some all the same.
tom_update_snapshots() {
  local list problem
  if ! tom_update_has "$TOM_UPDATE_SNAPPER_BIN"; then
    jq -nc --arg reason "$(tom_i18n_t update.snapshots.no_snapper)" \
      '{available: false, reason: $reason, list: []}'
  elif ! list=$(LC_ALL=C "$TOM_UPDATE_SNAPPER_BIN" --jsonout -c "$TOM_UPDATE_SNAPPER" list --columns number,date,description,pre-number,type 2>&1); then
    problem=${list%%$'\n'*}
    # Snapper keeps its lists from users who are not named in its configuration.
    if [[ $problem =~ [Pp]ermission ]]; then
      jq -nc --arg reason "$(tom_i18n_t update.snapshots.no_permission)" \
        '{available: false, configured: true, list: [], reason: $reason}'
    elif [[ $problem =~ [Cc]onfig ]]; then
      jq -nc --arg reason "$(tom_i18n_t update.snapshots.no_config)" \
        '{available: false, list: [], reason: $reason}'
    else
      jq -nc --arg reason "$(tom_i18n_t update.snapshots.unreadable problem="$problem")" \
        '{available: false, list: [], reason: $reason}'
    fi
  else
    # Number 0 is the running system.
    jq -c --arg config "$TOM_UPDATE_SNAPPER" \
      '{available: true, reason: null, list: (.[$config] // []
        | map(select(.number > 0) | {number, date, description: (.description // ""), type})
        | sort_by(-.number))}' <<<"$list" 2>/dev/null ||
      jq -nc --arg reason "$(tom_i18n_t update.snapshots.unreadable_generic)" \
        '{available: false, reason: $reason, list: []}'
  fi
}

# Take a pre-update snapshot through the mockable backend seam. Prints the
# snapshot number (or id) on stdout; errors are plain and leave no mutation.
tom_update_snapshot_create() {
  local description=$1 out err problem backend=${TOM_UPDATE_SNAPSHOT_BACKEND:-snapper}
  case "$backend" in
    snapper)
      if ! tom_update_has "$TOM_UPDATE_SNAPPER_BIN"; then
        echo "tom: $(tom_i18n_t update.apply.err_snapshot_missing_tool)" >&2
        return 1
      fi
      err=$(mktemp) || return 1
      if ! out=$(LC_ALL=C "$TOM_UPDATE_SNAPPER_BIN" -c "$TOM_UPDATE_SNAPPER" create -d "$description" --print-number \
        --cleanup-algorithm number --userdata important=yes 2>"$err"); then
        problem=$(sed -n '/./{p;q;}' "$err")
        rm -f "$err"
        [[ -n $problem ]] || problem="snapper create failed"
        echo "tom: $(tom_i18n_t update.apply.err_snapshot_failed problem="$problem")" >&2
        return 1
      fi
      rm -f "$err"
      out=${out//[[:space:]]/}
      if [[ ! $out =~ ^[0-9]+$ || $out == 0 ]]; then
        echo "tom: $(tom_i18n_t update.apply.err_snapshot_no_number)" >&2
        return 1
      fi
      printf '%s\n' "$out"
      ;;
    btrfs)
      if ! tom_update_has btrfs; then
        echo "tom: $(tom_i18n_t update.apply.err_snapshot_missing_btrfs)" >&2
        return 1
      fi
      local source=${TOM_UPDATE_BTRFS_SOURCE:-/} dest=${TOM_UPDATE_BTRFS_DEST:-}
      if [[ -z $dest ]]; then
        echo "tom: $(tom_i18n_t update.apply.err_snapshot_btrfs_dest)" >&2
        return 1
      fi
      err=$(mktemp) || return 1
      if ! LC_ALL=C btrfs subvolume snapshot -r "$source" "$dest" 2>"$err"; then
        problem=$(sed -n '/./{p;q;}' "$err")
        rm -f "$err"
        [[ -n $problem ]] || problem="btrfs snapshot failed"
        echo "tom: $(tom_i18n_t update.apply.err_snapshot_failed problem="$problem")" >&2
        return 1
      fi
      rm -f "$err"
      printf 'btrfs:%s\n' "$dest"
      ;;
    *)
      echo "tom: $(tom_i18n_t update.apply.err_snapshot_backend backend="$backend")" >&2
      return 1
      ;;
  esac
}

# One-time migrations under TOM_UPDATE_MIGRATIONS_DIR (*.sh, sorted). Each id
# is recorded in the user's migrations.json only after it succeeds.
tom_update_migrations_pending() {
  local path id applied=$1
  [[ -d $TOM_UPDATE_MIGRATIONS_DIR ]] || return 0
  while IFS= read -r path; do
    [[ -f $path ]] || continue
    id=${path##*/}
    jq -e --arg id "$id" '. + {} | has($id)' <<<"$applied" >/dev/null 2>&1 && continue
    printf '%s\n' "$id"
  done < <(find "$TOM_UPDATE_MIGRATIONS_DIR" -maxdepth 1 -type f -name '*.sh' -print | LC_ALL=C sort)
}

tom_update_migrations_applied() {
  local file=$TOM_UPDATE_MIGRATIONS_RECORD
  if [[ -f $file ]] && jq -e 'type == "object" and (.applied | type) == "object"' "$file" >/dev/null 2>&1; then
    jq -c '.applied' "$file"
  else
    printf '{}\n'
  fi
}

tom_update_migrations_run() {
  local from=${1:-} channel=${2:-stable} dir=$TOM_UPDATE_MIGRATIONS_DIR path id out problem now applied state
  TOM_UPDATE_RAN_MIGRATIONS=()
  TOM_UPDATE_MIGRATION_FAILURE_ID=""
  TOM_UPDATE_MIGRATION_FAILURE_PROBLEM=""
  applied=$(tom_update_migrations_applied)
  [[ -d $dir ]] || return 0
  while IFS= read -r path; do
    [[ -f $path ]] || continue
    id=${path##*/}
    if jq -e --arg id "$id" 'has($id)' <<<"$applied" >/dev/null 2>&1; then
      continue
    fi
    if ! out=$(TOM_UPDATE_MIGRATION=$id TOM_UPDATE_FROM=$from TOM_UPDATE_CHANNEL=$channel \
      TOM_UPDATE_ROOT=$TOM_UPDATE_ROOT \
      TOM_MIGRATION_ROOT=${TOM_MIGRATION_ROOT:-/} TOM_STATE_HOME=$TOM_STATE_HOME \
      bash "$path" 2>&1); then
      problem=$(printf '%s\n' "$out" | sed -n '/./{p;q;}')
      [[ -n $problem ]] || problem="migration script failed"
      TOM_UPDATE_MIGRATION_FAILURE_ID=$id
      TOM_UPDATE_MIGRATION_FAILURE_PROBLEM=$problem
      return 1
    fi
    now=$(tom_update_now)
    applied=$(jq -c --arg id "$id" --arg now "$now" '. + {($id): $now}' <<<"$applied") || return 1
    state=$(jq -nc --argjson applied "$applied" '{version: 1, applied: $applied}') || return 1
    tom_update_atomic_write "$TOM_UPDATE_MIGRATIONS_RECORD" "$state" || return 1
    TOM_UPDATE_RAN_MIGRATIONS+=("$id")
  done < <(find "$dir" -maxdepth 1 -type f -name '*.sh' -print | LC_ALL=C sort)
  return 0
}

# Which packages mean a restart or a new login, from a record with packages.
tom_update_restart_json() {
  local packages_json=$1
  jq -c '
    def named($pattern): [.packages[] | select(.held | not) | .name | select(test($pattern))];
    (named("^(linux(-(lts|zen|hardened|rt|rt-lts|aarch64|rpi|asahi))?|linux-firmware.*|systemd|glibc|.*-ucode|nvidia.*|mesa|dbus.*|tom-boot|tom-hw)$")) as $computer
    | (named("^(hyprland|quickshell|qt6-(base|declarative|wayland)|aquamarine|tom|tom-desktop|tom-settings)$")) as $session
    | if ($computer | length) > 0 then {kind: "computer", packages: $computer}
      elif ($session | length) > 0 then {kind: "session", packages: $session}
      else {kind: "none", packages: []} end' <<<"$packages_json"
}

tom_update_restart_line() { # <restart-json>
  local restart=$1 kind packages
  kind=$(jq -r .kind <<<"$restart")
  packages=$(jq -r '.packages | join(", ")' <<<"$restart")
  case "$kind" in
    computer) tom_i18n_t update.plan.restart_computer packages="$packages" ;;
    session) tom_i18n_t update.plan.restart_session packages="$packages" ;;
    *) tom_i18n_t update.plan.restart_none ;;
  esac
}

# Everything the commands and the Settings page show.
tom_update_status() {
  local record channel snapshots source stored base restart plan count
  local last_update last_rollback snapshot_step install_step restart_step
  stored=$(tom_update_read)
  record=$(tom_update_pending "$stored") || return 1
  # The number in the Action Center must not count what is installed by now.
  [[ $(jq -c .packages <<<"$stored") == "$(jq -c .packages <<<"$record")" ]] || tom_update_write "$record" || return 1
  channel=$(tom_update_channel_get)
  snapshots=$(tom_update_snapshots) || return 1
  source=$(tom_update_source) || return 1
  restart=$(tom_update_restart_json "$record")
  last_update=$(tom_update_read_optional "$TOM_UPDATE_RUN_RECORD")
  last_rollback=$(tom_update_read_optional "$TOM_UPDATE_ROLLBACK_RECORD")
  base=$(jq -n --argjson record "$record" --arg channel "$channel" --argjson snapshots "$snapshots" \
    --argjson source "$source" --argjson restart "$restart" --argjson last_update "$last_update" \
    --argjson last_rollback "$last_rollback" \
    --argjson channel_used "$(tom_update_channel_used && echo true || echo false)" \
    --argjson can_check "$(tom_update_has checkupdates && echo true || echo false)" '
    ([$record.packages[] | select(.held | not)] | length) as $count
    | {
      channel: (if $channel == "" then null else $channel end),
      channel_used: $channel_used,
      source: $source,
      can_check: $can_check,
      count: $count,
      checked_at: $record.checked_at, tried_at: $record.tried_at, problem: $record.problem,
      packages: $record.packages,
      snapshots: $snapshots,
      can_install: true, can_restore: true,
      restart: $restart,
      last_update: $last_update,
      last_rollback: $last_rollback
    }') || return 1
  count=$(jq -r .count <<<"$base")
  if ((count == 0)); then
    plan='[]'
  else
    if [[ $(jq -r '.snapshots.available or (.snapshots.configured // false)' <<<"$base") == true ]]; then
      snapshot_step=$(tom_i18n_t update.plan.snapshot)
    else
      snapshot_step=$(tom_i18n_t update.plan.snapshot_unavailable reason="$(jq -r '.snapshots.reason // ""' <<<"$base")")
    fi
    if ((count == 1)); then
      install_step=$(tom_i18n_t update.plan.install_one)
    else
      install_step=$(tom_i18n_t update.plan.install_many count="$count")
    fi
    restart_step=$(tom_update_restart_line "$restart")
    plan=$(jq -nc --arg a "$snapshot_step" --arg b "$install_step" --arg c "$restart_step" '[$a, $b, $c]')
  fi
  jq -c --argjson plan "$plan" '. + {plan: $plan}' <<<"$base"
}

# What going back to a snapshot would touch.
tom_update_rollback_preview() {
  local number=$1 snapshots snapshot changes reason
  snapshots=$(tom_update_snapshots) || return 1
  if [[ $(jq -r .available <<<"$snapshots") != true ]]; then
    reason=$(jq -r .reason <<<"$snapshots")
    tom_warn "$reason"
    return 1
  fi
  if ! snapshot=$(jq -ce --argjson number "$number" '.list[] | select(.number == $number)' <<<"$snapshots"); then
    echo "tom: $(tom_i18n_t update.rollback.no_snapshot number="$number")" >&2
    return 1
  fi
  if ! changes=$(LC_ALL=C "$TOM_UPDATE_SNAPPER_BIN" -c "$TOM_UPDATE_SNAPPER" status "$number..0" 2>&1); then
    echo "tom: $(tom_i18n_t update.rollback.compare_failed number="$number" problem="${changes%%$'\n'*}")" >&2
    return 1
  fi
  jq -Rn --argjson snapshot "$snapshot" '
    # Each line is a list of marks and a path: + new, - gone, anything else changed.
    reduce (inputs | select(test("^[^ ]+ /"))) as $line ({added: 0, removed: 0, changed: 0};
      if $line[0:1] == "+" then .added += 1 elif $line[0:1] == "-" then .removed += 1 else .changed += 1 end)
    | {snapshot: $snapshot, files: .}' <<<"$changes"
}

# Restore the filesystem to a snapshot through snapper. Requires --yes from
# the caller (Settings asks first; scripts pass it explicitly).
tom_update_rollback_apply() {
  local number=$1 snapshots reason err problem now state result undo=null
  local command=("$TOM_UPDATE_SNAPPER_BIN" -c "$TOM_UPDATE_SNAPPER" rollback "$number")
  snapshots=$(tom_update_snapshots) || return 1
  if [[ $(jq -r .available <<<"$snapshots") != true ]]; then
    reason=$(jq -r .reason <<<"$snapshots")
    echo "tom: $reason" >&2
    return 1
  fi
  if ! jq -e --argjson number "$number" '.list[] | select(.number == $number)' <<<"$snapshots" >/dev/null 2>&1; then
    echo "tom: $(tom_i18n_t update.rollback.no_snapshot number="$number")" >&2
    return 1
  fi
  if ! tom_update_has "$TOM_UPDATE_SNAPPER_BIN"; then
    echo "tom: $(tom_i18n_t update.rollback.backend_unavailable)" >&2
    return 1
  fi
  err=$(mktemp) || return 1
  now=$(tom_update_now)
  [[ ! -f $TOM_UPDATE_BOOT_STATE ]] ||
    command=("$TOM_UPDATE_ROLLBACK_TOOL" --config "$TOM_UPDATE_SNAPPER" "$number")
  if ! result=$(LC_ALL=C "${command[@]}" 2>"$err"); then
    # The tool also shows the output of the programs it runs.
    problem=$(sed -n 's/^tom-boot-rollback: //p' "$err")
    [[ -n $problem ]] || problem=$(sed -n '/./{p;q;}' "$err")
    sed -n 's/^warning: /tom: /p' "$err" >&2
    rm -f "$err"
    [[ -n $problem ]] || problem="snapper rollback failed"
    state=$(jq -nc --arg now "$now" --argjson number "$number" --arg problem "$problem" \
      '{at: $now, snapshot: $number, status: "failed", error: $problem}') || return 1
    tom_update_atomic_write "$TOM_UPDATE_ROLLBACK_RECORD" "$state" || return 1
    echo "tom: $(tom_i18n_t update.rollback.backend_failed number="$number" problem="$problem")" >&2
    return 1
  fi
  rm -f "$err"
  # Number of the snapshot that undoes this; snapper itself does not name it.
  undo=$(jq -ce '.undo | numbers' <<<"$result" 2>/dev/null) || undo=null
  state=$(jq -nc --arg now "$now" --argjson number "$number" --argjson undo "$undo" \
    '{at: $now, snapshot: $number, undo: $undo, status: "ok", error: null}') || return 1
  tom_update_atomic_write "$TOM_UPDATE_ROLLBACK_RECORD" "$state" || return 1
}

# Guard + snapshot + pacman + migrations + restart prompt. The package and
# snapshot programs are PATH seams; callers never use this on the host in tests.
tom_update_apply() { # <json 0|1> [skip-dry? no: called only for real apply]
  local json=${1:-0}
  local status channel count rest held_names held_display snapshot snapshot_json started finished errors problem
  local restart restart_line run_state applied_list done_msg migrations_msg
  local TOM_UPDATE_RAN_MIGRATIONS=()
  emit() {
    if ((json)); then
      printf '%s\n' "$*" >&2
    else
      printf '%s\n' "$*"
    fi
  }
  fail_apply() {
    local err=$1 step=${2:-preflight} snap=${3:-null}
    echo "tom: $err" >&2
    run_state=$(jq -nc --arg started "$started" --arg finished "$(tom_update_now)" \
      --arg channel "$channel" --argjson snapshot "$snap" --arg step "$step" --arg error "$err" \
      '{status: "failed", step: $step, error: $error, started_at: $started, finished_at: $finished,
        channel: $channel, snapshot: $snapshot, packages: 0, migrations: [], restart: {kind: "none", packages: []}}') ||
      return 1
    tom_update_atomic_write "$TOM_UPDATE_RUN_RECORD" "$run_state" || true
    return 1
  }
  started=$(tom_update_now)
  channel=$(tom_update_channel_get)
  if ! tom_update_channel_valid "$channel"; then
    fail_apply "$(tom_i18n_t update.apply.err_channel_invalid channel="${channel:-}")" channel || return 1
    return 1
  fi
  # Preflight guard: pacman present, no lock, online; nothing mutates yet.
  if ! tom_update_has "$TOM_UPDATE_PACMAN"; then
    fail_apply "$(tom_i18n_t update.apply.err_pacman_missing)" guard || return 1
    return 1
  fi
  if [[ -e $TOM_UPDATE_PACMAN_LOCK ]]; then
    fail_apply "$(tom_i18n_t update.apply.err_lock lock="$TOM_UPDATE_PACMAN_LOCK")" guard || return 1
    return 1
  fi
  case "$(tom_update_connectivity)" in
    none | limited)
      fail_apply "$(tom_i18n_t update.apply.err_offline)" guard || return 1
      return 1
      ;;
    portal)
      fail_apply "$(tom_i18n_t update.apply.err_portal)" guard || return 1
      return 1
      ;;
  esac
  status=$(tom_update_status) || return 1
  # One-click update: if nothing was checked yet, ask before snapshotting.
  if [[ $(jq -r '.checked_at == null' <<<"$status") == true ]]; then
    tom_update_check >/dev/null 2>&1 || true
    status=$(tom_update_status) || return 1
    # Without an answer there may well be something to do.
    if [[ $(jq -r '.checked_at == null' <<<"$status") == true ]]; then
      problem=$(tom_update_read | jq -r '.problem.message // empty')
      fail_apply "${problem:-$(tom_i18n_t update.check.failed)}" check || return 1
    fi
  fi
  count=$(jq -r .count <<<"$status")
  if ((count == 0)); then
    if ((json)); then
      jq -nc --arg now "$(tom_update_now)" --arg channel "$channel" \
        '{ok: true, nothing_to_do: true, at: $now, channel: $channel, packages: 0}' 
    else
      tom_i18n_t update.apply.nothing
    fi
    return 0
  fi
  rest=$(jq -c '{packages: [.packages[] | select(.held | not)]}' <<<"$status")
  restart=$(tom_update_restart_json "$rest")
  held_names=$(jq -r '[.packages[] | select(.held) | .name] | join(",")' <<<"$status")
  held_display=$(jq -r '[.packages[] | select(.held) | .name] | join(", ")' <<<"$status")
  if [[ -n $held_names ]]; then
    emit "$(tom_i18n_t update.apply.held_skipped packages="$held_display")"
  fi
  # Snapshot first; a failure stops before any package changes.
  if ! snapshot=$(tom_update_snapshot_create "$TOM_UPDATE_SNAPSHOT_DESCRIPTION" 2>&1); then
    fail_apply "${snapshot:-snapshot failed}" snapshot || return 1
    return 1
  fi
  snapshot_json=$(jq -nc --arg s "$snapshot" 'if ($s | test("^[0-9]+$")) then ($s | tonumber) else $s end')
  emit "$(tom_i18n_t update.apply.snapshot_taken snapshot="$snapshot")"
  emit "$(tom_i18n_t update.apply.installing channel="$channel")"
  # Apply packages through the pacman seam; held packages stay out.
  local pacman_args=(-Syu --noconfirm)
  if [[ -n $held_names ]]; then
    pacman_args+=(--ignore "$held_names")
  fi
  errors=$(mktemp) || return 1
  if ! TOM_UPDATE_CHANNEL=$channel LC_ALL=C "$TOM_UPDATE_PACMAN" "${pacman_args[@]}" 2>"$errors"; then
    problem=$(sed -n '/./{p;q;}' "$errors")
    rm -f "$errors"
    [[ -n $problem ]] || problem="pacman exited with an error"
    fail_apply "$(tom_i18n_t update.apply.err_pacman_failed problem="$problem")" pacman "$snapshot_json" || true
    echo "tom: $(tom_i18n_t update.apply.rollback_hint snapshot="$snapshot")" >&2
    return 1
  fi
  rm -f "$errors"
  # pacman succeeds even if the new kernel could not be made ready to start.
  # The previous one starts then, but its modules went with the old package.
  if [[ $(jq -r '.pending' "$TOM_UPDATE_BOOT_STATE" 2>/dev/null) == true ]]; then
    fail_apply "$(tom_i18n_t update.apply.err_boot)" boot "$snapshot_json" || true
    echo "tom: $(tom_i18n_t update.apply.rollback_hint snapshot="$snapshot")" >&2
    return 1
  fi
  # One-time migrations; a failure leaves prior applied markers and stops.
  if ! tom_update_migrations_run "$(jq -r '.source.version // ""' <<<"$status")" "$channel"; then
    fail_apply "$(tom_i18n_t update.apply.err_migration_failed id="$TOM_UPDATE_MIGRATION_FAILURE_ID" problem="$TOM_UPDATE_MIGRATION_FAILURE_PROBLEM")" \
      migrations "$snapshot_json" || true
    echo "tom: $(tom_i18n_t update.apply.rollback_hint snapshot="$snapshot")" >&2
    return 1
  fi
  applied_list=$(printf '%s\n' ${TOM_UPDATE_RAN_MIGRATIONS[@]+"${TOM_UPDATE_RAN_MIGRATIONS[@]}"} | jq -Rnc '[inputs] | map(select(length > 0))')
  finished=$(tom_update_now)
  run_state=$(jq -nc --arg started "$started" --arg finished "$finished" --arg channel "$channel" \
    --argjson snapshot "$snapshot_json" --argjson count "$count" --argjson restart "$restart" \
    --argjson migrations "$applied_list" '
    {status: "ok", step: "done", error: null, started_at: $started, finished_at: $finished,
     channel: $channel, snapshot: $snapshot, packages: $count, migrations: $migrations,
     restart: $restart}') || return 1
  tom_update_atomic_write "$TOM_UPDATE_RUN_RECORD" "$run_state" || return 1
  if ((count == 1)); then
    done_msg=$(tom_i18n_t update.apply.done_one channel="$channel")
  else
    done_msg=$(tom_i18n_t update.apply.done_many count="$count" channel="$channel")
  fi
  if [[ $applied_list == '[]' ]]; then
    migrations_msg=$(tom_i18n_t update.apply.migrations_none)
  else
    migrations_msg=$(tom_i18n_t update.apply.migrations_done migrations="$(jq -r 'join(", ")' <<<"$applied_list")")
  fi
  restart_line=$(tom_update_restart_line "$restart")
  if ((json)); then
    jq -nc --argjson state "$run_state" --arg message "$done_msg" --arg migrations "$migrations_msg" \
      --arg restart "$restart_line" --arg rollback "$(tom_i18n_t update.apply.rollback_hint snapshot="$snapshot")" \
      '$state + {ok: true, message: $message, migrations_message: $migrations, restart_message: $restart, rollback_hint: $rollback}'
  else
    printf '%s\n' "$done_msg"
    printf '%s\n' "$(tom_i18n_t update.apply.rollback_hint snapshot="$snapshot")"
    printf '%s\n' "$migrations_msg"
    printf '%s\n' "$restart_line"
  fi
}
