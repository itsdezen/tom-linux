#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Clears tty1-tty6 before a display
# manager stops so typed passwords/keystrokes are not echoed back on the VT.
# Each tty is cleared in its own process with its own time limit, so one
# suspended tty (Ctrl+S) does not block the others.

set -u

for tty in /dev/tty[1-6]; do
  [[ -c $tty ]] || continue
  # shellcheck disable=SC2016 # $1 is expanded by the inner sh
  timeout 2 sh -c 'printf "\033[H\033[2J\033[3J" > "$1"' sh "$tty" &
done
wait
exit 0
