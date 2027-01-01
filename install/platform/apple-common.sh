# Shared helpers for Tom's Apple Silicon platform lifecycle entrypoints.
#
# The lifecycle dispatcher runs entrypoints as root with an empty environment
# and a fixed PATH. Each operation accepts an optional --root DIR argument for
# image builds and fixture tests; production callers omit it and operate on /.
# Never read environment variables or PATH lookups here.

# shellcheck shell=bash

# Fixed, inherited-environment-independent tool path. Linux merges /bin into
# /usr/bin; macOS test hosts keep some POSIX tools (mkdir, mv, rm, cat) in /bin.
PATH=/usr/local/sbin:/usr/local/bin:/usr/bin:/bin
export PATH

tom_apple_parse_root() {
  TOM_APPLE_ROOT=/
  TOM_APPLE_ARGS=()
  while (($#)); do
    case "$1" in
      --root)
        if (($# < 2)); then
          echo "Error: --root needs a directory" >&2
          return 2
        fi
        TOM_APPLE_ROOT=$2
        shift 2
        ;;
      --root=*)
        TOM_APPLE_ROOT=${1#--root=}
        shift
        ;;
      *)
        TOM_APPLE_ARGS+=("$1")
        shift
        ;;
    esac
  done
  if [[ -z $TOM_APPLE_ROOT || $TOM_APPLE_ROOT != /* ]]; then
    echo "Error: root must be an absolute path" >&2
    return 2
  fi
  case "/${TOM_APPLE_ROOT#/}/" in
    */../* | */./*)
      echo "Error: root must not contain . or .. components" >&2
      return 2
      ;;
  esac
  TOM_APPLE_ROOT=${TOM_APPLE_ROOT%/}
  [[ -n $TOM_APPLE_ROOT ]] || TOM_APPLE_ROOT=/
}

tom_apple_path() {
  local rel=${1#/}
  if [[ $TOM_APPLE_ROOT == / ]]; then
    printf '/%s' "$rel"
  else
    printf '%s/%s' "$TOM_APPLE_ROOT" "$rel"
  fi
}

# Write a deterministic file atomically, leaving an identical file untouched.
tom_apple_write_if_changed() {
  local path=$1 content=$2 dir tmp
  dir=$(dirname -- "$path")
  mkdir -p "$dir" || return 1
  tmp=$(mktemp "$dir/.tom-apple.XXXXXX") || return 1
  if ! printf '%s' "$content" >"$tmp" || ! chmod 0644 "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  if [[ -f $path ]] && cmp -s -- "$tmp" "$path"; then
    rm -f "$tmp"
    return 0
  fi
  mv -f -- "$tmp" "$path"
}

# Ask the image's deferred provisioning/rebuild step to rebuild boot files.
# On an image root the M2b marker is used; on a normal root a platform marker
# is recorded for the next boot chain update.
tom_apple_request_rebuild() {
  local image_dir marker
  image_dir=$(tom_apple_path /var/lib/tom/image)
  if [[ -d $image_dir ]]; then
    marker=$image_dir/boot-rebuild
    mkdir -p "$image_dir" || return 1
    : >"$marker"
  else
    marker=$(tom_apple_path /var/lib/tom/apple-boot/boot-rebuild-request)
    mkdir -p "$(dirname -- "$marker")" || return 1
    : >"$marker"
  fi
}

tom_apple_usage() {
  echo "Usage: $1 [--root DIR] ..." >&2
  exit 2
}
