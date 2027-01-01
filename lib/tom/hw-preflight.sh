#!/bin/bash
# Read-only preflight/doctor helpers for Tom's real Arch and hardware slices.
#
# Every probe is read-only: PATH is honored so tests can stub tools, host
# files are only stat/read/hash inspected, container probes only query local
# client/daemon state, and no network command or configuration file is written.
# Emits human-readable text or stable schema-1 JSON; exits 0 when ready, 1 when
# required prerequisites are missing and 2 on usage/internal errors.

# shellcheck shell=bash

tom_hw_preflight_usage() {
  cat <<'USAGE'
Usage: tom hw preflight [--json] [--min-free-gb N]

Read-only readiness report for real Arch/hardware build and test slices.

Options:
  --json           Emit the stable schema-1 JSON report
  --min-free-gb N  Minimum free disk space required (default: 8 GiB;
                   or TOM_PREFLIGHT_MIN_FREE_KB in KiB)
  -h, --help       Show this help

Environment overrides for hermetic fixtures/tests:
  TOM_PREFLIGHT_CACHE_DIR     Cache directory (default: TOM_TESTBED_CACHE or testbed/cache)
  TOM_PREFLIGHT_DISK_PATH     Path whose filesystem is checked (default: repository root)
  TOM_PREFLIGHT_MIN_FREE_KB   Minimum free KiB (overridden by --min-free-gb)
  TOM_PREFLIGHT_KVM_DEVICE    KVM device path on Linux (default: /dev/kvm)

Exit codes: 0 ready, 1 required prerequisites missing, 2 usage/internal error.
USAGE
}

tom_hw_preflight_df_available_kb() {
  local path=$1 line avail=""
  command -v df >/dev/null 2>&1 || return 1
  while IFS= read -r line; do
    if [[ $line =~ ^[^[:space:]]+[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]+([0-9]+)[[:space:]] ]]; then
      avail=${BASH_REMATCH[1]}
    fi
  done < <(df -Pk "$path" 2>/dev/null)
  [[ -n $avail ]] || return 1
  printf '%s' "$avail"
}

tom_hw_preflight_sha256_file() {
  local path=$1 line digest=""
  if command -v shasum >/dev/null 2>&1; then
    IFS= read -r line < <(shasum -a 256 "$path" 2>/dev/null) || true
    digest=${line%% *}
  elif command -v sha256sum >/dev/null 2>&1; then
    IFS= read -r line < <(sha256sum "$path" 2>/dev/null) || true
    digest=${line%% *}
  else
    return 1
  fi
  [[ $digest =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$digest"
}

tom_hw_preflight_tool_version() {
  local path=$1 line=""
  [[ -n $path && -x $path ]] || return 0
  IFS= read -r line < <("$path" --version 2>/dev/null) || true
  printf '%s' "$line"
}

tom_hw_preflight_main() {
  local root=$1 bin_dir=$2
  shift 2

  local json_mode=0 min_free_kb=${TOM_PREFLIGHT_MIN_FREE_KB:-8388608}

  while (($#)); do
    case "$1" in
      --json)
        json_mode=1
        ;;
      --min-free-gb)
        (($# >= 2)) || {
          echo "tom-hw-preflight: --min-free-gb requires a positive integer" >&2
          return 2
        }
        if [[ ! ${2:-} =~ ^[1-9][0-9]*$ ]]; then
          echo "tom-hw-preflight: invalid --min-free-gb: ${2:-}" >&2
          return 2
        fi
        min_free_kb=$(( $2 * 1024 * 1024 ))
        shift
        ;;
      --min-free-gb=*)
        if [[ ! ${1#*=} =~ ^[1-9][0-9]*$ ]]; then
          echo "tom-hw-preflight: invalid --min-free-gb: ${1#*=}" >&2
          return 2
        fi
        min_free_kb=$(( ${1#*=} * 1024 * 1024 ))
        ;;
      -h | --help)
        tom_hw_preflight_usage
        return 0
        ;;
      *)
        echo "tom-hw-preflight: unknown option: $1" >&2
        tom_hw_preflight_usage >&2
        return 2
        ;;
    esac
    shift
  done

  if [[ ! $min_free_kb =~ ^[0-9]+$ ]]; then
    echo "tom-hw-preflight: invalid TOM_PREFLIGHT_MIN_FREE_KB: $min_free_kb" >&2
    return 2
  fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "tom-hw-preflight: jq not found (required to build the preflight report)" >&2
    return 2
  fi

  local os arch platform
  os=$(uname -s 2>/dev/null || true)
  [[ -n $os ]] || os=unknown
  arch=$(uname -m 2>/dev/null || true)
  [[ -n $arch ]] || arch=unknown
  if [[ $os == "Darwin" ]]; then
    case "$arch" in
      arm64 | aarch64) platform=aarch64-apple ;;
      x86_64) platform=x86 ;;
      *) platform=unknown ;;
    esac
  else
    platform=$("$bin_dir/tom-hw-platform" 2>/dev/null || true)
    case "$platform" in
      x86 | aarch64 | aarch64-apple | aarch64-qualcomm | aarch64-n1x | aarch64-gb10) ;;
      *) platform=unknown ;;
    esac
  fi

  # --- virtualization tools/accelerator --------------------------------------
  local qemu_aarch64="" qemu_x86_64=""
  qemu_aarch64=$(command -v qemu-system-aarch64 2>/dev/null || true)
  qemu_x86_64=$(command -v qemu-system-x86_64 2>/dev/null || true)
  local qemu_aarch64_version qemu_x86_64_version
  qemu_aarch64_version=$(tom_hw_preflight_tool_version "$qemu_aarch64")
  qemu_x86_64_version=$(tom_hw_preflight_tool_version "$qemu_x86_64")

  local accel_kind=none accel_available=false accel_detail="unsupported host OS: $os"
  case "$os" in
    Darwin)
      accel_kind=hvf
      if command -v sysctl >/dev/null 2>&1; then
        local hv
        hv=$(sysctl -n kern.hv_support 2>/dev/null || true)
        if [[ $hv == "1" ]]; then
          accel_available=true
          accel_detail="kern.hv_support=1"
        else
          accel_detail="kern.hv_support=${hv:-unavailable}"
        fi
      else
        accel_detail="sysctl not found"
      fi
      ;;
    Linux)
      accel_kind=kvm
      local kvm=${TOM_PREFLIGHT_KVM_DEVICE:-/dev/kvm}
      if [[ -e $kvm && -r $kvm && -w $kvm ]]; then
        accel_available=true
        accel_detail="$kvm available"
      else
        accel_detail="$kvm missing or not accessible"
      fi
      ;;
  esac

  # --- container daemons (local probes only) ---------------------------------
  local docker_path="" colima_path="" podman_path=""
  local docker_daemon=false colima_running=false podman_ready=false
  docker_path=$(command -v docker 2>/dev/null || true)
  colima_path=$(command -v colima 2>/dev/null || true)
  podman_path=$(command -v podman 2>/dev/null || true)
  if [[ -n $docker_path ]] && docker info >/dev/null 2>&1; then
    docker_daemon=true
  fi
  if [[ -n $colima_path ]] && colima status >/dev/null 2>&1; then
    colima_running=true
  fi
  if [[ -n $podman_path ]] && podman info >/dev/null 2>&1; then
    podman_ready=true
  fi

  # --- Arch tooling / signing ------------------------------------------------
  local pacman_path makepkg_path gpg_path mkinitcpio_path ukify_path
  local xorriso_path mformat_path mmd_path mcopy_path
  pacman_path=$(command -v pacman 2>/dev/null || true)
  makepkg_path=$(command -v makepkg 2>/dev/null || true)
  gpg_path=$(command -v gpg 2>/dev/null || true)
  mkinitcpio_path=$(command -v mkinitcpio 2>/dev/null || true)
  ukify_path=$(command -v ukify 2>/dev/null || true)
  xorriso_path=$(command -v xorriso 2>/dev/null || true)
  mformat_path=$(command -v mformat 2>/dev/null || true)
  mmd_path=$(command -v mmd 2>/dev/null || true)
  mcopy_path=$(command -v mcopy 2>/dev/null || true)
  local gpg_version
  gpg_version=$(tom_hw_preflight_tool_version "$gpg_path")
  local key_configured=false
  if [[ -n ${TOM_RELEASE_SIGN_KEY:-} || -n ${TOM_REPO_SIGN_KEY:-} ]]; then
    key_configured=true
  fi

  # --- disk ------------------------------------------------------------------
  local disk_path=${TOM_PREFLIGHT_DISK_PATH:-$root}
  local available_kb=0
  local probed_kb=""
  if probed_kb=$(tom_hw_preflight_df_available_kb "$disk_path"); then
    available_kb=$probed_kb
  fi

  # --- cached preview ISO checksum state -------------------------------------
  local cache_dir=${TOM_PREFLIGHT_CACHE_DIR:-${TOM_TESTBED_CACHE:-$root/testbed/cache}}
  cache_dir=${cache_dir%/}
  local preview_name="tom-preview-aarch64.iso"
  local preview_path="$cache_dir/$preview_name"
  local sidecar_path="$preview_path.sha256"
  local preview_present=false sidecar_present=false
  local expected_sha="" actual_sha="" preview_status="missing"
  if [[ -f $preview_path ]]; then
    preview_present=true
    if [[ -f $sidecar_path ]]; then
      sidecar_present=true
      local first_line=""
      IFS= read -r first_line <"$sidecar_path" || true
      first_line=${first_line%$'\r'}
      if [[ $first_line =~ ^([0-9a-f]{64})([[:space:]]|$) ]]; then
        expected_sha=${BASH_REMATCH[1]}
        if actual_sha=$(tom_hw_preflight_sha256_file "$preview_path"); then
          if [[ $actual_sha == "$expected_sha" ]]; then
            preview_status="ok"
          else
            preview_status="checksum-mismatch"
          fi
        else
          actual_sha=""
          preview_status="unavailable"
        fi
      else
        preview_status="malformed-sidecar"
      fi
    else
      preview_status="missing-sidecar"
    fi
  fi

  local json
  json=$(jq -n \
    --arg os "$os" \
    --arg arch "$arch" \
    --arg platform "$platform" \
    --arg qemu_aarch64 "$qemu_aarch64" \
    --arg qemu_aarch64_version "$qemu_aarch64_version" \
    --arg qemu_x86_64 "$qemu_x86_64" \
    --arg qemu_x86_64_version "$qemu_x86_64_version" \
    --arg accel_kind "$accel_kind" \
    --argjson accel_available "$accel_available" \
    --arg accel_detail "$accel_detail" \
    --arg docker_path "$docker_path" \
    --argjson docker_daemon "$docker_daemon" \
    --arg colima_path "$colima_path" \
    --argjson colima_running "$colima_running" \
    --arg podman_path "$podman_path" \
    --argjson podman_ready "$podman_ready" \
    --arg pacman "$pacman_path" \
    --arg makepkg "$makepkg_path" \
    --arg gpg "$gpg_path" \
    --arg mkinitcpio "$mkinitcpio_path" \
    --arg ukify "$ukify_path" \
    --arg xorriso "$xorriso_path" \
    --arg mformat "$mformat_path" \
    --arg mmd "$mmd_path" \
    --arg mcopy "$mcopy_path" \
    --arg disk_path "$disk_path" \
    --argjson available_kb "$available_kb" \
    --argjson minimum_kb "$min_free_kb" \
    --arg cache_dir "$cache_dir" \
    --arg preview_name "$preview_name" \
    --arg preview_path "$preview_path" \
    --arg sidecar_path "$sidecar_path" \
    --argjson preview_present "$preview_present" \
    --argjson sidecar_present "$sidecar_present" \
    --arg expected_sha "$expected_sha" \
    --arg actual_sha "$actual_sha" \
    --arg preview_status "$preview_status" \
    --arg gpg_version "$gpg_version" \
    --argjson key_configured "$key_configured" '
      def tool($p): {present: ($p != ""), path: $p};
      ($qemu_aarch64 != "") as $q_a64 |
      ($qemu_x86_64 != "") as $q_x86 |
      (($os != "unknown") and ($arch != "unknown") and ($platform != "unknown")) as $host_ok |
      (if ($arch == "arm64" or $arch == "aarch64") then $q_a64
       elif ($arch == "x86_64" or $arch == "amd64") then $q_x86
       else ($q_a64 or $q_x86) end) as $qemu_present |
      ($qemu_present and $accel_available) as $virt_ok |
      (if $docker_daemon then "docker" elif $podman_ready then "podman" else "none" end) as $backends |
      ($backends != "none") as $container_ok |
      ([
        (if $pacman == "" then "pacman" else empty end),
        (if $makepkg == "" then "makepkg" else empty end),
        (if $gpg == "" then "gpg" else empty end),
        (if $mkinitcpio == "" then "mkinitcpio" else empty end),
        (if $ukify == "" then "ukify" else empty end),
        (if $xorriso == "" then "xorriso" else empty end),
        (if $mformat == "" then "mformat" else empty end),
        (if $mmd == "" then "mmd" else empty end),
        (if $mcopy == "" then "mcopy" else empty end)
      ]) as $missing_tools |
      ($missing_tools | length == 0) as $arch_tools_ok |
      (($arch_tools_ok or $container_ok)) as $arch_route_ok |
      ($available_kb >= $minimum_kb) as $disk_ok |
      ($gpg != "") as $signing_ok |
      (if $preview_status == "ok" then "ok"
       elif $preview_status == "missing" then "warning"
       else "fail" end) as $preview_check |
      {
        schema: 1,
        host: {
          os: $os,
          arch: $arch,
          platform: $platform,
          ready: $host_ok
        },
        virtualization: {
          qemu: {
            aarch64: {present: $q_a64, path: $qemu_aarch64, version: $qemu_aarch64_version},
            x86_64: {present: $q_x86, path: $qemu_x86_64, version: $qemu_x86_64_version}
          },
          accelerator: {
            kind: $accel_kind,
            available: $accel_available,
            detail: $accel_detail
          },
          ready: $virt_ok
        },
        container: {
          docker: {present: ($docker_path != ""), path: $docker_path, daemon: $docker_daemon},
          colima: {present: ($colima_path != ""), path: $colima_path, running: $colima_running},
          podman: {present: ($podman_path != ""), path: $podman_path, ready: $podman_ready},
          backend: $backends,
          ready: $container_ok
        },
        arch_tooling: {
          tools: {
            pacman: tool($pacman),
            makepkg: tool($makepkg),
            gpg: tool($gpg),
            mkinitcpio: tool($mkinitcpio),
            ukify: tool($ukify),
            xorriso: tool($xorriso),
            mformat: tool($mformat),
            mmd: tool($mmd),
            mcopy: tool($mcopy)
          },
          missing: $missing_tools,
          ready: $arch_tools_ok
        },
        disk: {
          path: $disk_path,
          available_kb: $available_kb,
          minimum_kb: $minimum_kb,
          sufficient: $disk_ok
        },
        cache: {
          directory: $cache_dir,
          preview_iso: {
            name: $preview_name,
            path: $preview_path,
            present: $preview_present,
            sidecar_path: $sidecar_path,
            sidecar_present: $sidecar_present,
            expected_sha256: $expected_sha,
            actual_sha256: $actual_sha,
            status: $preview_status
          }
        },
        signing: {
          gpg: {present: $signing_ok, path: $gpg, version: $gpg_version},
          key_configured: $key_configured,
          ready: $signing_ok
        },
        checks: {
          host: (if $host_ok then "ok" else "fail" end),
          disk: (if $disk_ok then "ok" else "fail" end),
          virtualization: (if $virt_ok then "ok" else "fail" end),
          arch_tooling: (if $arch_tools_ok then "ok" else "fail" end),
          container: (if $container_ok then "ok" else "fail" end),
          arch_route: (if $arch_route_ok then "ok" else "fail" end),
          signing: (if $signing_ok then "ok" else "fail" end),
          preview_iso: $preview_check
        },
        blocking: ([
          (if $host_ok then empty else "host" end),
          (if $disk_ok then empty else "disk" end),
          (if $virt_ok then empty else "virtualization" end),
          (if $arch_route_ok then empty else "arch_route" end),
          (if $signing_ok then empty else "signing" end),
          (if $preview_check == "fail" then "preview_iso" else empty end)
        ]),
        warnings: ([
          (if $preview_check == "warning" then "preview_iso" else empty end),
          (if ($signing_ok and ($key_configured | not)) then "signing_key" else empty end)
        ]),
        ready: ($host_ok and $disk_ok and $virt_ok and $arch_route_ok and $signing_ok and ($preview_check != "fail")),
        hints: ([
          (if ($host_ok | not) then "Set a supported host environment: ensure uname -s/-m and bin/tom-hw-platform report an OS, architecture and platform." else empty end),
          (if ($disk_ok | not) then "Free at least \($minimum_kb) KiB under \($disk_path) (currently \($available_kb) KiB available); remove old runs/build artifacts or use a larger disk." else empty end),
          (if ($virt_ok | not) and ($qemu_present | not) then "Install QEMU so the needed qemu-system binary is on PATH (macOS: brew install qemu; Arch: pacman -S qemu-full)." else empty end),
          (if ($virt_ok | not) and ($accel_available | not) then (
            if $accel_kind == "hvf" then "Enable Apple Hypervisor.framework (sysctl kern.hv_support=1) or run on a supported Mac host."
            elif $accel_kind == "kvm" then "Make KVM accessible (load kvm, add the user to the kvm group, check /dev/kvm) or run on a KVM-capable host."
            else "Use a host with HVF or KVM acceleration for the testbed VM slices." end
          ) else empty end),
          (if ($arch_route_ok | not) and ($missing_tools | length > 0) then "Install the Arch tooling (\($missing_tools | join(", "))) on an Arch host/container, or run an Arch container/VM." else empty end),
          (if ($arch_route_ok | not) and ($docker_path != "") and ($docker_daemon | not) then "The docker CLI is present but the daemon is not reachable; start the Docker daemon/compatible runtime and retry." else empty end),
          (if ($arch_route_ok | not) and ($colima_path != "") and ($colima_running | not) then "colima is installed but not running; start it with: colima start" else empty end),
          (if ($arch_route_ok | not) and ($podman_path != "") and ($podman_ready | not) then "The podman CLI is present but not ready; initialize/start podman (for example: podman machine init && podman machine start)." else empty end),
          (if ($arch_route_ok | not) and ($docker_path == "") and ($podman_path == "") then "Install Docker or podman for an Arch container route." else empty end),
          (if ($signing_ok | not) then "Install gnupg/gpg for package and release signing; never commit private keys." else empty end),
          (if ($signing_ok and ($key_configured | not)) then "No release signing key is configured in the environment (set TOM_RELEASE_SIGN_KEY or TOM_REPO_SIGN_KEY only in the build environment when signing)." else empty end),
          (if $preview_status == "missing" then "Preview ISO is not cached yet; run testbed/bin/tom-build-preview when testing the preview VM." else empty end),
          (if $preview_status == "missing-sidecar" then "Preview ISO \($preview_name) has no .sha256 sidecar; rebuild it with testbed/bin/tom-build-preview." else empty end),
          (if $preview_status == "checksum-mismatch" then "Preview ISO \($preview_name) checksum does not match its .sha256 sidecar; rebuild or remove the cached file." else empty end),
          (if $preview_status == "malformed-sidecar" then "Fix or regenerate the preview ISO .sha256 sidecar (expected 64 lowercase hex digits and a filename)." else empty end),
          (if $preview_status == "unavailable" then "No SHA-256 tool found (shasum or sha256sum); install coreutils or verify the preview ISO checksum." else empty end)
        ])
      }')

  if ((json_mode)); then
    printf '%s\n' "$json"
  else
    jq -r '
      def status_upper: ascii_upcase;
      "Tom preflight",
      "host: \(.checks.host | status_upper) \(.host.os) \(.host.arch) (platform \(.host.platform))",
      "virtualization: \(.checks.virtualization | status_upper) qemu-aarch64=\(if .virtualization.qemu.aarch64.present then .virtualization.qemu.aarch64.path else "missing" end) qemu-x86_64=\(if .virtualization.qemu.x86_64.present then .virtualization.qemu.x86_64.path else "missing" end) accelerator=\(.virtualization.accelerator.kind) available=\(.virtualization.accelerator.available) (\(.virtualization.accelerator.detail))",
      "container: \(.checks.container | status_upper) docker=\(if .container.docker.present then .container.docker.path else "missing" end) daemon=\(.container.docker.daemon) colima=\(if .container.colima.present then .container.colima.path else "missing" end) running=\(.container.colima.running) podman=\(if .container.podman.present then .container.podman.path else "missing" end) ready=\(.container.podman.ready) backend=\(.container.backend)",
      "arch tooling: \(.checks.arch_tooling | status_upper) missing=\(if (.arch_tooling.missing | length) > 0 then (.arch_tooling.missing | join(",")) else "none" end) tools=\([.arch_tooling.tools | to_entries[] | select(.value.present) | .key] | join(","))",
      "disk: \(.checks.disk | status_upper) \(.disk.path) available=\(.disk.available_kb) KiB minimum=\(.disk.minimum_kb) KiB",
      "cache preview ISO: \(.checks.preview_iso | status_upper) \(.cache.preview_iso.path) status=\(.cache.preview_iso.status) present=\(.cache.preview_iso.present) sidecar=\(.cache.preview_iso.sidecar_present)\(if .cache.preview_iso.expected_sha256 != "" then " expected=\(.cache.preview_iso.expected_sha256)" else "" end)\(if .cache.preview_iso.actual_sha256 != "" then " actual=\(.cache.preview_iso.actual_sha256)" else "" end)",
      "signing: \(.checks.signing | status_upper) gpg=\(if .signing.gpg.present then .signing.gpg.path else "missing" end) key_configured=\(.signing.key_configured)",
      "arch route: \(.checks.arch_route | status_upper)",
      "result: \(if .ready then "READY" else "NOT READY" end)\(if (.blocking | length) > 0 then " (blocking: \(.blocking | join(", ")))" else "" end)\(if (.warnings | length) > 0 then " (warnings: \(.warnings | join(", ")))" else "" end)",
      (if (.hints | length) > 0 then "hints:" else empty end),
      (.hints[] | "  - \(.)")
    ' <<<"$json"
  fi

  if [[ $(jq -r '.ready' <<<"$json") == "true" ]]; then
    return 0
  fi
  return 1
}
