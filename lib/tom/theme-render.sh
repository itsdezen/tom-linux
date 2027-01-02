#!/bin/bash
# Render the active theme and style into generated state, and connect the
# toolkits and terminals to it.
#
# Templates are rendered into a "current" state directory that application
# configs include.

# shellcheck shell=bash

TOM_TEMPLATES_DIR=${TOM_TEMPLATES_DIR:-$TOM_ROOT/themes/templates}

# The skin: what the active style, the theme and the user's choices make of
# shape, material, motion and layout. Every program reads the result, so that
# the shell, Hyprland and GTK agree on it. The user wins over the style,
# the style over the theme. shell/models/SkinModel.js repeats "effective" for the
# preview in Settings; s0-skin compares the two.
# shellcheck disable=SC2016 # jq program
TOM_SKIN='
  def fallback($other): if . == null then $other else . end;
  def whole($min; $max): if type == "number" and . == floor and . >= $min and . <= $max then . else null end;
  def flag: if type == "boolean" then . else null end;
  def one_of($names): . as $value | if any($names[]; . == $value) then . else null end;
  def object: if type == "object" then . else {} end;

  # Which roles follow each radius the user can set, by its main role.
  def groups: {window: ["window"], panel: ["panel", "card", "menu"],
    control: ["control", "field", "item", "badge"], dock: ["dock"]};

  def effective:
    .shape as $shape | .effects as $effects | .motion as $pace
    | ($effects.transparency and $effects.blur) as $clear
    | (0.72 + ($effects.glass / 100) * 0.56) as $glass
    | {
        radius: ((reduce (groups | to_entries[]) as $group ({};
            $shape.overrides[$group.key] as $own | $shape.base[$group.key] as $main
            | reduce $group.value[] as $role (.; .[$role] = (
                if $own == null then $shape.base[$role] * $shape.roundness / 100
                elif $main > 0 then $own * $shape.base[$role] / $main
                else $own end | round))))
          # A share of the size, and whether switches and tracks are round.
          + {icon: ([0.5, 0.225 * (if $shape.overrides.dock == null then $shape.roundness / 100
              elif $shape.base.dock > 0 then $shape.overrides.dock / $shape.base.dock else 0 end)] | min),
            pill: ($shape.roundness > 0)}),
        glass: $effects.glass,
        material: (.opacity | map_values(. as $base
            | (if $clear then ([0.96, $base * $glass] | min) else 1 end) as $opacity
            | {opacity: $opacity, blur: ($clear and $opacity < 1)})
          | if $effects.menu_bar_background then . else .bar = {opacity: 0, blur: false} end),
        motion: ({fast: 100, normal: 180, slow: 280}
          | map_values(if $effects.motion == "none" then 0 else . * $pace.scale | round end)
          | . + {move: ($effects.motion == "full" and $pace.move)})
      };

  $theme[0] as $t | $style[0] as $s | ($user[0] | object | .appearance | object) as $own
  | ($s.tokens | object) as $tokens
  | (["search", "notification-center"] | map(. as $name | $s.components | fallback([]) | index($name) != null)) as [$search, $day]
  | {
      shape: {
        roundness: ($own.roundness | whole(0; 200) | fallback($tokens.roundness)
          | fallback(if $s.window.rounding == "none" then 0 else 100 end)),
        base: (($t.geometry | {
          window: .radius, panel: .radius,
          card: ([.radius - 4, 0] | max), menu: ([.radius - 2, 0] | max),
          control: .radius_small, field: .radius_small,
          item: ([.radius_small - 2, 0] | max), badge: ([.radius_small - 3, 0] | max),
          dock: .radius_large
        }) + ($tokens.radius | object)),
        overrides: ($own.radius | object | {window, panel, control, dock}
          | map_values(whole(0; 32)) | with_entries(select(.value != null)))
      },
      effects: {
        transparency: ($own.transparency | flag | fallback($tokens.transparency) | fallback($s.window.blur)),
        blur: ($own.blur | flag | fallback($s.window.blur)),
        shadows: ($own.shadows | flag | fallback($s.window.shadow)),
        motion: ($own.motion | one_of(["full", "reduced", "none"]) | fallback("full")),
        glass: ($own.glass | whole(0; 100) | fallback(50)),
        menu_bar_background: ($own.menu_bar_background | flag | fallback(false))
      },
      opacity: ({bar: 0.62, panel: 0.80, dock: 0.70} + ($tokens.opacity | object)),
      motion: ({scale: 1, move: false} + ($tokens.motion | object))
    } as $source
  | {style: $s.id, source: $source} + ($source | effective) + {
      window: ($s.window | {gaps_in, gaps_out, border: (if .border == "theme" then $t.geometry.border_width else 0 end),
        shadow: $source.effects.shadows, blur: $source.effects.blur}),
      size: ({menu: 280, panel: 380, search: 560, panel_gap: 8} + ($tokens.size | object)),
      layout: {
        bar: ({surface: "surface", floating: false} + $s.layout.bar),
        dock: ({launcher: "after-first", indicator: "dot", magnification: 100, autohide: true} + $s.layout.dock),
        launcher: $s.layout.launcher,
        search: {position: ($s.layout.search.position | fallback(if $search then "upper" else "bar" end)), layout: ($s.layout.search.layout | fallback("compact"))},
        panel: ({attach: "edge"} + ($s.layout.panel | object)),
        osd: ({layout: "row", position: "bottom"} + ($s.layout.osd | object)),
        switcher: ({group: "windows", show: "icons"} + ($s.layout.switcher | object)),
        workspaces: ({show: 5} + ($s.layout.workspaces | object)),
        lock: ({clock: "upper"} + ($s.layout.lock | object)),
        notifications: {center: ($s.layout.notifications.center | fallback(if $day then "panel" else "action-center" end)), position: ($s.layout.notifications.position | fallback("top-end"))}
      }
    }
'

# tom_skin_resolve <theme-json> <style-json> <shell-json or ""> <out-file>
# A shell.json that is missing or broken counts as empty.
tom_skin_resolve() {
  local user=$3
  if [[ -z $user ]] || ! jq -es 'length == 1' "$user" >/dev/null 2>&1; then
    tom_work_file && user=$REPLY
    echo '{}' >"$user"
  fi
  jq -n --slurpfile theme "$1" --slurpfile style "$2" --slurpfile user "$user" "$TOM_SKIN" >"$4" || {
    echo "tom: cannot resolve the style: $2" >&2
    return 1
  }
}

# Lua that follows from the skin but is not a fixed list of values: blur behind
# the see-through parts of the shell, and less movement.
tom_skin_hyprland() {
  jq -r '
    def blur($names; $surface; $popups):
      "hl.layer_rule({ match = { namespace = \"^tom-\($names)$\" }, "
      + (if $surface then "blur = true, " else "" end)
      + (if $popups then "blur_popups = true, " else "" end) + "ignore_alpha = 0.3 })";
    # The bar itself only blurs when its background is on, but its xdg popups
    # use the panel material and need blur_popups even over a clear bar.
    (if .material.bar.blur or .material.panel.blur then blur("bar"; .material.bar.blur; true) else empty end),
    (if .material.dock.blur then blur("dock"; true; true) else empty end),
    (if .material.panel.blur then blur("(menu|launcher|search|action-center|notification-center|calendar|confirm|shortcuts|emoji|clipboard|capture|toasts|osd|switcher|overview)"; true; false) else empty end),
    (if .source.effects.motion == "none" then "hl.config({ animations = { enabled = false } })"
     elif .source.effects.motion == "reduced" then
       (("windowsIn", "windowsOut", "windowsMove") | "hl.animation({ leaf = \"\(.)\", enabled = false })"),
       "hl.animation({ leaf = \"workspaces\", enabled = true, speed = 4, bezier = \"tom\", style = \"fade\" })"
     else empty end)
  ' "$1"
}

# tom_render_templates <theme-json> <style-json> <skin-json> <theme-state-dir> <out-dir>
# Render every templates/<name>.tpl to <out-dir>/<name>. Templates refer to
# manifest values as {{ dotted.key }}; #rrggbb values also have a ".strip" key
# without the leading "#". An unknown key is an error.
tom_render_templates() {
  # shellcheck disable=SC2016 # jq program
  jq -nRr --slurpfile theme "$1" --slurpfile style "$2" --slurpfile skin "$3" --arg state_dir "$4" '
    def hex_byte: "0123456789abcdef" as $h | (. / 16 | floor) as $hi | (. % 16) as $lo
      | $h[$hi:$hi + 1] + $h[$lo:$lo + 1];
    $theme[0] as $t | $style[0] as $s | $skin[0] as $k
    | ($t + {
        style: $s,
        derived: {
          state_dir: $state_dir,
          shadow_alpha: ($t.effects.shadow.opacity * 255 | round | hex_byte),
          rounding: $k.radius.window,
          border_size: $k.window.border,
          shadow: $k.window.shadow,
          blur: $k.window.blur,
          prefer_dark: (if $t.mode == "dark" then 1 else 0 end)
        }
      })
    | [paths(type != "object" and type != "array") as $p
        | {key: ($p | map(tostring) | join(".")), value: (getpath($p) | tostring)}]
    | map(., (select(.value | test("^#[0-9a-f]{6}$"))
        | {key: (.key + ".strip"), value: .value[1:]}))
    | from_entries as $vars
    | inputs
    | gsub("\\{\\{ (?<key>[a-z0-9_.]+) \\}\\}";
        .key as $key | $vars[$key] // error("unknown token: \($key)"))
    | (input_filename | sub("^.*/"; "") | rtrimstr(".tpl")) + "\t" + .
  ' "$TOM_TEMPLATES_DIR"/*.tpl | awk -v out="$5" '
    {
      tab = index($0, "\t")
      print substr($0, tab + 1) > (out "/" substr($0, 1, tab - 1))
    }
  ' || {
    echo "tom: cannot render templates in $TOM_TEMPLATES_DIR" >&2
    return 1
  }
}

# Stage a one-line include in an application config, once.
# tom_stage_include <config-relative path> <state file> <line>...
tom_stage_include() {
  local path=$TOM_CONFIG_DIR/$1 needle=tom/current/theme/$2 copy
  shift 2
  tom_work_file && copy=$REPLY
  tom_user_file_copy "$path" "$copy" || return 1
  tom_prepend_include "$copy" "$needle" "$@" || return 1
  tom_stage "$path" "$copy"
}

# Set the rendered keys of an INI template in a file the user may also edit.
# tom_stage_settings <config-relative path> {<section> <rendered pairs>}...
tom_stage_settings() {
  local path=$TOM_CONFIG_DIR/$1 copy
  shift
  tom_work_file && copy=$REPLY
  tom_user_file_copy "$path" "$copy" || return 1
  while (($#)); do
    tom_ini_set "$copy" "$1" "$2" || return 1
    shift 2
  done
  tom_stage "$path" "$copy"
}

# Print the font chosen in ~/.config/tom/fonts.conf for "ui" or "mono", or
# nothing for the theme's own. TOM_FONTS_COPY is a changed copy of that file.
tom_font() {
  local file=${TOM_FONTS_COPY:-} value
  if [[ -z $file ]]; then
    file=$(tom_resolve_file "$TOM_CONFIG_DIR/tom/fonts.conf") || return 1
    [[ -e $file ]] || return 0
  fi
  value=$(awk -v name="$1" '
    index($0, "=") {
      key = $0; sub(/=.*$/, "", key); gsub(/^[ \t]+|[ \t]+$/, "", key)
      if (key != name) next
      sub(/^[^=]*=[ \t]*/, ""); sub(/[ \t]+#.*$/, ""); sub(/[ \t\r]+$/, ""); value = $0
    }
    END { print value }
  ' "$file") || return 1
  # The same names as in a theme.
  if [[ -n $value && ! ($value =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]*$ && ${#value} -le 80) ]]; then
    tom_warn "$TOM_CONFIG_DIR/tom/fonts.conf: \"$value\" is not the name of a font"
    return 0
  fi
  printf '%s' "$value"
}

# Print the path of the user's shell.json, or nothing if there is none.
# TOM_SHELL_JSON_COPY is a changed copy of it.
tom_shell_json() {
  local file=${TOM_SHELL_JSON_COPY:-}
  if [[ -z $file ]]; then
    file=$(tom_resolve_file "$TOM_CONFIG_DIR/tom/shell.json") || return 1
    [[ -e $file ]] || return 0
  fi
  printf '%s' "$file"
}

# The accent colors to choose from, for light and dark themes. "auto" leaves the
# accent of the theme.
# shellcheck disable=SC2016 # jq program
TOM_ACCENT='
  def accents: {
    blue: ["#3478f6", "#5b9bff"], purple: ["#7d4cc2", "#b791ef"], pink: ["#b8327a", "#ef88b6"], red: ["#c2332c", "#f0807a"],
    orange: ["#a85207", "#f0a050"], yellow: ["#7d5a05", "#e6c35c"], green: ["#2b7030", "#82c974"], graphite: ["#5c5f68", "#a9abb3"]
  };
  def digit: if . >= 97 then . - 87 else . - 48 end;
  def channels: ascii_downcase | explode | map(select(. != 35) | digit) | [.[0] * 16 + .[1], .[2] * 16 + .[3], .[4] * 16 + .[5]];
  def hex: "0123456789abcdef" as $digits | "#" + (map(round | $digits[(. / 16 | floor):(. / 16 | floor) + 1] + $digits[. % 16:. % 16 + 1]) | join(""));
  # Contrast as defined by WCAG, to keep text on the accent readable.
  def luminance: channels | map(. / 255 | if . <= 0.03928 then . / 12.92 else pow((. + 0.055) / 1.055; 2.4) end)
    | .[0] * 0.2126 + .[1] * 0.7152 + .[2] * 0.0722;
  def readable: luminance as $l | if 1.05 / ($l + 0.05) >= ($l + 0.05) / 0.05 then "#ffffff" else "#000000" end;
  # Everything that shows the accent follows it: chosen rows and text, too.
  def accented($user):
    ($user | if type == "object" then .appearance else null end | if type == "object" then .accent else null end) as $wanted
    | (if ($wanted | type) != "string" then null
       elif accents[$wanted] then accents[$wanted][if .mode == "dark" then 1 else 0 end]
       elif $wanted | test("^#[0-9a-fA-F]{6}$") then $wanted | ascii_downcase else null end) as $accent
    | if $accent == null then . else
        .colors += {accent: $accent,
          accent_foreground: (if $accent == "#3478f6" or $accent == "#5b9bff" then "#ffffff" else ($accent | readable) end)}
      end;
'

# Stage everything generated from one theme manifest and one style manifest.
# GTK, Qt and foot are connected to the active theme.
# The user's fonts and accent color replace those of every theme.
tom_appearance_stage() {
  local theme_file=$1 style_file=$2 theme_json style_json skin_json shell_json rendered state name version css ui mono
  tom_work_file && theme_json=$REPLY
  ui=$(tom_font ui) && mono=$(tom_font mono) || return 1
  shell_json=$(tom_shell_json) || return 1
  if [[ -z $shell_json ]] || ! jq -es 'length == 1' "$shell_json" >/dev/null 2>&1; then
    tom_work_file && shell_json=$REPLY
    echo '{}' >"$shell_json"
  fi
  jq --arg ui "$ui" --arg mono "$mono" --slurpfile user "$shell_json" "$TOM_ACCENT"'.colors |= map_values(ascii_downcase) | .effects.shadow.color |= ascii_downcase
    | if $ui != "" then .typography.ui_family = $ui else . end
    | if $mono != "" then .typography.mono_family = $mono else . end
    | accented($user[0])' \
    "$theme_file" >"$theme_json" || return 1
  tom_work_file && style_json=$REPLY
  jq . "$style_file" >"$style_json" || return 1
  tom_work_file && skin_json=$REPLY
  tom_skin_resolve "$theme_json" "$style_json" "$shell_json" "$skin_json" || return 1

  state=$(tom_tilde_path "$TOM_STATE_HOME/tom/current/theme")
  tom_work_file && rendered=$REPLY
  mkdir "$rendered" || return 1
  tom_render_templates "$theme_json" "$style_json" "$skin_json" "$state" "$rendered" || return 1
  tom_skin_hyprland "$skin_json" >>"$rendered/hyprland-style.lua" || return 1

  for name in gtk.css qt6ct-colors.conf foot.ini; do
    tom_stage "$TOM_CURRENT_DIR/theme/$name" "$rendered/$name"
  done
  tom_stage "$TOM_CURRENT_DIR/theme/hyprland.lua" "$rendered/hyprland-theme.lua"
  tom_stage "$TOM_CURRENT_DIR/style/hyprland.lua" "$rendered/hyprland-style.lua"

  for version in 3 4; do
    css=$(tom_relative_path "$TOM_CONFIG_HOME/gtk-$version.0" "$TOM_STATE_HOME/tom/current/theme/gtk.css")
    tom_work_file && gtk_copy=$REPLY
    tom_user_file_copy "$TOM_CONFIG_DIR/gtk-$version.0/gtk.css" "$gtk_copy" || return 1
    if grep -qF "tom/current/theme/gtk$version.css" "$gtk_copy"; then
      tom_work_file
      grep -vF "tom/current/theme/gtk$version.css" "$gtk_copy" >"$REPLY" || true
      cat -- "$REPLY" >"$gtk_copy"
    fi
    tom_prepend_include "$gtk_copy" tom/current/theme/gtk.css "@import url(\"$css\");" || return 1
    tom_stage "$TOM_CONFIG_DIR/gtk-$version.0/gtk.css" "$gtk_copy"
    tom_stage_settings "gtk-$version.0/settings.ini" \
      Settings "$rendered/settings-gtk$version.ini" || return 1
  done
  tom_stage_settings qt6ct/qt6ct.conf \
    Appearance "$rendered/settings-qt6ct-appearance.ini" \
    Fonts "$rendered/settings-qt6ct-fonts.ini" || return 1
  tom_stage_include foot/foot.ini foot.ini "include=$state/foot.ini" || return 1

  # The resolved manifests come last: the shell watches these files, and by the
  # time they change everything else is in place.
  tom_stage "$TOM_CURRENT_DIR/theme/theme.json" "$theme_json"
  tom_stage "$TOM_CURRENT_DIR/style/style.json" "$style_json"
  tom_stage "$TOM_CURRENT_DIR/style/skin.json" "$skin_json"
}
