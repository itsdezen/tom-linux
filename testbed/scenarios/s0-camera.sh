#!/bin/bash
# S0 (camera) — tom-camera-tuning, relay/guard helpers, live camera controls and
# the login setup unit. Hermetic: fixture paths and stubbed systemd/PipeWire/v4l2.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for f in bin/tom-camera bin/tom-camera-tuning bin/tom-camera-relay \
  bin/tom-camera-guard bin/tom-camera-relay-daemon \
  default/camera/tunings/anduril-bluechip/tuning.conf \
  default/systemd/user/tom-camera-relay.service \
  default/systemd/user/tom-camera-guard.service \
  default/systemd/user/tom-camera-setup.service; do
  assert_file "$PROJECT_ROOT/$f"
done
pass "camera helpers, tunings and user units are present"

work="$TMP/work"
mkdir -p "$work/bin" "$work/config" "$work/v4l/video50" "$work/dt" "$work/dev/dma_heap"
touch "$work/dt/camera10" "$work/dev/video50" "$work/dev/dma_heap/system"
printf 'Front Camera\n' >"$work/v4l/video50/name"

CALLS="$work/calls"
WPCTL_HAS_CAMERA="$work/wpctl-has-camera"
export CALLS WPCTL_HAS_CAMERA

cat >"$work/bin/tom-hw-match-device-tree" <<'SH'
#!/bin/bash
[[ ${MOCK_DT_MATCH:-} == "$1" ]]
SH

cat >"$work/bin/tom-hw-match" <<'SH'
#!/bin/bash
exit 1
SH

cat >"$work/bin/systemctl" <<'SH'
#!/bin/bash
printf 'systemctl %s\n' "$*" >>"$CALLS"
case "$*" in
  *"is-active --quiet wireplumber.service"*) exit 0 ;;
  *"is-active --quiet tom-camera-relay.service"*)
    [[ -f ${MOCK_ACTIVE_FILE:-/nonexistent} ]] && exit 0
    exit 3
    ;;
  *"is-enabled --quiet tom-camera-relay.service"*)
    [[ -f ${MOCK_ACTIVE_FILE:-/nonexistent} ]] && exit 0
    exit 1
    ;;
  *"try-restart wireplumber.service"*)
    touch "$WPCTL_HAS_CAMERA"
    exit 0
    ;;
esac
exit 0
SH

cat >"$work/bin/wpctl" <<'SH'
#!/bin/bash
printf 'wpctl %s\n' "$*" >>"$CALLS"
if [[ -f $WPCTL_HAS_CAMERA ]]; then
  cat <<'OUT'
Video
 ├─ Devices:
 │      44. Front Camera                        [v4l2]
 ├─ Sources:
 │  *   48. Front Camera (V4L2)
Settings
OUT
else
  cat <<'OUT'
Video
 ├─ Devices:
 │      44. Front Camera                        [v4l2]
 ├─ Sources:
Settings
OUT
fi
SH

cat >"$work/bin/v4l2-ctl" <<'SH'
#!/bin/bash
printf 'v4l2-ctl %s\n' "$*" >>"$CALLS"
echo "	Device Caps      : 0x05200001"
echo "		Video Capture"
SH

cat >"$work/bin/mock-relayd" <<'SH'
#!/bin/bash
printf 'LIBCAMERA_IPA_CONFIG_PATH=%s\n' "${LIBCAMERA_IPA_CONFIG_PATH:-}" >"$MOCK_RELAY_OUT"
printf 'ARGS=%s\n' "$*" >>"$MOCK_RELAY_OUT"
SH

chmod +x "$work/bin/"*

# Copy the shipped tuning with a mock camera_dt_node path so tests work on any host.
mkdir -p "$work/tom/default/camera/tunings/anduril-bluechip/ipa/simple" \
  "$work/tom/default/systemd/user"
cp "$PROJECT_ROOT/default/camera/tunings/anduril-bluechip/ipa/simple/ov08x40.yaml" \
  "$work/tom/default/camera/tunings/anduril-bluechip/ipa/simple/"
sed "s|^camera_dt_node=.*|camera_dt_node=\"$work/dt/camera10\"|" \
  "$PROJECT_ROOT/default/camera/tunings/anduril-bluechip/tuning.conf" \
  >"$work/tom/default/camera/tunings/anduril-bluechip/tuning.conf"
cp "$PROJECT_ROOT/default/systemd/user/tom-camera-relay.service" \
  "$PROJECT_ROOT/default/systemd/user/tom-camera-guard.service" \
  "$work/tom/default/systemd/user/"

run_tuning() {
  PATH="$work/bin:$PATH" \
    TOM_PATH="$work/tom" \
    XDG_CONFIG_HOME="$work/config" \
    MOCK_DT_MATCH="${MOCK_DT_MATCH:-anduril,bluechip}" \
    MOCK_ACTIVE_FILE="$work/relay-active" \
    "$PROJECT_ROOT/bin/tom-camera-tuning" "$@"
}

# 1. Syntax checks on all scripts and the setup unit.
bash -n "$PROJECT_ROOT/bin/tom-camera-tuning" || fail "tom-camera-tuning has valid syntax"
bash -n "$PROJECT_ROOT/bin/tom-camera-relay" || fail "tom-camera-relay has valid syntax"
bash -n "$PROJECT_ROOT/bin/tom-camera-guard" || fail "tom-camera-guard has valid syntax"
python3 -m py_compile "$PROJECT_ROOT/lib/tom/camera.py" || fail "camera library has valid syntax"
python3 -m py_compile "$PROJECT_ROOT/lib/tom/camera_relay_daemon.py" || fail "camera relay daemon library has valid syntax"
rm -rf "$PROJECT_ROOT/lib/tom/__pycache__"
grep -q "ExecStart=/usr/bin/tom camera tuning on" \
  "$PROJECT_ROOT/default/systemd/user/tom-camera-setup.service" ||
  fail "setup unit runs tom camera tuning on"
grep -q "ConditionPathExists=!%E/tom/camera-tuning.off" \
  "$PROJECT_ROOT/default/systemd/user/tom-camera-setup.service" ||
  fail "setup unit respects the user off marker"
pass "camera scripts parse and setup unit uses Tom names"

# 2. Non-matching laptop is a clean no-op.
! MOCK_DT_MATCH="other,board" run_tuning match >/dev/null || fail "match fails on unrelated boards"
out="$(MOCK_DT_MATCH="other,board" run_tuning on)"
[[ $out == *"No camera tuning matches"* ]] || fail "on is a no-op on unrelated boards"

# 3. BlueChip matches and 'on' installs env + user units + restarts wireplumber once.
matched="$(run_tuning match)"
[[ $matched == */anduril-bluechip ]] || fail "BlueChip matches its shipped tuning"

: >"$CALLS"
run_tuning on >/dev/null
[[ -r $work/config/tom/camera-relay.env ]] || fail "on writes camera-relay.env"
[[ -r $work/config/systemd/user/tom-camera-relay.service ]] || fail "on installs relay user unit"
[[ -r $work/config/systemd/user/tom-camera-guard.service ]] || fail "on installs guard user unit"
! grep -q '@' "$work/config/systemd/user/tom-camera-"*.service || fail "rendered user units have no unsubstituted placeholders"
grep -q "try-restart wireplumber.service" "$CALLS" || fail "on restarts wireplumber when Front Camera is not yet listed"
default_env="$(cat "$work/config/tom/camera-relay.env")"

# 4. User override via 'set' updates ~/.config/tom/camera.conf and re-renders env.
: >"$CALLS"
run_tuning set gamma=1.65 contrast=1.1 saturation=1.3 >/dev/null
grep -qx "gamma=1.65" "$work/config/tom/camera.conf" || fail "set writes gamma override"
grep -qx "contrast=1.1" "$work/config/tom/camera.conf" || fail "set writes contrast override"
grep -qx "saturation=1.3" "$work/config/tom/camera.conf" || fail "set writes saturation override"
grep -q "GAMMA=1.65" "$work/config/tom/camera-relay.env" || fail "override gamma reaches camera-relay.env"
! grep -q "try-restart wireplumber.service" "$CALLS" || fail "set does not restart wireplumber when Front Camera is already listed"

# Invalid override is rejected cleanly.
! run_tuning set gamma=bogus 2>/dev/null || fail "invalid gamma value is rejected"
! run_tuning set gamma=-1 2>/dev/null || fail "negative gamma value is rejected"
! run_tuning set warmth=bogus 2>/dev/null || fail "invalid warmth value is rejected"
! run_tuning set evil=1 2>/dev/null || fail "unknown override key is rejected"

# 4b. Live hot-apply over the Unix control socket skips restarting the relay.
touch "$work/relay-active"
live_sock="$work/relay.sock"
live_rx="$work/live-rx"
python3 - "$live_sock" "$live_rx" <<'PY' &
import os, socket, sys
sock_path, out_path = sys.argv[1], sys.argv[2]
s = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
s.bind(sock_path)
s.settimeout(5.0)
data = s.recv(1024).decode("utf-8")
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write(data)
s.close()
PY
rx_pid=$!
for _ in {1..30}; do
  [[ -S $live_sock ]] && break
  sleep 0.05
done
: >"$CALLS"
TOM_CAMERA_RELAY_SOCKET="$live_sock" run_tuning set gamma=1.75 contrast=1.15 saturation=1.25 brightness=-0.10 warmth=0.25 tint=-0.15 >/dev/null
wait "$rx_pid" || fail "live socket receiver captured datagram"
grep -q "gamma=1.75 contrast=1.15 saturation=1.25 brightness=-0.10 warmth=0.25 tint=-0.15" "$live_rx" || fail "set sends live tuning datagram to relay socket"
grep -q "GAMMA=1.75" "$work/config/tom/camera-relay.env" || fail "live hot-apply still persists camera-relay.env"
grep -q "BRIGHTNESS=-0.10" "$work/config/tom/camera-relay.env" || fail "signed brightness persists to camera-relay.env"
grep -q "WARMTH=0.25" "$work/config/tom/camera-relay.env" || fail "warmth persists to camera-relay.env"
grep -q "TINT=-0.15" "$work/config/tom/camera-relay.env" || fail "tint persists to camera-relay.env"
! grep -q "restart tom-camera-relay.service" "$CALLS" || fail "live hot-apply does not restart relay service"

# Upgrading from a pre-schema env forces a one-time relay restart instead of
# hot-applying new keys against an older daemon that ignores them.
grep -v '^RELAY_SCHEMA=' "$work/config/tom/camera-relay.env" >"$work/legacy-env"
mv "$work/legacy-env" "$work/config/tom/camera-relay.env"
: >"$CALLS"
TOM_CAMERA_RELAY_SOCKET="$live_sock" run_tuning set warmth=0.30 >/dev/null
grep -q "restart tom-camera-relay.service" "$CALLS" || fail "schema upgrade restarts older relay once instead of using live socket"
grep -qx "RELAY_SCHEMA=2" "$work/config/tom/camera-relay.env" || fail "schema upgrade writes RELAY_SCHEMA=2"

rm -f "$work/relay-active" "$live_sock"
run_tuning set gamma=1.65 contrast=1.1 saturation=1.3 >/dev/null
pass "camera tuning set, overrides, live socket and schema upgrade work"

# 5. Relay wrapper builds pipeline with overrides and user IPA precedence.
mkdir -p "$work/config/tom/camera/ipa/simple"
MOCK_RELAY_OUT="$work/relay-out"
export MOCK_RELAY_OUT
PATH="$work/bin:$PATH" \
  XDG_CONFIG_HOME="$work/config" \
  TOM_V4L_VIRTUAL_PATH="$work/v4l" \
  TOM_DEV_PATH="$work/dev" \
  TOM_V4L2_RELAYD_BIN="$work/bin/mock-relayd" \
  "$PROJECT_ROOT/bin/tom-camera-relay"
grep -q "LIBCAMERA_IPA_CONFIG_PATH=$work/config/tom/camera/ipa:$work/tom/default/camera/tunings/anduril-bluechip/ipa" "$MOCK_RELAY_OUT" ||
  fail "user IPA dir takes precedence over shipped tuning IPA dir"
grep -q "gamma=1.65 contrast=1.1 saturation=1.3" "$MOCK_RELAY_OUT" ||
  fail "relay passes tuned gamma, contrast, and saturation to libcamerasrc"
grep -q "device=$work/dev/video50" "$MOCK_RELAY_OUT" ||
  fail "relay resolves loopback device dynamically by card_label"

# --wait-ready succeeds when v4l2-ctl reports Video Capture.
PATH="$work/bin:$PATH" \
  XDG_CONFIG_HOME="$work/config" \
  TOM_PATH="$work/tom" \
  TOM_V4L_VIRTUAL_PATH="$work/v4l" \
  TOM_DEV_PATH="$work/dev" \
  "$PROJECT_ROOT/bin/tom-camera-relay" --wait-ready || fail "--wait-ready succeeds on Video Capture"
pass "camera relay resolves loopback and passes IPA and tuning arguments"

# 6. First-class 'tom camera' CLI controls read, set, reset, and live-apply.
run_camera() {
  PATH="$work/bin:$PATH" \
    TOM_PATH="$work/tom" \
    XDG_CONFIG_HOME="$work/config" \
    MOCK_DT_MATCH="${MOCK_DT_MATCH:-anduril,bluechip}" \
    MOCK_ACTIVE_FILE="$work/relay-active" \
    "$PROJECT_ROOT/bin/tom-camera" "$@"
}

status_json="$(run_camera status --json)"
jq -e '.installed == true and .label == "Front Camera" and .values.gamma == 1.65 and .defaults.gamma == 1.5' <<<"$status_json" >/dev/null ||
  fail "tom camera status --json reports current values and shipped defaults"
[[ $(run_camera gamma) == "1.65" ]] || fail "tom camera gamma prints current value"

run_camera brightness -- -0.15 >/dev/null
run_camera warmth 0.30 >/dev/null
run_camera tint -0.20 >/dev/null
[[ $(run_camera brightness) == "-0.15" ]] || fail "tom camera brightness sets negative value"
[[ $(run_camera warmth) == "0.30" ]] || fail "tom camera warmth sets value"
[[ $(run_camera tint) == "-0.20" ]] || fail "tom camera tint sets negative value"

run_camera reset warmth >/dev/null
[[ $(run_camera warmth) == "0.00" ]] || fail "tom camera reset warmth restores default warmth"
[[ $(run_camera brightness) == "-0.15" ]] || fail "tom camera reset warmth leaves brightness untouched"

! run_camera brightness 2.0 2>/dev/null || fail "tom camera rejects out-of-range brightness"
! run_camera gamma 0.1 2>/dev/null || fail "tom camera rejects out-of-range gamma"
! run_camera unknown 1.0 2>/dev/null || fail "tom camera rejects unknown command"

live_sock2="$work/relay2.sock"
live_rx2="$work/live-rx2"
python3 - "$live_sock2" "$live_rx2" <<'PY' &
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
s.bind(sys.argv[1])
s.settimeout(5.0)
data = s.recv(1024).decode("utf-8")
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write(data)
s.close()
PY
rx_pid2=$!
for _ in {1..30}; do
  [[ -S $live_sock2 ]] && break
  sleep 0.05
done
TOM_CAMERA_RELAY_SOCKET="$live_sock2" run_camera warmth --live 0.45 >/dev/null
wait "$rx_pid2" || fail "tom camera --live delivered datagram"
grep -qx "warmth=0.45" "$live_rx2" || fail "tom camera --live sent expected payload"
[[ $(run_camera warmth) == "0.00" ]] || fail "tom camera --live does not overwrite saved config"
rm -f "$live_sock2"

run_camera brightness 0.004 >/dev/null
[[ $(run_camera brightness) == "0.004" ]] || fail "tom camera preserves fine decimal adjustments"

run_camera reset >/dev/null
[[ ! -e $work/config/tom/camera.conf ]] || fail "tom camera reset removes override file"
[[ $(run_camera brightness) == "0.00" && $(run_camera gamma) == "1.50" ]] || fail "tom camera reset restores defaults"
pass "tom camera controls read, set, reset, validate and live-apply"

# 7. 'reset' restores shipped defaults, 'off' removes units/env and marks automatic off.
run_tuning reset >/dev/null
[[ ! -e $work/config/tom/camera.conf ]] || fail "reset removes user override file"
[[ $(cat "$work/config/tom/camera-relay.env") == "$default_env" ]] || fail "reset restores original rendered env"

out=$(run_tuning off)
assert_contains "$out" "Camera tuning removed." "off output"
[[ ! -e $work/config/tom/camera-relay.env ]] || fail "off removes camera-relay.env"
[[ ! -e $work/config/systemd/user/tom-camera-relay.service ]] || fail "off removes relay unit"
[[ ! -e $work/config/systemd/user/tom-camera-guard.service ]] || fail "off removes guard unit"
[[ -e $work/config/tom/camera-tuning.off ]] || fail "off writes the automatic-off marker"
out=$(run_tuning status)
assert_contains "$out" "Automatic:     off" "status reports automatic off marker"
run_tuning on >/dev/null
[[ ! -e $work/config/tom/camera-tuning.off ]] || fail "on clears the automatic-off marker"
pass "camera tuning off removes units/env and respects explicit off"

# 8. Optional sensor_subdev / sensor_digital_gain applies digital_gain on relay startup.
mkdir -p "$work/tom/default/camera/tunings/asus-zenbook-a14-ux3407na/ipa/simple" \
  "$work/v4l-class/v4l-subdev25" "$work/v4l-class/v4l-subdev26"
cp "$PROJECT_ROOT/default/camera/tunings/asus-zenbook-a14-ux3407na/ipa/simple/ov02c10.yaml" \
  "$work/tom/default/camera/tunings/asus-zenbook-a14-ux3407na/ipa/simple/"
sed "s|^camera_dt_node=.*|camera_dt_node=\"$work/dt/camera10\"|" \
  "$PROJECT_ROOT/default/camera/tunings/asus-zenbook-a14-ux3407na/tuning.conf" \
  >"$work/tom/default/camera/tunings/asus-zenbook-a14-ux3407na/tuning.conf"
printf 'ov02c10 27-0036\n' >"$work/v4l-class/v4l-subdev25/name"
printf 'hm1092 24-0024\n' >"$work/v4l-class/v4l-subdev26/name"

matched_a14="$(MOCK_DT_MATCH="asus,zenbook-a14-ux3407na" run_tuning match)"
[[ $matched_a14 == */asus-zenbook-a14-ux3407na ]] || fail "Zenbook A14 UX3407NA matches its shipped tuning"

: >"$CALLS"
MOCK_DT_MATCH="asus,zenbook-a14-ux3407na" run_tuning on >/dev/null
grep -qx "SENSOR_SUBDEV=ov02c10" "$work/config/tom/camera-relay.env" ||
  fail "sensor_subdev persists to camera-relay.env"
grep -qx "SENSOR_DIGITAL_GAIN=2048" "$work/config/tom/camera-relay.env" ||
  fail "sensor_digital_gain persists to camera-relay.env"

: >"$CALLS"
PATH="$work/bin:$PATH" \
  XDG_CONFIG_HOME="$work/config" \
  TOM_V4L_VIRTUAL_PATH="$work/v4l" \
  TOM_V4L_CLASS_PATH="$work/v4l-class" \
  TOM_DEV_PATH="$work/dev" \
  TOM_V4L2_RELAYD_BIN="$work/bin/mock-relayd" \
  "$PROJECT_ROOT/bin/tom-camera-relay"
grep -qx "v4l2-ctl -d $work/dev/v4l-subdev25 -c digital_gain=2048" "$CALLS" ||
  fail "relay applies sensor_digital_gain to matching subdev"
! grep -q "v4l-subdev26" "$CALLS" ||
  fail "relay leaves non-matching subdevs untouched"
pass "camera relay applies sensor digital gain only to the matching subdev"

# 9. A tuning from a package (absolute ipa_dir) and libcamera's own contrast.
sl8_conf="$PROJECT_ROOT/default/camera/tunings/microsoft-surface-laptop-8/tuning.conf"
mkdir -p "$work/tom/default/camera/tunings/microsoft-surface-laptop-8"
sed -e "s|^camera_dt_node=.*|camera_dt_node=\"$work/dt/camera10\"|" \
  -e "s|^ipa_dir=.*|ipa_dir=\"$work/pkg/ipa\"|" \
  "$sl8_conf" >"$work/tom/default/camera/tunings/microsoft-surface-laptop-8/tuning.conf"
for compatible in microsoft,surface-laptop-8-13p8 microsoft,surface-laptop-8-15; do
  [[ $(MOCK_DT_MATCH="$compatible" run_tuning match) == */microsoft-surface-laptop-8 ]] ||
    fail "$compatible matches the Surface Laptop 8 tuning"
done

MOCK_DT_MATCH="microsoft,surface-laptop-8-13p8" run_tuning on >/dev/null
sl8_env="$work/config/tom/camera-relay.env"
grep -qx "SHIPPED_IPA_DIR=$work/pkg/ipa" "$sl8_env" ||
  fail "an absolute ipa_dir is used as it is, even before the package is installed"
grep -qx "BASE_CONTRAST=1.14" "$sl8_env" || fail "base_contrast persists to camera-relay.env"
MOCK_DT_MATCH="asus,zenbook-a14-ux3407na" run_tuning on >/dev/null
! grep -q "^BASE_CONTRAST=" "$sl8_env" || fail "tunings without base_contrast leave it out of camera-relay.env"
MOCK_DT_MATCH="microsoft,surface-laptop-8-13p8" run_tuning on >/dev/null

cat >"$work/bin/mock-daemon" <<'SH'
#!/bin/bash
printf 'LIBCAMERA_IPA_CONFIG_PATH=%s\nBASE_CONTRAST=%s\n' "${LIBCAMERA_IPA_CONFIG_PATH:-}" "${BASE_CONTRAST:-}" >"$MOCK_RELAY_OUT"
SH
chmod +x "$work/bin/mock-daemon"
run_daemon() {
  PATH="$work/bin:$PATH" \
    XDG_CONFIG_HOME="$work/config" \
    TOM_V4L_VIRTUAL_PATH="$work/v4l" \
    TOM_V4L_CLASS_PATH="$work/v4l-class" \
    TOM_DEV_PATH="$work/dev" \
    TOM_CAMERA_RELAY_DAEMON="$work/bin/mock-daemon" \
    "$PROJECT_ROOT/bin/tom-camera-relay"
}
run_daemon
grep -qx "LIBCAMERA_IPA_CONFIG_PATH=$work/config/tom/camera/ipa" "$MOCK_RELAY_OUT" ||
  fail "the relay leaves out a package tuning that is not installed"
grep -qx "BASE_CONTRAST=1.14" "$MOCK_RELAY_OUT" || fail "the relay passes base_contrast to the daemon"
mkdir -p "$work/pkg/ipa/softisp"
run_daemon
grep -qx "LIBCAMERA_IPA_CONFIG_PATH=$work/config/tom/camera/ipa:$work/pkg/ipa" "$MOCK_RELAY_OUT" ||
  fail "the relay uses the package tuning once it is installed, after the user's"
pass "camera relay handles package IPA paths and base contrast"

echo
echo "S0 camera checks passed."
