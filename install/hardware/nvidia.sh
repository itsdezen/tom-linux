#!/bin/bash
# Install and configure the NVIDIA driver for detected NVIDIA GPUs.
#
# The NVIDIA N1x laptop's on-package GPU (10de:2e06) is handled by platform
# hardware policy: whether the GPU may drive the panel depends on the system
# firmware and on the DKMS build, and there are no 32-bit libraries.

set -euo pipefail
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if tom-hw-aarch64-n1x; then
  echo "NVIDIA N1x platform detected; GPU driver policy is owned by the platform hardware layer"
  exit 0
fi

if ! tom-hw-nvidia; then
  exit 0
fi

# No 32-bit libraries here. Only game launchers run 32-bit code, and their
# installers add the driver's lib32 package themselves.
packages=()
has_gsp=0
if tom-hw-nvidia-gsp; then
  has_gsp=1
  packages=(linux-tom-nvidia-open nvidia-utils libva-nvidia-driver)
  # Arch builds the module for its own kernel.
  if tom-hw-x86 && tom_hw_pkg_present linux; then
    packages[0]=nvidia-open
  fi
elif tom-hw-nvidia-without-gsp && tom-hw-x86; then
  installed_r580=()
  for pkg in nvidia-580xx-dkms linux-tom-nvidia-580xx linux-tom-eevdf-nvidia-580xx linux-tom-muqss-nvidia-580xx; do
    if tom_hw_pkg_present "$pkg"; then
      installed_r580+=("$pkg")
    fi
  done
  module_pkgbases=$(cat "$(tom_target_path /usr/lib/modules)"/*/pkgbase 2>/dev/null | sort -u || true)
  if (( ${#installed_r580[@]} )); then
    packages=("${installed_r580[@]}" nvidia-580xx-utils)
  elif tom_hw_pkg_present linux-tom && [[ $module_pkgbases == "linux-tom" ]]; then
    packages=(linux-tom-nvidia-580xx nvidia-580xx-utils)
  else
    packages=(nvidia-580xx-dkms nvidia-580xx-utils)
  fi
fi

# Bail if no supported GPU.
if (( ${#packages[@]} == 0 )); then
  echo "No compatible driver for your NVIDIA GPU. See: https://wiki.archlinux.org/title/NVIDIA"
  exit 0
fi

# nvidia-utils disables nouveau, and an initramfs that asks for a missing module is
# not built. Without the kernel module, which comes first, all of it stays out.
if [[ -n ${TOM_PKG_PENDING_FILE:-} ]] &&
  ! tom_hw_pkg_present "${packages[0]}" && ! tom_hw_pkg_offered "${packages[0]}"; then
  echo "NVIDIA driver ${packages[0]} is in no repository of this system; keeping nouveau" >&2
  printf '%s\n' "${packages[0]}" >>"$TOM_PKG_PENDING_FILE"
  exit 0
fi

# Local models run in Podman, which reaches the GPU through the CDI spec the
# container toolkit writes.
packages+=(nvidia-container-toolkit)

TOM_PKG_DEFER=1 tom_hw_pkg_add "${packages[@]}"

# Dynamic Boost raises mobile RTX power ceilings above the firmware fallback
# (e.g. 95 W -> 175 W); NVDA0820 is the ACPI NVPCF device it talks to, so
# gating on it keeps nvidia-powerd off desktops and unsupported laptops.
acpi_devices=$(tom_hw_sys_path bus/acpi/devices)
if (( has_gsp )) && tom-hw-battery &&
  compgen -G "$acpi_devices/NVDA0820:*" >/dev/null; then
  tom_hw_service_enable nvidia-powerd.service
fi

# Configure modprobe for early KMS.
modprobe_dir=$(tom_target_path /etc/modprobe.d)
mkdir -p "$modprobe_dir"
cat >"$modprobe_dir/nvidia-tom.conf" <<'EOF'
options nvidia_drm modeset=1
EOF

# Configure mkinitcpio for early loading.
initramfs_dir=$(tom_target_path /etc/mkinitcpio.conf.d)
mkdir -p "$initramfs_dir"
cat >"$initramfs_dir/nvidia-tom.conf" <<'EOF'
MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)
EOF
