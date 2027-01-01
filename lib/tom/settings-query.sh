#!/bin/bash
# The jq side of the settings engine: read every setting from the registry and
# the files, check values, and render the Hyprland fragment.

# shellcheck shell=bash

# Checks shared by reading and writing. A setting's kind is its value type; a
# choice holds strings unless the registry says otherwise.
# shellcheck disable=SC2016,SC2034 # jq program, used by settings.sh
TOM_SETTINGS_CHECKS='
  def kind($s): $s.value_type // (if $s.type == "choice" or $s.type == "color" then "string" else $s.type end);
  def values($s): [$s.choices[]? | .value];

  # Text from a command line or a "key = value" file to a typed value.
  # Anything that does not convert stays text, which "problem" then reports.
  def typed($s): . as $text | kind($s) as $kind
    | if $s.type == "color" then ($text | ascii_downcase)
      elif $kind == "string" then $text
      elif $kind == "boolean" then ({"true": true, "false": false} | if has($text) then .[$text] else $text end)
      elif $kind == "list" then (try ($text | fromjson) catch $text)
      elif ($text | test("^-?[0-9]+([.][0-9]+)?$")) then ($text | tonumber)
      else $text end;

  # Why a typed value is not allowed, or null.
  def problem($s): . as $v | kind($s) as $kind
    | if $s.type == "choice" and ($s.open | not) then
        if $s.choices_from or (values($s) | any(. == $v)) then null
        else "must be one of: \(values($s) | map(tostring) | join(", "))" end
      elif $kind == "boolean" then if type == "boolean" then null else "must be true or false" end
      elif $kind == "integer" or $kind == "number" then
        if type == "number" and ($kind == "number" or . == floor) and . >= $s.min and . <= $s.max then null
        else "must be a \(if $kind == "integer" then "whole " else "" end)number from \($s.min) to \($s.max)" end
      elif $kind == "list" then
        if type == "array" and all(.[]; type == "string" and length > 0) then null
        else "must be a JSON list of texts, such as [\"firefox\"]" end
      elif type == "string" and test($s.pattern) and (test("\\p{Cc}") | not) then null
      else "must be \($s.expected)" end;
'

# Input: the registry. Files come as $files, a map from name to
# {path, exists, revision, linked_to}, with their text in $ARGS.named.
# shellcheck disable=SC2016,SC2034
TOM_SETTINGS_QUERY=$TOM_SETTINGS_CHECKS'
  def inside($path): reduce $path[] as $key (.; if type == "object" then .[$key] else null end);

  # The last line with the key wins; " #" starts a comment.
  def conf_value($name):
    [split("\n")[] | select(test("^[ \t]*" + $name + "[ \t]*="))] | last
    | if . == null then null
      else sub("^[^=]*=[ \t]*"; "") | sub("[ \t]+#.*$"; "") | sub("[ \t\r]+$"; "") end;

  def text_of($name): $ARGS.named["text:" + $name];
  def json_document($name): text_of($name)
    | if test("^\\s*$") then {} else (try fromjson catch null) | if type == "object" then . else null end end;

  # The default application of each MIME type in a mimeapps.list text.
  def mimeapps_list:
    split("\n")
    | reduce .[] as $raw ({section: "", map: {}};
        ($raw | sub("\r$"; "")) as $line
        | if ($line | test("^[ \t]*\\[")) then
            .section = ($line | sub("^[ \t]*\\["; "") | sub("\\][ \t]*$"; ""))
          elif .section == "Default Applications"
            and ($line | test("^[ \t]*#") | not) and ($line | test("=")) then
            ($line | split("=")[0] | gsub("^[ \t]+|[ \t]+$"; "")) as $key
            | ($line | sub("^[^=]*="; "") | split(";")[0] | sub("[ \t]+#.*$"; "") | gsub("^[ \t]+|[ \t]+$"; "")) as $value
            | if $key != "" and $value != "" and (.map[$key] == null)
              then .map[$key] = $value else . end
          else . end)
    | .map;

  # {value, source, error} from what a file holds; null means "not set".
  def from_file($s; $default):
    if . == null then {value: $default, source: "default"}
    else problem($s) as $problem
      | if $problem then {value: $default, source: "config", error: "\($s.key) \($problem), not \(tojson)"}
        else {value: ., source: "config"} end end;

  def selected($name; $chosen; $active; $default):
    {value: $active, default: $default, source: (if $chosen == "" then "default" else "config" end)}
    + if $chosen != "" and $chosen != $active then {error: "\($name) \"\($chosen)\" is not usable"} else {} end;

  def read($s):
    $s.store as $store
    | (if $s.default_from then $style | getpath($s.default_from) else null end | if . == null then $s.default else . end) as $default
    | if $s.key == "appearance.style" then selected("style"; $style_chosen; $style.id; $default)
      elif $s.key == "appearance.theme" then selected("theme"; $theme_chosen; $theme.id; $style.defaults.theme)
      elif $store.format == "mode" then {value: $theme.mode, source: "theme"}
      elif $store.format == "theme" then
        ($theme | getpath($store.path)) as $value
        | if $theme_base == null then {value: $value, source: "theme"}
          else ($theme_base | getpath($store.path)) as $base
            | {value: $value, default: $base, source: (if $value == $base then "default" else "config" end)} end
      elif $store.format == "conf" then
        text_of($store.file) | conf_value($store.name) | if . == null then . else typed($s) end | from_file($s; $default)
      elif $store.format == "mimeapps" then
        (text_of($store.file) | mimeapps_list) as $own_map
        | ($mime_system // {}) as $system_map
        | ([$store.types[] | $system_map[.] | select(. != null and . != "")][0]) as $system_value
        | ([$store.types[] | $own_map[.] | select(. != null and . != "")][0]) as $own
        | ($system_value // $default) as $fallback
        | if $own != null then
            ($own | problem($s)) as $problem
            | if $problem then
                {value: $fallback, default: $fallback, source: "config",
                 error: "\($s.key) \($problem), not \($own | tojson)"}
              else {value: $own, default: $fallback, source: "config"} end
          else {value: $fallback, default: $fallback, source: "default"} end
      else
        json_document($store.file) as $document
        | if $document == null then {value: $default, source: "default", error: "\($store.file) is not valid JSON"}
          else $document | inside($store.path) | from_file($s; $default) end
      end
    | {default: $default} + .;

  # What a reset of its page gives: that resets the style, too, if it is there.
  def page_default($s; $pages):
    if $s.default_from and any($pages[]; . == $s.page)
    then $style_base[0] | getpath($s.default_from) | if . == null then $s.default else . end | {page_default: .}
    else {} end;

  ([.settings[] | select(.key == "appearance.style") | .page]) as $style_pages |
  {
    pages: .pages,
    settings: [.settings[] | . as $s
      | ($s.store.file // "active-theme") as $file
      | del(.set, .default_from) + read($s) + page_default($s; $style_pages)
      | . + {file: $files[$file].path, revision: $files[$file].revision,
             resettable: (.source == "config" and $s.store.format != "mode")}],
    files: [$files | to_entries[] | {name: .key} + .value]
  }
'

# Input: the result of the query. Only values the user has set are written, so
# the base configuration keeps deciding the rest.
# shellcheck disable=SC2016,SC2034
TOM_SETTINGS_FRAGMENT='
  def lua: if type == "object" then "{ " + ([to_entries[] | "\(.key) = \(.value | lua)"] | join(", ")) + " }" else tojson end;
  [.settings[] | select(.source == "config" and .error == null)
    | {path: .hyprland, value} | select(.path)]
  | reduce .[] as $row ({}; setpath($row.path; $row.value))
  # A variant left from another layout would not fit a new one.
  | if .input.kb_layout and .input.kb_variant == null then .input.kb_variant = "" else . end
  | (if .input then "hl.config({ input = \(.input | lua) })" else empty end),
    # For displays without a choice of their own; displays.lua makes it fit.
    (if .monitor and .monitor.scale != "auto" then "tom.display_scale = \(.monitor.scale)" else empty end)
'
