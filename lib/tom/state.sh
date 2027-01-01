#!/bin/bash
# Module selection and materialization state model (/etc/tom/modules.json).

# shellcheck shell=bash

tom_state_read() {
  local content
  if [[ ! -f $TOM_STATE_FILE ]]; then
    printf '{"version":2,"modules":[],"packages":[],"fragments":[],"services":{"enabled":[],"disabled":[]}}\n'
    return 0
  fi
  if ! content=$(cat "$TOM_STATE_FILE" 2>/dev/null); then
    tom_die "cannot read state file: $TOM_STATE_FILE"
  fi
  if ! printf '%s' "$content" | jq -e '
      def str_array: type == "array" and all(.[]; type == "string" and length > 0);
      def service_obj:
        type == "object"
        and ((keys | sort) == ["disabled", "enabled"])
        and (.enabled | str_array)
        and (.disabled | str_array);
      type == "object"
      and (
        (
          .version == 1
          and ((keys | sort) == ["modules", "packages", "version"])
          and (.modules | str_array)
          and (.packages | str_array)
        )
        or (
          .version == 2
          and ((keys | sort) == ["fragments", "modules", "packages", "services", "version"])
          and (.modules | str_array)
          and (.packages | str_array)
          and (.fragments | str_array)
          and (.services | service_obj)
        )
      )
    ' >/dev/null 2>&1; then
    tom_die "invalid state file: $TOM_STATE_FILE"
  fi
  printf '%s' "$content" | jq -c '{
      version: 2,
      modules: (.modules | unique | sort),
      packages: (.packages | unique | sort),
      fragments: ((.fragments // []) | unique | sort),
      services: {
        enabled: ((.services.enabled // []) | unique | sort),
        disabled: ((.services.disabled // []) | unique | sort)
      }
    }'
}

tom_state_modules() {
  tom_state_read | jq -r '.modules[]'
}

tom_state_packages() {
  tom_state_read | jq -r '.packages[]'
}

tom_state_fragments() {
  tom_state_read | jq -r '.fragments[]'
}

tom_state_services_enabled() {
  tom_state_read | jq -r '.services.enabled[]'
}

tom_state_services_disabled() {
  tom_state_read | jq -r '.services.disabled[]'
}

tom_state_write() {
  local modules=$1 packages=$2 fragments=${3:-} services_enabled=${4:-} services_disabled=${5:-}
  local modules_json packages_json fragments_json services_enabled_json services_disabled_json
  local json dir tmp
  modules_json=$(tom_lines_json "$modules")
  packages_json=$(tom_lines_json "$packages")
  fragments_json=$(tom_lines_json "$fragments")
  services_enabled_json=$(tom_lines_json "$services_enabled")
  services_disabled_json=$(tom_lines_json "$services_disabled")
  json=$(jq -n \
    --argjson modules "$modules_json" \
    --argjson packages "$packages_json" \
    --argjson fragments "$fragments_json" \
    --argjson services_enabled "$services_enabled_json" \
    --argjson services_disabled "$services_disabled_json" \
    '{version: 2, modules: $modules, packages: $packages, fragments: $fragments,
      services: {enabled: $services_enabled, disabled: $services_disabled}}')
  dir=$(dirname -- "$TOM_STATE_FILE")
  mkdir -p "$dir"
  tmp=$(mktemp "$dir/.modules.json.XXXXXX")
  if ! printf '%s\n' "$json" >"$tmp"; then
    rm -f "$tmp"
    echo "tom: cannot write state file: $TOM_STATE_FILE" >&2
    return 1
  fi
  chmod 0644 "$tmp"
  if ! mv "$tmp" "$TOM_STATE_FILE"; then
    rm -f "$tmp"
    echo "tom: cannot write state file: $TOM_STATE_FILE" >&2
    return 1
  fi
}
