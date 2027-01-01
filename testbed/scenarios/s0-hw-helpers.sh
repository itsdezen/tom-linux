#!/bin/bash
# S0 (hardware helpers) — tom-capture-webcam-list and tom-audio-tuning with
# fixture DMI, stubbed audio tools and temp config/home roots.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
assert_file "$PROJECT_ROOT/bin/tom-capture-webcam-list"
assert_file "$PROJECT_ROOT/bin/tom-audio-tuning"
assert_file "$PROJECT_ROOT/default/audio/filter-chain-host.conf"
assert_file "$PROJECT_ROOT/default/systemd/user/tom-speaker-tuning.service"
[[ -d $PROJECT_ROOT/default/audio/tunings ]] || fail "audio tunings are missing"
pass "audio tuning and webcam list helpers and shipped assets exist"

# --- tom-capture-webcam-list ------------------------------------------------
v4l2="$TMP/v4l2-ctl"
cat >"$v4l2" <<'SH'
#!/bin/bash
if [[ $1 == --list-devices ]]; then
  cat <<'LIST'
Integrated Camera (platform):
	/dev/video0
	/dev/video1
	/dev/media0

Raw ISP:
	/dev/video2

Audio Only:
	/dev/video3

USB Camera:
	/dev/video4
LIST
  exit 0
fi
if [[ $1 == --device && $3 == --info ]]; then
  case "$2" in
    /dev/video0)
      printf 'Device Caps   : 0x04200001\n\tVideo Capture\n' ;;
    /dev/video1)
      printf 'Device Caps   : 0x04200001\n\tVideo Capture\n' ;;
    /dev/video2)
      printf 'Device Caps   : 0x04a00000\n\tVideo Capture\n\tI/O MC\n' ;;
    /dev/video3)
      printf 'Device Caps   : 0x04200000\n\tAudio\n' ;;
    /dev/video4)
      printf 'Device Caps   : 0x04200001\n\tVideo Capture\n' ;;
    *)
      exit 1 ;;
  esac
  exit 0
fi
exit 1
SH
chmod +x "$v4l2"
out=$(env TOM_V4L2_CTL="$v4l2" "$PROJECT_ROOT/bin/tom-capture-webcam-list")
assert_contains "$out" "/dev/video0  Integrated Camera (platform):" "webcam list captures first node"
assert_not_contains "$out" "/dev/video1" "webcam list skips duplicate node for same camera"
assert_not_contains "$out" "/dev/video2" "webcam list rejects media-controller ISP node"
assert_not_contains "$out" "/dev/video3" "webcam list rejects audio-only node"
assert_contains "$out" "/dev/video4  USB Camera:" "webcam list emits second camera"
pass "tom-capture-webcam-list lists capture-capable non-mc nodes only"

# tom-hw-webcam falls back to the real helper when udev has no capture record.
camroot="$TMP/camworld"
mkdir -p "$camroot/sys/class/video4linux/video4" "$camroot/run/udev/data" "$camroot/dev"
printf '81:4\n' >"$camroot/sys/class/video4linux/video4/dev"
: >"$camroot/dev/video4"
env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_SYS_ROOT="$camroot/sys" \
  TOM_UDEV_DATA_PATH="$camroot/run/udev/data" TOM_DEV_PATH="$camroot/dev" \
  TOM_V4L2_CTL="$v4l2" "$PROJECT_ROOT/bin/tom-hw-webcam" ||
  fail "tom-hw-webcam fallback should use tom-capture-webcam-list"
pass "tom-hw-webcam falls back to the real capture helper"

# --- tom-audio-tuning match on DMI fixtures ---------------------------------
dmi="$TMP/dmi"
mkdir -p "$dmi"
printf 'ASUS Zenbook 14 UX3480QA\n' >"$dmi/product_name"
printf 'null\n' >"$dmi/product_sku"
out=$(env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  "$PROJECT_ROOT/bin/tom-audio-tuning" match)
assert_contains "$out" "/default/audio/tunings/asus-zenbook-14-ux3480qa" "DMI tuning match"

printf 'Dell XPS 16\n' >"$dmi/product_name"
printf '0d8e\n' >"$dmi/product_sku"
out=$(env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  "$PROJECT_ROOT/bin/tom-audio-tuning" match)
assert_contains "$out" "/default/audio/tunings/dell-xps-16-n1x" "SKU tuning match is case-insensitive"

printf 'Laptop\n' >"$dmi/product_name"
printf 'LENOVO_MT_83ED_BU_idea_FM_Yoga Slim 7 14Q8X9\n' >"$dmi/product_sku"
out=$(env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  "$PROJECT_ROOT/bin/tom-audio-tuning" match)
assert_contains "$out" "/default/audio/tunings/lenovo-yoga-slim7x-14q8x9" "SKU with spaces matches"

printf 'Not A Supported Laptop\n' >"$dmi/product_name"
printf 'UNKNOWN\n' >"$dmi/product_sku"
if env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  "$PROJECT_ROOT/bin/tom-audio-tuning" match >/dev/null 2>&1; then
  fail "unsupported laptop must not match a tuning"
fi
pass "tom-audio-tuning match follows DMI name/SKU tuning data"

# ASUS ProArt P14 also requires Cirrus firmware presence via match_command.
printf 'ProArt P14 H7407BA\n' >"$dmi/product_name"
printf '\n' >"$dmi/product_sku"
fw="$TMP/firmware"
mkdir -p "$fw/cirrus"
: >"$fw/cirrus/cs35l56-b0-dsp1-misc-104333a1-test.bin"
out=$(env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  TOM_FIRMWARE_DIR="$fw" "$PROJECT_ROOT/bin/tom-audio-tuning" match)
assert_contains "$out" "/default/audio/tunings/asus-proart-p14-n1x" "match_command tuning match"
if env PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  TOM_FIRMWARE_DIR="$TMP/empty-fw" "$PROJECT_ROOT/bin/tom-audio-tuning" match >/dev/null 2>&1; then
  fail "match_command tuning must fail without amplifier firmware"
fi
pass "tom-audio-tuning supports match_command predicates"

# speaker-tuning leaf requests the LV2 limiter only for a matching machine.
mkdir -p "$TMP/pkgbin" "$dmi"
printf 'Dell XPS 16\n' >"$dmi/product_name"
printf '0DB9\n' >"$dmi/product_sku"
cat >"$TMP/pkgbin/tom-pkg-add" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$TMP/pkg-calls.log"
SH
chmod +x "$TMP/pkgbin/tom-pkg-add"
env PATH="$TMP/pkgbin:$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  TOM_TARGET_ROOT="$TMP/leaf-target" TOM_ROOT="$PROJECT_ROOT" \
  bash "$PROJECT_ROOT/install/hardware/speaker-tuning.sh"
assert_eq "$(cat "$TMP/pkg-calls.log")" "lsp-plugins-lv2" "speaker-tuning leaf package request"
rm -f "$TMP/pkg-calls.log"
printf 'ThinkPad X1\n' >"$dmi/product_name"
printf 'PF4X\n' >"$dmi/product_sku"
env PATH="$TMP/pkgbin:$PROJECT_ROOT/bin:/usr/bin:/bin" TOM_DMI_PATH="$dmi" \
  TOM_TARGET_ROOT="$TMP/leaf-target" TOM_ROOT="$PROJECT_ROOT" \
  bash "$PROJECT_ROOT/install/hardware/speaker-tuning.sh"
[[ ! -e $TMP/pkg-calls.log ]] || fail "speaker-tuning leaf must not request packages without a match"
pass "speaker-tuning leaf uses the real match helper"

# --- tom-audio-tuning on/off/status lifecycle with stubbed audio tools ------
home="$TMP/home"
state="$TMP/audio-tools"
mkdir -p "$home" "$state" "$TMP/lv2/lsp-plugins.lv2"
: >"$TMP/lv2/lsp-plugins.lv2/limiter_stereo.ttl"

cat >"$TMP/toolbin-systemctl" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$state/systemctl.log"
[[ \$1 == --user ]] && shift
case "\$1" in
  is-active|is-enabled)
    service=\${3:-\$2}
    [[ \$service == tom-speaker-tuning.service && -f "$state/tuning-active" ]] && exit 0 || exit 1
    ;;
  enable|restart)
    service=\${2:-}
    [[ \$service == tom-speaker-tuning.service ]] && : >"$state/tuning-active"
    ;;
  disable)
    shift
    for arg in "\$@"; do
      [[ \$arg == --now ]] && continue
      [[ \$arg == tom-speaker-tuning.service ]] && rm -f "$state/tuning-active"
    done
    ;;
  daemon-reload|try-restart) ;;
  show) echo inv-1 ;;
  *) exit 1 ;;
esac
SH
cat >"$TMP/toolbin-pactl" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$state/pactl.log"
case "\$1" in
  info) exit 0 ;;
  list)
    if [[ \$2 == sinks ]]; then
      echo '42 alsa_output.pci-0000_00_1f.3.analog-stereo PipeWire float32le 2ch 48000Hz SUSPENDED'
      [[ -f "$state/tuning-active" ]] && echo '43 tom_speaker_tuning PipeWire float32le 2ch 48000Hz SUSPENDED'
    fi
    exit 0
    ;;
  get-default-sink)
    cat "$state/default-sink" 2>/dev/null || true
    ;;
  set-default-sink)
    printf '%s\n' "\$2" >"$state/default-sink"
    mkdir -p "$state/wireplumber"
    printf 'default.configured.audio.sink=%s\n' "\$2" >"$state/wireplumber/default-nodes"
    ;;
  move-sink-input) ;;
  *) exit 0 ;;
esac
SH
cat >"$TMP/toolbin-pw-dump" <<SH
#!/bin/bash
sink=\$(cat "$state/default-sink" 2>/dev/null || true)
jq -cn --arg sink "\$sink" --argjson active "\$([[ -f "$state/tuning-active" ]] && echo true || echo false)" \
  --arg speakers "\$(cat "$state/linked-to" 2>/dev/null || echo alsa_output.pci-0000_00_1f.3.analog-stereo)" '
  def node(\$id; \$props): { \$id, type: "PipeWire:Interface:Node", info: { \$props } };
  [ { type: "PipeWire:Interface:Metadata", metadata: [ if \$sink == "" then empty else
        { subject: 0, key: "default.configured.audio.sink", value: { name: \$sink } } end ] },
    node(42; { "node.name": \$speakers, "media.class": "Audio/Sink", "device.id": 7 }) ]
  + if \$active then [
      node(43; { "node.name": "tom_speaker_tuning", "media.class": "Audio/Sink", "node.link-group": "filter-chain-1" }),
      node(44; { "node.name": "tom_speaker_tuning_output", "media.class": "Stream/Output/Audio", "node.link-group": "filter-chain-1" }),
      { id: 45, type: "PipeWire:Interface:Link", info: { "output-node-id": 44, "input-node-id": 42 } } ]
    else [] end'
SH
cat >"$TMP/toolbin-pgrep" <<'SH'
#!/bin/bash
exit 1
SH
chmod +x "$TMP"/toolbin-*
mkdir -p "$TMP/tools"
for tool in systemctl pactl pw-dump pgrep; do
  cp "$TMP/toolbin-$tool" "$TMP/tools/$tool"
done
printf 'Flower Sakura\n' >"$dmi/product_name"
printf 'FRANQE0006\n' >"$dmi/product_sku"

audio_env() {
  env -i PATH="$TMP/tools:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$home" \
    LC_ALL=C TOM_DMI_PATH="$dmi" XDG_CONFIG_HOME="$home/.config" \
    XDG_STATE_HOME="$state" WIREPLUMBER_STATE_DIR="$state/wireplumber" \
    TOM_AUDIO_TUNING_LV2_DIR="$TMP/lv2" TOM_AUDIO_TUNING_WAIT_TRIES=2 \
    TOM_AUDIO_TUNING_WAIT_DELAY=0 TOM_AUDIO_TUNING_PERSIST_DELAY=0 \
    "$PROJECT_ROOT/bin/tom-audio-tuning" "$@"
}

out=$(audio_env status)
assert_contains "$out" "Installed:    no" "tuning status installed"
assert_contains "$out" "Matches:      Flower Sakura (FRANQE0006) speakers (flower-sakura)" "tuning status match"

out=$(audio_env on)
assert_contains "$out" "Installed speaker tuning: Flower Sakura (FRANQE0006) speakers" "tuning on output"
assert_contains "$out" "Speakers now play through the tuning." "tuning on success"
fragment="$home/.config/pipewire/tom-speaker-tuning.conf.d/90-tuning.conf"
assert_file "$fragment"
assert_contains "$(cat "$fragment")" "alsa_output.pci-0000_00_1f.3.analog-stereo" "tuning on substitutes speaker sink"
assert_not_contains "$(cat "$fragment")" "@SPEAKER_SINK@" "tuning on leaves no placeholder"
assert_file "$home/.config/pipewire/tom-speaker-tuning.conf"
assert_file "$home/.config/systemd/user/tom-speaker-tuning.service"
assert_eq "$(cat "$state/default-sink")" "tom_speaker_tuning" "tuning on selects tuning default sink"

out=$(audio_env status)
assert_contains "$out" "Installed:    yes" "tuning status after on"
assert_contains "$out" "Tuning sink:  present" "tuning sink presence after on"

out=$(audio_env on)
assert_contains "$out" "Speaker tuning already current" "tuning on is idempotent"
pass "tom-audio-tuning on renders, installs and verifies the matching tuning"

out=$(audio_env off)
assert_contains "$out" "Speaker tuning removed." "tuning off output"
[[ ! -e $fragment ]] || fail "tuning off must remove the rendered fragment"
[[ ! -e $home/.config/pipewire/tom-speaker-tuning.conf ]] || fail "tuning off must remove the host config"
[[ ! -e $home/.config/systemd/user/tom-speaker-tuning.service ]] || fail "tuning off must remove the unit"
assert_eq "$(cat "$state/default-sink")" "alsa_output.pci-0000_00_1f.3.analog-stereo" "tuning off restores speakers"
out=$(audio_env off)
assert_contains "$out" "No speaker tuning installed." "tuning off when absent"
pass "tom-audio-tuning off removes the tuning and restores raw speakers"

# The start of a session turns it on, unless somebody turned it off.
[[ -e $state/tom/speaker-tuning-off ]] || fail "tuning off is remembered"
assert_eq "$(audio_env login)" "" "a session leaves a tuning that was turned off alone"
[[ ! -e $fragment ]] || fail "login installed a tuning that was turned off"
rm "$state/tom/speaker-tuning-off"
assert_contains "$(audio_env login)" "Speakers now play through the tuning." "a session starts the tuning"
audio_env off >/dev/null
audio_env on >/dev/null
[[ ! -e $state/tom/speaker-tuning-off ]] || fail "tuning on is remembered"
pass "tom-audio-tuning login follows the user's choice"

# A tuning that plays through another output is taken back.
audio_env off >/dev/null
echo bluez_output.headphones >"$state/linked-to"
if out=$(audio_env on 2>&1); then fail "a tuning on the wrong output is an error"; fi
assert_contains "$out" "linked to bluez_output.headphones instead of" "tuning on the wrong output"
[[ ! -e $fragment ]] || fail "a tuning on the wrong output stays installed"
rm "$state/linked-to"
pass "tom-audio-tuning checks the output that the tuning is linked to"

printf 'Unsupported Laptop\n' >"$dmi/product_name"
printf 'NOPE\n' >"$dmi/product_sku"
out=$(audio_env on)
assert_contains "$out" "No speaker tuning matches this laptop." "tuning on without match is a no-op"
assert_eq "$(audio_env login)" "" "a session on another laptop says nothing"
pass "tom-audio-tuning on is a no-op on unmatched hardware"

echo
echo "S0 hardware helper checks passed."
