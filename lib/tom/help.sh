#!/bin/bash
# The report for a request for help: this system, its hardware and its recent
# updates. It only reads what is on this computer and sends nothing.

# shellcheck shell=bash

TOM_HELP_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TOM_HELP_ROOT=$(cd -- "$TOM_HELP_LIB/../.." && pwd)
# shellcheck source=common.sh
source "$TOM_HELP_LIB/common.sh"
# shellcheck source=hw.sh
source "$TOM_HELP_LIB/hw.sh"

# How many package changes the report names.
TOM_HELP_CHANGES=40

# What pacman installed lately, newest first: {available, changes, total}.
# Only lines about packages are read: others hold commands someone typed.
tom_help_log() {
  local log
  log=$(tom_hw_env_path TOM_PACMAN_LOG /var/log/pacman.log)
  if [[ ! -r $log ]]; then
    jq -nc '{available: false, changes: []}'
    return
  fi
  # The end of the file is enough, and keeps this quick on an old system.
  tail -n 5000 -- "$log" | LC_ALL=C tr -cd '\11\12\40-\176' | jq -Rnc --argjson most "$TOM_HELP_CHANGES" '
    [inputs | capture("^\\[(?<at>[0-9T:+-]+)\\] \\[ALPM\\] (?<what>installed|upgraded|downgraded|reinstalled|removed) (?<name>[^ ]+) \\((?<versions>[^)]*)\\)$")]
    | {available: true, changes: (reverse | .[:$most])}'
}

# One part of the report, or null if it could not be made.
tom_help_part() { # <file> <command>...
  local file=$1
  shift
  if ! "$@" >"$file" 2>/dev/null || ! jq -e 'type == "object"' "$file" >/dev/null 2>&1; then
    echo null >"$file"
  fi
}

# The whole report as JSON; `text` is the same for people.
tom_help_report() {
  local work connection="" parts=()
  work=$(mktemp -d) || return 1
  tom_help_part "$work/system" "$TOM_HELP_ROOT/bin/tom-system-info" --json &
  parts+=($!)
  tom_help_part "$work/hardware" "$TOM_HELP_ROOT/bin/tom-rollcall" --json &
  parts+=($!)
  tom_help_part "$work/updates" "$TOM_HELP_ROOT/bin/tom-update-status" --json &
  parts+=($!)
  tom_help_part "$work/log" tom_help_log &
  parts+=($!)
  # Without "check" this is what NetworkManager already knows.
  if command -v nmcli >/dev/null 2>&1; then
    connection=$(LC_ALL=C nmcli networking connectivity 2>/dev/null) || connection=""
  fi
  wait "${parts[@]}" || true
  jq -n --arg connection "$connection" --slurpfile system "$work/system" --slurpfile hardware "$work/hardware" \
    --slurpfile updates "$work/updates" --slurpfile log "$work/log" "$TOM_HELP_REPORT"
  local status=$?
  rm -rf -- "$work"
  return "$status"
}

# shellcheck disable=SC2016 # jq program
TOM_HELP_REPORT='
  # Some network adapters and batteries are named after their address.
  def nameless: walk(if type == "string" then gsub("(?<kind>enx|wlx)[0-9a-f]{12}"; "\(.kind)\u2026")
    | gsub("([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}"; "\u2026") else . end);
  def gib: . / 1073741824 * 10 | round / 10 | "\(.) GiB";
  def row($name): if . == null or . == "" then empty else "\($name): \(.)" end;
  def yes: if . then "yes" else "no" end;
  def named(f): if . == null or . == [] then "none" else map(f) | join(", ") end;
  def driver: if . == null or . == "none" then "no driver" else . end;
  def failed: ["not available"];
  def section($title): if . == [] then empty else "", "## \($title)", .[] end;

  $system[0] as $system | $hardware[0] as $hardware | $updates[0] as $updates | $log[0] as $log
  | {
      system: $system,
      # Names of partitions, file systems and devices nobody asks about stay out.
      hardware: ($hardware | if . then {platform, virtual_machine, graphics, network, audio, camera, fingerprint, tpm2, power, storage: {root_fstype: .storage.root_fstype}, hints} else null end),
      # Descriptions of snapshots and names of branches are the words of the user.
      updates: ($updates | if . then {source: (.source | del(.branch)), channel, count, checked_at, tried_at, problem,
        packages: [.packages[]? | {name, from, to, held}], snapshots: {available: .snapshots.available, count: (.snapshots.list | length)}} else null end),
      log: $log,
      connection: (if $connection == "" or $connection == "unknown" then null else $connection end)
    } | nameless
  | . + {text: ([
      "# Tom diagnostics",
      (.system | if . then [
        (.tom | row("Tom")), (.base | row("Based on")), (.kernel | row("Kernel")), (.architecture | row("Architecture")),
        (.desktop.hyprland | row("Hyprland")), (.desktop.quickshell | row("Quickshell"))] else failed end | section("System")),
      (.hardware as $hw | .system | if . then [
        (.hardware.model | row("Computer")), ($hw.virtual_machine? | if . then "Virtual machine: yes" else empty end),
        (.hardware.processor | row("Processor")), (.hardware.memory_bytes // empty | gib | row("Memory")),
        (.hardware.graphics[]? | "\(.name) (\(.driver | driver))" | row("Graphics")),
        (.hardware.disk // empty | "\(.free_bytes // 0 | gib) free of \(.size_bytes | gib)" | row("Disk"))] else [] end
        | . + ($hw | if . then [
        (.platform | row("Platform")),
        "Vulkan: \(.graphics.vulkan | yes)",
        "Network: \(.network.interfaces | named("\(.name) \(.kind) (\(.driver | driver))"))",
        "Audio: \(.audio.cards | named("\(.id) (\(.driver | driver))"))",
        "Webcam: \(.camera.webcam | yes), fingerprint reader: \(.fingerprint.present | yes), TPM 2: \(.tpm2.present | yes), battery: \(.power.battery | yes)",
        "File system: \(.storage.root_fstype)",
        (.hints[] | "Note: \(.)")] else failed end) | section("Hardware")),
      (.connection as $connection | .updates | if . then [
        "Tom comes from: \(.source | if .kind == "package" then "package \(.package)" elif .kind == "checkout" then "git checkout \(.commit)\(if .changed then ", changed" else "" end)" else "loose files" end)",
        "Last check: \(.checked_at // "never")\(if .checked_at then ", \(.count) available" else "" end)",
        (.problem // empty | "Last try failed: \(.message)"),
        "Snapshots: \(if .snapshots.available then .snapshots.count else "none to see" end)"] else failed end
        | . + [$connection | row("Connection")] | section("Updates")),
      (.log | if . == null or (.available | not) then ["not available"] elif .changes == [] then ["none"]
        else [.changes[] | "\(.at) \(.what) \(.name) (\(.versions))"] end | section("Recent package changes"))
    ] | join("\n") + "\n")}
'
