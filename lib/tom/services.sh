#!/bin/bash
# Service backend. Default mock records enabled services in a plain text file;
# the real systemctl backend is only used when TOM_SERVICE_BACKEND=systemctl.
# Tests never invoke real systemctl: they stub it in PATH.

# shellcheck shell=bash

tom_service_require_systemctl() {
  if ! command -v systemctl >/dev/null 2>&1; then
    tom_die "systemctl backend requested but systemctl was not found in PATH"
  fi
}

tom_service_systemctl() {
  systemctl --root="${TOM_TARGET_ROOT:-/}" "$@"
}

# Keep mock service state root-prefixed when TOM_TARGET_ROOT names a target
# root and the caller did not override state paths.
tom_service_mock_file() {
  if [[ -n ${TOM_TARGET_ROOT:-} && -z ${TOM_STATE_DIR:-} && ${TOM_MOCK_SERVICES_FILE:-} == /etc/tom/mock-services.txt ]]; then
    printf '%s/etc/tom/mock-services.txt' "${TOM_TARGET_ROOT%/}"
  else
    printf '%s' "$TOM_MOCK_SERVICES_FILE"
  fi
}

tom_service_is_enabled() {
  local service=$1
  case "$TOM_SERVICE_BACKEND" in
    mock)
      local file
      file=$(tom_service_mock_file)
      [[ -f $file ]] || return 1
      grep -qxF -- "$service" "$file"
      ;;
    systemctl)
      tom_service_require_systemctl
      tom_service_systemctl is-enabled --quiet "$service" >/dev/null 2>&1
      ;;
    *)
      tom_die "unsupported service backend: '$TOM_SERVICE_BACKEND' (use 'mock' or 'systemctl')"
      ;;
  esac
}

tom_service_enable() {
  local service=$1 dir tmp
  case "$TOM_SERVICE_BACKEND" in
    mock)
      local file
      file=$(tom_service_mock_file)
      dir=$(dirname -- "$file")
      mkdir -p "$dir"
      tmp=$(mktemp "$dir/.mock-services.XXXXXX")
      {
        if [[ -f $file ]]; then
          grep -vxF -- "$service" "$file" || true
        fi
        printf '%s\n' "$service"
      } | sed '/^$/d' | LC_ALL=C sort -u >"$tmp"
      mv "$tmp" "$file"
      ;;
    systemctl)
      tom_service_require_systemctl
      if ! tom_service_systemctl enable "$service" >/dev/null; then
        echo "Error: systemctl failed to enable $service" >&2
        return 1
      fi
      ;;
    *)
      tom_die "unsupported service backend: '$TOM_SERVICE_BACKEND' (use 'mock' or 'systemctl')"
      ;;
  esac
}

tom_service_disable() {
  local service=$1 dir tmp
  case "$TOM_SERVICE_BACKEND" in
    mock)
      local file
      file=$(tom_service_mock_file)
      [[ -f $file ]] || return 0
      dir=$(dirname -- "$file")
      tmp=$(mktemp "$dir/.mock-services.XXXXXX")
      grep -vxF -- "$service" "$file" >"$tmp" || true
      mv "$tmp" "$file"
      ;;
    systemctl)
      tom_service_require_systemctl
      if ! tom_service_systemctl disable "$service" >/dev/null; then
        echo "Error: systemctl failed to disable $service" >&2
        return 1
      fi
      ;;
    *)
      tom_die "unsupported service backend: '$TOM_SERVICE_BACKEND' (use 'mock' or 'systemctl')"
      ;;
  esac
}
