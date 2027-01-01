#!/bin/bash
# Bootstrap for hardware leaves: locate the Tom tree and load runtime helpers.

# shellcheck shell=bash

if [[ -z ${TOM_ROOT:-} || ! -f ${TOM_ROOT}/lib/tom/hw.sh ]]; then
  _hw_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
  while [[ $_hw_dir != "/" && ! -f "$_hw_dir/lib/tom/hw.sh" ]]; do
    _hw_dir=$(dirname -- "$_hw_dir")
  done
  TOM_ROOT=$_hw_dir
  unset _hw_dir
fi

# shellcheck disable=SC1090
source "$TOM_ROOT/lib/tom/common.sh"
# shellcheck disable=SC1090
source "$TOM_ROOT/lib/tom/hw.sh"
export TOM_HW_DEFAULTS_DIR=${TOM_HW_DEFAULTS_DIR:-$TOM_ROOT/install/hardware/defaults}
