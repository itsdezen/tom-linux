#!/bin/bash
# Install one Tom package's files into a package staging root (pkgdir).
#
# Usage: packages/install-files.sh <package> <destdir> [source-root] [download-dir]
#
# download-dir holds the unpacked sources of a recipe that has any.
#
# This is the single file-ownership map for packages/*/PKGBUILD. It installs the
# runtime tree under /usr/share/tom so repo checkouts and installed systems use
# the same relative layout, and creates small /usr/bin launchers that exec the
# real script (so BASH_SOURCE resolves /usr/share/tom and its libraries/assets).

set -euo pipefail

die() {
  echo "install-files: $*" >&2
  exit 1
}

usage() {
  echo "Usage: packages/install-files.sh <package> <destdir> [source-root] [download-dir]" >&2
}

if [[ ${1:-} == "-h" || ${1:-} == "--help" ]]; then
  usage
  exit 0
fi

(($# >= 2)) || {
  usage
  exit 2
}

package=$1
dest_root=${2%/}
src_root=${3:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}
src_root=${src_root%/}

[[ -n $dest_root ]] || die "destination root must not be /"
[[ -d $src_root ]] || die "source root not found: $src_root"
mkdir -p "$dest_root"

install_file() {
  local src_rel=$1 dest_rel=$2 mode=$3
  local src="$src_root/$src_rel" dest="$dest_root/$dest_rel"
  [[ -f $src ]] || die "missing source file: $src_rel"
  mkdir -p "$(dirname -- "$dest")"
  cp "$src" "$dest"
  chmod "$mode" "$dest"
}

install_tree() {
  local src_rel=$1 dest_rel=$2
  local src="$src_root/$src_rel" dest="$dest_root/$dest_rel"
  [[ -d $src ]] || die "missing source directory: $src_rel"
  mkdir -p "$dest"
  cp -R "$src/." "$dest/"
  # Never ship local Python bytecode caches or macOS metadata from a checkout.
  find "$dest" -depth \( -name '__pycache__' -o -name '*.pyc' -o -name '*.pyo' \
    -o -name '.DS_Store' \) -exec rm -rf {} +
  find "$dest" -type d -exec chmod 0755 {} +
}

install_wrapper() {
  local name=$1 target=$2
  local dest="$dest_root/usr/bin/$name"
  mkdir -p "$(dirname -- "$dest")"
  {
    echo '#!/bin/sh'
    echo 'set -eu'
    printf 'exec /usr/share/tom/%s "$@"\n' "$target"
  } >"$dest"
  chmod 0755 "$dest"
}

install_bin_script() {
  local rel=$1
  local name=${rel##*/}
  install_file "$rel" "usr/share/tom/$rel" 0755
  install_wrapper "$name" "$rel"
}

install_lib() {
  local name=$1
  install_file "lib/tom/$name" "usr/share/tom/lib/tom/$name" 0644
}

install_doc() {
  local name=$1
  install_file "docs/$name" "usr/share/tom/docs/$name" 0644
}

install_unit() {
  local src_rel=$1 dest_rel=$2
  install_file "$src_rel" "$dest_rel" 0644
}

case "$package" in
  tom)
    install_file VERSION usr/share/tom/VERSION 0644
    install_file README.md usr/share/tom/README.md 0644
    install_doc architecture.md
    install_doc manual.md
    install_file shell/polkit/org.tom.catalog.policy \
      usr/share/polkit-1/actions/org.tom.catalog.policy 0644
    install_file shell/polkit/org.tom.region.policy \
      usr/share/polkit-1/actions/org.tom.region.policy 0644
    install_file default/sysusers.d/tom-build.conf \
      usr/lib/sysusers.d/tom-build.conf 0644
    install_bin_script bin/tom
    install_bin_script bin/tom-version
    for rel in \
      bin/tom-app-install bin/tom-app-remove bin/tom-app-search \
      bin/tom-module-add bin/tom-module-apply bin/tom-module-list \
      bin/tom-module-plan bin/tom-module-remove bin/tom-module-show \
      bin/tom-pkg-add bin/tom-pkg-aur-add bin/tom-pkg-defaults \
      bin/tom-pkg-drop bin/tom-pkg-missing bin/tom-pkg-present \
      bin/tom-package-build bin/tom-package-render \
      bin/tom-repo-build bin/tom-mirror-build bin/tom-repo-catalog-index \
      bin/tom-release bin/tom-release-repo bin/tom-release-upload bin/tom-brand-export \
      bin/tom-system-info bin/tom-i18n bin/tom-migrate bin/tom-update-apply bin/tom-update-channel \
      bin/tom-update-check bin/tom-update-rollback bin/tom-update-status \
      bin/tom-catalog bin/tom-catalog-install bin/tom-catalog-list \
      bin/tom-catalog-plan bin/tom-catalog-remove bin/tom-catalog-status \
      bin/tom-catalog-transact \
      bin/tom-modules bin/tom-modules-add bin/tom-modules-apply \
      bin/tom-modules-list bin/tom-modules-plan bin/tom-modules-remove \
      bin/tom-modules-transact bin/tom-region-locale bin/tom-region-timezone \
      bin/tom-autologin bin/tom-notification-send; do
      [[ -f $src_root/$rel ]] || die "missing bin script: $rel"
      install_bin_script "$rel"
    done
    for lib in \
      common.sh backend.sh online.sh pkg.sh manifest.sh resolver.sh state.sh \
      materialize.sh plan.sh services.sh catalog.sh validate.jq \
      repo_builder.py vercmp.py package_set.py pacman_keyring.py package_recipe.py repo_catalog.py update.sh catalog-jobs.sh \
      i18n.py i18n.sh modules.sh release.py release_repo.py release_upload.py brand_export.py \
      clear-vt.sh LICENSE.Apache-2.0 LICENSE.MIT; do
      install_lib "$lib"
    done
    install_tree branding usr/share/tom/branding
    install_tree modules usr/share/tom/modules
    install_tree catalog usr/share/tom/catalog
    install_tree i18n usr/share/tom/i18n
    install_tree install/release usr/share/tom/install/release
    for list in \
      tom-base.packages tom-aarch64.packages tom-x86_64-only.packages \
      tom-aarch64-apple.packages tom-aarch64-qualcomm.packages \
      tom-aarch64-n1x.packages tom-aarch64-gb10.packages \
      tom-hardware-candidates.packages tom-hardware-candidates-x86_64.packages \
      tom-hardware-candidates-aarch64.packages \
      tom-modules.packages tom-modules-x86_64.packages tom-modules-aarch64.packages; do
      install_file "install/$list" "usr/share/tom/install/$list" 0644
    done
    ;;
  tom-settings)
    # Glob all tom-settings-* commands and settings-*.sh helpers so future
    # commands (for example tom-settings-path/edit/diff/refresh from M1S14)
    # are packaged automatically without editing this list.
    for path in "$src_root"/bin/tom-settings-*; do
      [[ -f $path ]] || die "missing tom-settings command"
      install_bin_script "${path#"$src_root"/}"
    done
    for path in "$src_root"/bin/tom-display-*; do
      [[ -f $path ]] || continue
      install_bin_script "${path#"$src_root"/}"
    done
    for lib in settings.sh config-edit.sh config-helpers.sh displays.sh files-bookmarks.sh; do
      install_lib "$lib"
    done
    for path in "$src_root"/lib/tom/settings-*.sh; do
      [[ -f $path ]] || continue
      install_lib "${path##*/}"
    done
    install_tree shell/settings usr/share/tom/shell/settings
    install_file packages/tom-settings/tom-settings.desktop \
      usr/share/applications/tom-settings.desktop 0644
    ;;
  tom-desktop)
    for rel in \
      bin/tom-style-list bin/tom-style-set bin/tom-style-show \
      bin/tom-theme-apply bin/tom-theme-list bin/tom-theme-set bin/tom-theme-show \
      bin/tom-keyboard-apply bin/tom-keyboard-bind bin/tom-keyboard-cheatsheet \
      bin/tom-keyboard-list bin/tom-keyboard-preset bin/tom-keyboard-reset \
      bin/tom-keyboard-show bin/tom-keyboard-super-position bin/tom-keyboard-workspace-mode bin/tom-lock \
      bin/tom-welcome bin/tom-welcome-record bin/tom-welcome-tools bin/tom-window bin/tom-help-show \
      bin/tom-help-diagnostics bin/tom-keyboard-input-methods bin/tom-menu-select \
      bin/tom-restart-xcompose bin/tom-dictation bin/tom-dictation-voxtype; do
      install_bin_script "$rel"
    done
    for lib in theme-files.sh theme-render.sh theme.sh style.sh keyboard.sh keybindings.sh welcome.sh help.sh; do
      install_lib "$lib"
    done
    install_file shell/polkit/org.tom.welcome.policy \
      usr/share/polkit-1/actions/org.tom.welcome.policy 0644
    install_file shell/shell.qml usr/share/tom/shell/shell.qml 0644
    install_file shell/greeter.qml usr/share/tom/shell/greeter.qml 0644
    install_file shell/menu-select.qml usr/share/tom/shell/menu-select.qml 0644
    install_file shell/Skeleton.qml usr/share/tom/shell/Skeleton.qml 0644
    install_file shell/LICENSE.MIT usr/share/tom/shell/LICENSE.MIT 0644
    install_tree shell/catalog usr/share/tom/shell/catalog
    install_tree shell/emoji usr/share/tom/shell/emoji
    install_tree shell/help usr/share/tom/shell/help
    install_tree shell/services usr/share/tom/shell/services
    install_tree shell/models usr/share/tom/shell/models
    install_tree shell/ui usr/share/tom/shell/ui
    install_tree shell/pam usr/share/tom/shell/pam
    install_tree shell/i18n usr/share/tom/shell/i18n
    install_tree shell/welcome usr/share/tom/shell/welcome
    install_tree styles usr/share/tom/styles
    install_tree themes usr/share/tom/themes
    install_tree branding/icons/Tom usr/share/icons/Tom
    install_tree config usr/share/tom/config
    # config/hypr/tests is a development-only fixture (see packages/dev-only.list).
    rm -rf "$dest_root/usr/share/tom/config/hypr/tests"
    install_tree config/hypr/user etc/skel/.config/hypr
    install_file config/zsh/user.zshrc etc/skel/.zshrc 0644
    install_file config/zsh/user.zshenv etc/skel/.zshenv 0644
    install_file config/readline/user.inputrc etc/skel/.inputrc 0644
    install_file config/user-defaults/starship.toml etc/skel/.config/starship.toml 0644
    install_file config/user-defaults/tmux.conf etc/skel/.tmux.conf 0644
    install_file config/user-defaults/btop.conf etc/skel/.config/btop/btop.conf 0644
    install_file config/user-defaults/superfile/config.toml etc/skel/.config/superfile/config.toml 0644
    install_file config/user-defaults/superfile/hotkeys.toml etc/skel/.config/superfile/hotkeys.toml 0644
    install_file config/user-defaults/nvim/.config/nvim/init.lua \
      etc/skel/.config/nvim/init.lua 0644
    install_file config/user-defaults/nvim/.config/nvim/lua/config/lazy.lua \
      etc/skel/.config/nvim/lua/config/lazy.lua 0644
    install_file config/user-defaults/nvim/.config/nvim/lua/plugins/example.lua \
      etc/skel/.config/nvim/lua/plugins/example.lua 0644
    install_file config/user-defaults/mise/config.toml \
      etc/skel/.config/mise/config.toml 0644
    install_file config/user-defaults/gtk-3.0/bookmarks \
      etc/skel/.config/gtk-3.0/bookmarks 0644
    install_file config/user-defaults/gtk-4.0/bookmarks \
      etc/skel/.config/gtk-4.0/bookmarks 0644
    for file in "$src_root"/packages/tom-desktop/migrations/*.sh; do
      [[ -f $file ]] || continue
      install_file "packages/tom-desktop/migrations/${file##*/}" \
        "usr/lib/tom/migrations/${file##*/}" 0755
    done
    install_file default/profile.d/tom-editor.sh etc/profile.d/tom-editor.sh 0644
    # Fcitx system defaults come from the runtime config tree (also shipped
    # read-only under /usr/share/tom/config for input-method setup); default/**
    # stays as the inert reference copy.
    install_tree config/fcitx5 etc/xdg/fcitx5
    install_file default/wireplumber/50-tom-bluetooth.conf \
      usr/share/wireplumber/wireplumber.conf.d/50-tom-bluetooth.conf 0644
    install_file default/xdg-desktop-portal/hyprland-portals.conf \
      etc/xdg/xdg-desktop-portal/hyprland-portals.conf 0644
    install_file default/uwsm/env.d/10-tom \
      usr/share/uwsm/env.d/10-tom 0644
    install_file default/wayland-sessions/tom.desktop \
      usr/share/wayland-sessions/tom.desktop 0644
    install_file default/systemd/logind.conf.d/10-tom-power-button.conf \
      usr/lib/systemd/logind.conf.d/10-tom-power-button.conf 0644
    install_file default/systemd/logind.conf.d/20-tom-lid.conf \
      usr/lib/systemd/logind.conf.d/20-tom-lid.conf 0644
    install_file default/sysctl/90-tom-file-watchers.conf usr/lib/sysctl.d/90-tom-file-watchers.conf 0644
    # Shared defaults; see THIRD-PARTY-NOTICES.md and lib/tom/LICENSE.Apache-2.0.
    #
    # Safe active system defaults. Every default/** file also ships read-only
    # under /usr/share/tom/default/** (tom-hw); the mappings below put the safe
    # subset where the desktop/tools read it.
    install_file default/fontconfig/conf.avail/50-tom.conf \
      usr/share/fontconfig/conf.avail/50-tom.conf 0644
    mkdir -p "$dest_root/etc/fonts/conf.d"
    ln -sfn ../../../usr/share/fontconfig/conf.avail/50-tom.conf \
      "$dest_root/etc/fonts/conf.d/50-tom.conf"
    install_file default/xdg-terminal-exec/hyprland-xdg-terminals.list \
      usr/share/xdg-terminal-exec/hyprland-xdg-terminals.list 0644
    install_file default/gpg/dirmngr.conf etc/skel/.gnupg/dirmngr.conf 0644
    install_file default/xcompose etc/skel/.XCompose 0644
    install_file default/firefox/policies.json \
      usr/lib/firefox/distribution/policies.json 0644
    install_file default/wireplumber/wireplumber.conf.d/alsa-soft-mixer.conf \
      usr/share/wireplumber/wireplumber.conf.d/alsa-soft-mixer.conf 0644
    install_file default/systemd/timesyncd.conf.d/10-tom.conf \
      usr/lib/systemd/timesyncd.conf.d/10-tom.conf 0644
    install_file default/systemd/zram-generator.conf.d/90-tom.conf \
      usr/lib/systemd/zram-generator.conf.d/90-tom.conf 0644
    install_file default/systemd/user/tom-fcitx5.service \
      usr/lib/systemd/user/tom-fcitx5.service 0644
    install_file default/systemd/user/app.slice.d/10-oomd.conf \
      usr/lib/systemd/user/app.slice.d/10-oomd.conf 0644
    install_file default/systemd/user/wireplumber.service.d/10-tom-camera-access.conf \
      usr/lib/systemd/user/wireplumber.service.d/10-tom-camera-access.conf 0644
    install_file default/systemd/user/wireplumber.service.d/20-tom-soundwire.conf \
      usr/lib/systemd/user/wireplumber.service.d/20-tom-soundwire.conf 0644
    install_file default/systemd/system/fprintd.service.d/10-stop-timeout.conf \
      usr/lib/systemd/system/fprintd.service.d/10-stop-timeout.conf 0644
    install_file default/systemd/system/plocate-updatedb.service.d/10-tom.conf \
      usr/lib/systemd/system/plocate-updatedb.service.d/10-tom.conf 0644
    install_file default/systemd/system/supergfxd.service.d/delay-start.conf \
      usr/lib/systemd/system/supergfxd.service.d/delay-start.conf 0644
    install_file default/systemd/system/tom-hibernate-swap.service \
      usr/lib/systemd/system/tom-hibernate-swap.service 0644
    install_file default/systemd/system-sleep/tom-sleep-stats \
      usr/lib/systemd/system-sleep/tom-sleep-stats 0755
    # etc/** is our own drop-in/config tree; it is installed at the same
    # relative paths under /etc/**, as in the upstream layout. sudoers files get
    # sudo-required mode 0440.
    install_tree etc etc
    chmod 0440 "$dest_root"/etc/sudoers.d/tom-*
    mkdir -p "$dest_root/etc/systemd/system/graphical.target.wants"
    ln -sfn ../tom-clear-vt.service \
      "$dest_root/etc/systemd/system/graphical.target.wants/tom-clear-vt.service"
    #
    # Deliberately left under /usr/share/tom/default/** only (not active system
    # files):
    #   default/systemd/faster-shutdown.conf, default/systemd/user@.service.d/
    #     faster-shutdown.conf, default/systemd/manager/10-tom-limits.conf:
    #     superseded by Tom's existing etc/systemd/{system,user}.conf.d/
    #     {10-faster-shutdown,20-tom-nofile}.conf; do not install duplicate
    #     timeout/NOFILE drop-ins (user timeout stays 2s, not 5s).
    #   default/uwsm/default: reference defaults sourced by the active
    #     default/uwsm/env.d/10-tom; no separate launcher helper is shipped, so
    #     only the env file and Wayland session entry are active.
    #   default/systemd/system/systemd-logind.service.d/
    #     10-tom-hibernate-swap.conf: makes logind offer hibernation without any
    #     swap, so it belongs to a hibernation setup, which Tom does not have
    #     yet. tom-hibernate-swap.service above stays disabled until then.
    #   default/systemd/user/tom-speaker-tuning.service: `tom audio tuning on`
    #     copies it to the user's units on a laptop that has a tuning.
    #   default/input-methods/{configure,typing_setup}.py and presets.json: run
    #     from there by `tom keyboard input-methods`. indicator.py is not used:
    #     the bar shows layouts, and the tray shows the input method.
    #   default/environment.d/10-tom-fcitx.conf: config/hypr/environment.lua and
    #     the input-methods module set these variables where fcitx5 is there.
    #   default/systemd/user/tom-fcitx5.service: restarts fcitx5 if it stops.
    #   default/systemd/user/tom-camera-*.service: camera tuning/relay/setup units.
    #   default/camera/tunings/** and default/systemd/user/tom-camera-*: need the camera helpers.
    #   default/voxtype/config.toml: copied by `tom dictation install voxtype`
    #     (online-only through the dictation module; not active in /etc/skel).
    #   default/i18n/** (50 languages): reference catalogs; Tom's runtime UI
    #     catalogs use the English base and each shipped translation.
    #   default/fcitx5/** and default/bash/env-bootstrap are inert reference
    #   copies: active fcitx defaults come from config/fcitx5; default/bash/envs
    #   and env-bootstrap are installed under /usr/share/tom/default for
    #   /etc/profile.d/tom.sh and the skel bashrc.
    # The logind/Wi-Fi drop-ins above only set safe values; Tom's shell and
    # Hyprland lid hook handle locking, and no separate power helper is required.
    ;;
  tom-hw)
    for path in "$src_root"/bin/tom-hw-*; do
      [[ -f $path ]] || die "missing hardware helper: ${path##*/}"
      install_bin_script "${path#"$src_root"/}"
    done
    for rel in \
      bin/tom-rollcall bin/tom-apply-hardware bin/tom-provision-hardware \
      bin/tom-audio-tuning bin/tom-camera bin/tom-camera-tuning bin/tom-camera-relay \
      bin/tom-camera-guard bin/tom-camera-relay-daemon \
      bin/tom-audio-output-sink bin/tom-restart-audio bin/tom-hibernation-encrypted \
      bin/tom-capture-qr bin/tom-capture-webcam-list bin/tom-lifecycle-dispatch; do
      install_bin_script "$rel"
    done
    for lib in hw.sh seat-notify.sh provision.sh software_rendering.py camera.py camera_relay_daemon.py hw-rollcall.schema.json hw-preflight.sh hw-preflight.schema.json; do
      install_lib "$lib"
    done
    install_tree install/hardware usr/share/tom/install/hardware
    install_file install/platform/apple-common.sh \
      usr/lib/tom/lib/apple-platform.sh 0644
    install_file install/provisioning/tom-provision-hardware.service \
      usr/share/tom/install/provisioning/tom-provision-hardware.service 0644
    install_unit install/provisioning/tom-provision-hardware.service \
      usr/lib/systemd/system/tom-provision-hardware.service
    # Apply a matching laptop camera tuning at login; the relay and guard units
    # themselves are rendered per user by `tom camera tuning on`.
    install_file default/systemd/user/tom-camera-setup.service \
      usr/lib/systemd/user/tom-camera-setup.service 0644
    mkdir -p "$dest_root/usr/lib/systemd/user/graphical-session.target.wants"
    ln -sfn ../tom-camera-setup.service \
      "$dest_root/usr/lib/systemd/user/graphical-session.target.wants/tom-camera-setup.service"
    # All default/** assets (audio tunings, shared defaults,
    # 50-language i18n data, camera tunings, input-method scripts, splash
    # layouts, systemd templates) ship read-only here; safe active drop-ins are
    # mapped by tom-desktop/tom-hw above and below.
    install_tree default usr/share/tom/default
    install_tree default/alsa/ucm2 usr/share/alsa/ucm2
    install_file default/udev/shure-mv7plus.rules \
      etc/udev/rules.d/62-shure-mv7plus.rules 0644
    ;;
  tom-cursors)
    for rel in \
      bin/tom-cursor-build bin/tom-cursor-install bin/tom-cursor-remove \
      bin/tom-cursor-status; do
      install_bin_script "$rel"
    done
    install_lib cursor.sh
    install_tree cursors usr/share/tom/cursors
    ;;
  tom-keyring)
    install_file packages/tom-keyring/tom.gpg usr/share/pacman/keyrings/tom.gpg 0644
    install_file packages/tom-keyring/tom-trusted usr/share/pacman/keyrings/tom-trusted 0644
    install_file packages/tom-keyring/tom-revoked usr/share/pacman/keyrings/tom-revoked 0644
    install_file packages/tom-keyring/90-tom-keyring.hook \
      usr/share/libalpm/hooks/90-tom-keyring.hook 0644
    ;;
  tom-boot)
    for rel in \
      bin/tom-boot-rebuild bin/tom-boot-chain bin/tom-boot-rollback bin/tom-root-build \
      bin/tom-iso-build bin/tom-live-build bin/tom-installer bin/tom-installer-profile \
      bin/tom-macos-installer; do
      [[ -f $src_root/$rel ]] || die "missing bin script: $rel"
      install_bin_script "$rel"
    done
    for lib in boot.sh boot_chain.py boot_rollback.py root_build.py target_chroot.py posix_acl.py installer_profile.py choices.py \
      iso_build.py live_build.py installer.py installer_tui.py preflight.py macos_installer.py; do
      install_lib "$lib"
    done
    for rel in 05-tom-boot-save 85-tom-boot-chain 95-tom-boot-finalize; do
      install_file "packages/tom-boot/$rel.hook" "usr/share/libalpm/hooks/$rel.hook" 0644
    done
    for file in "$src_root"/packages/tom-boot/migrations/*.sh; do
      [[ -f $file ]] || continue
      install_file "packages/tom-boot/migrations/${file##*/}" \
        "usr/lib/tom/migrations/${file##*/}" 0755
    done
    install_unit install/provisioning/tom-boot-rollback.service \
      usr/lib/systemd/system/tom-boot-rollback.service
    # Enabled by the package, so that systems installed earlier have it too.
    mkdir -p "$dest_root/usr/lib/systemd/system/sysinit.target.wants"
    ln -sf ../tom-boot-rollback.service "$dest_root/usr/lib/systemd/system/sysinit.target.wants/"
    install_tree install/profiles usr/share/tom/install/profiles
    install_tree install/installer usr/share/tom/install/installer
    install_tree install/live usr/share/tom/install/live
    install_tree install/macos usr/share/tom/install/macos
    ;;
  tom-apple-boot)
    for rel in \
      install/platform/apple-boot/setup-boot \
      install/platform/apple-boot/provision-prepare \
      install/platform/apple-boot/provision-commit \
      install/platform/apple-boot/provision-verify \
      install/platform/apple-boot/reset-prepare \
      install/platform/apple-boot/reset-verify \
      install/platform/apple-boot/reset-commit \
      install/platform/apple-boot/reset-rollback \
      install/platform/apple-boot/update-verify \
      install/platform/apple-boot/update-takeover \
      install/platform/apple-boot/luks-slots \
      install/platform/apple-boot/_dispatch.sh; do
      [[ -f $src_root/$rel ]] || die "missing Apple boot entrypoint: $rel"
      install_file "$rel" "usr/lib/tom/apple-boot/${rel##*/}" 0755
    done
    ;;
  tom-apple)
    for rel in \
      install/platform/apple/setup-system \
      install/platform/apple/setup-user \
      install/platform/apple/post-install \
      install/platform/apple/pre-remove \
      install/platform/apple/_dispatch.sh; do
      [[ -f $src_root/$rel ]] || die "missing Apple runtime entrypoint: $rel"
      install_file "$rel" "usr/lib/tom/apple/${rel##*/}" 0755
    done
    ;;
  linux-tom)
    # Dependency-only kernel contract package; carries the MIT license below.
    :
    ;;
  tom-boot-secure)
    # Dependency-only Secure Boot contract package; carries the MIT license below.
    :
    ;;
  tom-kernel-x86)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-kernel-aarch64)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-kernel-aarch64-apple)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-drivers-x86)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-drivers-aarch64)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-drivers-aarch64-apple)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-firmware-x86)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-firmware-aarch64)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-firmware-aarch64-apple)
    # Dependency-only kernel/driver/firmware meta package; carries the MIT license below.
    :
    ;;
  tom-platform-x86)
    # Dependency-only platform profile meta package; carries the MIT license below.
    :
    ;;
  tom-platform-aarch64)
    # Dependency-only platform profile meta package; carries the MIT license below.
    :
    ;;
  tom-platform-aarch64-apple)
    # Dependency-only platform profile meta package; carries the MIT license below.
    :
    ;;
  tom-splash)
    for file in tom.plymouth tom.script logo.png entry.png lock.png bullet.png progress-box.png progress-bar.png; do
      install_file "packages/tom-splash/tom/$file" "usr/share/plymouth/themes/tom/$file" 0644
    done
    install_file packages/tom-splash/tom-vi/tom-vi.plymouth usr/share/plymouth/themes/tom-vi/tom-vi.plymouth 0644
    install_file packages/tom-splash/tom-splash.install-hook usr/lib/initcpio/install/tom-splash 0644
    install_file packages/tom-splash/tom-splash.hook usr/lib/initcpio/hooks/tom-splash 0644
    install_file packages/tom-splash/rebuild-boot-images usr/lib/tom-splash/rebuild-boot-images 0755
    install_file packages/tom-splash/90-tom-boot-splash.hook \
      usr/share/libalpm/hooks/90-tom-boot-splash.hook 0644

    # The QML boot splash runtime, shared by the initramfs and the real root's
    # stop/hold helpers. Sources live under default/splash for reference; the
    # package owns this active copy.
    for file in answer ask-password caps-lock hold late layouts plymouth power-button prepare session stop ui-launch; do
      install_file "default/splash/$file" "usr/lib/tom-splash/$file" 0755
    done
    for file in sway.conf LICENSE.MIT; do
      install_file "default/splash/$file" "usr/lib/tom-splash/$file" 0644
    done
    install_file packages/tom-splash/tom/colors usr/lib/tom-splash/colors 0644
    install_file packages/tom-splash/tom/logo-accent.png usr/lib/tom-splash/logo-accent.png 0644
    for file in "$src_root"/default/splash/ui/*.qml; do
      [[ -f $file ]] || die "missing splash UI file"
      install_file "default/splash/ui/${file##*/}" "usr/lib/tom-splash/ui/${file##*/}" 0644
    done
    for file in "$src_root"/default/splash/systemd/*; do
      [[ -f $file ]] || die "missing splash systemd unit"
      install_file "default/splash/systemd/${file##*/}" \
        "usr/lib/tom-splash/systemd/${file##*/}" 0644
    done
    install_unit default/splash/tom-splash-hold.service \
      usr/lib/systemd/system/tom-splash-hold.service
    ;;
  tom-font-maple-mono)
    # Without the download there is only the license of the packaging.
    if [[ -n ${4:-} ]]; then
      mkdir -p "$dest_root/usr/share/fonts/TTF" "$dest_root/usr/share/licenses/$package"
      for style in Regular Italic Bold BoldItalic; do
        install -m 0644 "$4/MapleMono-$style.ttf" "$dest_root/usr/share/fonts/TTF/"
      done
      install -m 0644 "$4/LICENSE.txt" "$dest_root/usr/share/licenses/$package/OFL.txt"
    fi
    ;;
  tom-oh-my-zsh)
    # Without the download there is only the license of the packaging.
    if [[ -n ${4:-} ]]; then
      omz_dir=$(find "$4" -maxdepth 1 -type d -name 'ohmyzsh-*' -print -quit)
      [[ -n $omz_dir ]] || die "missing unpacked oh-my-zsh source in $4"
      mkdir -p "$dest_root/usr/share/oh-my-zsh" "$dest_root/usr/share/licenses/$package"
      cp -R "$omz_dir/." "$dest_root/usr/share/oh-my-zsh/"
      rm -rf "$dest_root/usr/share/oh-my-zsh/.github" "$dest_root/usr/share/oh-my-zsh/.devcontainer"
      find "$dest_root/usr/share/oh-my-zsh" -type d -exec chmod 0755 {} +
      install -m 0644 "$omz_dir/LICENSE.txt" "$dest_root/usr/share/licenses/$package/oh-my-zsh-LICENSE"
    fi
    ;;
  *)
    die "unknown package: $package"
    ;;
esac

# Every Tom package carries the MIT license text; here it covers the packaging.
install_file LICENSE "usr/share/licenses/$package/LICENSE" 0644
