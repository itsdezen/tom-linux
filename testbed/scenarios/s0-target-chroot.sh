#!/bin/bash
# S0 (target chroot) — API filesystems for commands in a target root: mounts
# are planned inside a private namespace, crafted roots cannot redirect them,
# trees with active mounts are never deleted, and package scriptlet failures
# fail the root build. The real mounts run only as root on Linux.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1

python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import root_build, target_chroot as t
tmp = Path(sys.argv[2]).resolve()

def refused(text, call, error=t.ChrootError):
    try:
        call()
    except error as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(text)

# Target commands never inherit a terminal type the target lacks terminfo for:
# kmscon exports TERM=kmscon, while the installed root only has ncurses entries.
old_term = os.environ.get("TERM")
for raw, expected in ((None, "linux"), ("kmscon", "linux"), ("xterm-256color", "linux"),
                      ("dumb", "dumb"), ("linux", "linux")):
    if raw is None:
        os.environ.pop("TERM", None)
    else:
        os.environ["TERM"] = raw
    assert t.safe_environment()["TERM"] == expected, raw
    assert root_build.pacman_environment()["TERM"] == expected, raw
if old_term is None:
    os.environ.pop("TERM", None)
else:
    os.environ["TERM"] = old_term

root = tmp / "root"
root.mkdir()
t.prepare_mount_points(root)
t.prepare_mount_points(root)
assert {p.name: p.stat().st_mode & 0o7777 for p in root.iterdir()} == dict(t.MOUNT_POINTS)
refused("running system", lambda: t.prepare_mount_points("/"))
for name in ("proc", "dev", "run"):
    crafted = tmp / f"crafted-{name}"
    crafted.mkdir()
    (crafted / name).symlink_to("/")
    refused(f"not a directory in the target root: /{name}", lambda: t.prepare_mount_points(crafted))

# Scriptlets see no disks and no host /run; the installer gets both, /run read-only.
minimal, host = t.mount_commands(root), t.mount_commands(root, True)
assert not [c for c in minimal if "--bind" in c or "--rbind" in c], minimal
assert ["--rbind", "/dev", f"{root}/dev"] in host and ["-o", "remount,bind,ro,nosuid,nodev", f"{root}/run"] in host
for commands in (minimal, host):
    assert all(c[-1].startswith(f"{root}/") for c in commands)
    assert ["-t", "sysfs", "-o", "nosuid,noexec,nodev,ro", "sysfs", f"{root}/sys"] in commands

which, namespace = t.shutil.which, t.mount_namespace
t.shutil.which = lambda name: f"/usr/bin/{name}"
t.mount_namespace = lambda: "mnt:[1]"
command = t.namespace_command(root, ["pacman", "-S"])
assert command[:8] == ["/usr/bin/unshare", "--mount", "--propagation", "private", "--pid", "--fork", "--kill-child", "--"]
assert command[-3:] == ["--", "pacman", "-S"] and "--host-devices" not in command
assert "--host-devices" in t.namespace_command(root, ["x"], host_devices=True)
# If unshare did not create a namespace the helper must not mount anything.
ran = []
t.subprocess.run, real_run = lambda *a, **k: ran.append(a), t.subprocess.run
assert t.main(["--root", str(root), "--outer-namespace", "mnt:[1]", "--", "true"]) == 125 and not ran

# A failing mount stops before the command; a command's status is passed on.
class Result:
    def __init__(self, code):
        self.returncode, self.stdout = code, "denied"
t.populate_dev = lambda *_args: None
t.subprocess.run = lambda cmd, **k: ran.append(cmd) or Result(32)
assert t.main(["--root", str(root), "--outer-namespace", "mnt:[2]", "--", "true"]) == 125
assert len(ran) == 1 and ran[0][0] == "mount", ran
for status, expected in ((0, 0), (7, 7), (-9, 137)):
    t.subprocess.run = lambda cmd, **k: Result(0 if cmd[0] == "mount" else status)
    assert t.main(["--root", str(root), "--outer-namespace", "mnt:[2]", "--", "true"]) == expected
seen_env = {}
def run_with_env(cmd, **kw):
    if cmd[0] != "mount":
        seen_env.update(kw.get("env") or {})
    return Result(0)
os.environ["TERM"] = "kmscon"
t.subprocess.run = run_with_env
assert t.main(["--root", str(root), "--outer-namespace", "mnt:[2]", "--", "true"]) == 0
assert seen_env.get("TERM") == "linux", seen_env
os.environ["TERM"] = "dumb"
seen_env.clear()
assert t.main(["--root", str(root), "--outer-namespace", "mnt:[2]", "--", "true"]) == 0
assert seen_env.get("TERM") == "dumb", seen_env
if old_term is None:
    os.environ.pop("TERM", None)
else:
    os.environ["TERM"] = old_term
t.shutil.which = lambda name: None
refused("util-linux", lambda: t.namespace_command(root, ["x"]))
t.shutil.which, t.mount_namespace, t.subprocess.run = which, namespace, real_run

# A tree that still has something mounted in it is never replaced or deleted.
info = tmp / "mountinfo"
spaced = tmp / "with space"
info.write_text(
    f"1 0 0:1 / / rw - ext4 x rw\n2 1 0:2 / {root}/dev rw - devtmpfs x rw\n3 1 0:3 / {root}-other rw - tmpfs x rw\n"
    f"4 1 0:4 / {str(spaced).replace(' ', chr(92) + '040')}/run rw - tmpfs x rw\n")
assert t.mounts_below(root, info) == [f"{root}/dev"]
assert t.mounts_below(spaced, info) == [f"{spaced}/run"]
assert t.mounts_below(tmp / "none", info) == [] and t.mounts_below(root, tmp / "missing") == []
t.mounts_below = lambda path: [f"{path}/dev"]
refused("unmount these before", lambda: root_build.refuse_mounts(root), root_build.RootBuildError)
PY
pass "mounts stay in a private namespace and inside the target root"

# --- scriptlet results through the pacman seam -------------------------------------
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import contextlib, io, os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import root_build as r
tmp = Path(sys.argv[2])
r.initialize_keyring = lambda *_args: None
r.release_gpg_agent = lambda *_args: None
r.os.geteuid = lambda: 1000
seen = tmp / "seen"

def install(name, body, **options):
    stub = tmp / f"pacman-{name}"
    stub.write_text(f'#!/bin/bash\nprintf "%s\\n" "$@" "LC_ALL=$LC_ALL" "TMPDIR=${{TMPDIR:-}}" >"{seen}"\n'
                    f'prev=""; for a in "$@"; do [[ $prev != --hookdir ]] || {{ [[ -d $a ]] || exit 1; ls -l "$a" >>"{seen}" 2>&1; }}; prev=$a; done\n{body}\n')
    stub.chmod(0o755)
    r.pacman_tool = lambda: str(stub)
    root = tmp / f"pacman-root-{name}"
    root.mkdir()
    package = {"demo": {"version": "1-1", "arch": "any", "sha256": "0"}}
    return r.install_packages_pacman(root, tmp, package, ["demo"], None, **options)

os.environ.update(LC_ALL="vi_VN.UTF-8", TMPDIR=str(tmp / "gone"))
import tempfile
tempfile.tempdir = str(tmp)
failing = ("echo 'installing demo...'; echo '/tmp/alpm_x/.INSTALL: line 2: boom: command not found'; "
           "echo 'error: command failed to execute correctly'")
assert install("ok", "echo 'warning: directory permissions differ'")[0]["name"] == "demo"
log = seen.read_text()
assert "LC_ALL=C\n" in log and "TMPDIR=\n" in log, log
assert "90-mkinitcpio-install.hook -> /dev/null" in log, log
for name, body, text in (("scriptlet", failing, "boom: command not found"), ("exit", "echo 'error: no'; exit 1", "failed to install")):
    try:
        install(name, body)
    except r.RootBuildError as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(name)
err = io.StringIO()
with contextlib.redirect_stderr(err):
    assert install("allowed", failing, allow_scriptlet_errors=True)
assert "1 package scriptlet or hook error" in err.getvalue()
assert not list(tmp.glob("tom-hooks-*")), "hook mask directory left behind"
PY
pass "failed scriptlets fail the build unless allowed, and temporary files are removed"

# --- real namespaces -----------------------------------------------------------------
if (( EUID == 0 )) && [[ $(uname -s) == Linux ]] && command -v unshare >/dev/null; then
  mkdir "$TMP/real"
  before=$(cat /proc/self/mountinfo)
  run_real() {
    python3 - "$PROJECT_ROOT" "$TMP/real" "$@" <<'PY'
import subprocess, sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import target_chroot
host = sys.argv[3] == "host"
sys.exit(subprocess.run(target_chroot.namespace_command(sys.argv[2], sys.argv[4:], host_devices=host)).returncode)
PY
  }
  # shellcheck disable=SC2016 # expanded by the inner shell
  run_real minimal bash -euc 'r=$1
    echo x >"$r/dev/null"; [[ $(head -c4 "$r/dev/zero" | wc -c) == 4 ]]; [[ -c $r/dev/pts/ptmx ]]
    [[ $(readlink "$r/dev/fd") == /proc/self/fd ]]; [[ -r $r/proc/self/status && -d $r/sys/class ]]
    [[ $(readlink "$r/proc/1/exe") == *python* ]]; [[ -z $(find "$r/dev" -type b) ]]
    ! touch "$r/sys/kernel/x" 2>/dev/null; touch "$r/run/x" "$r/tmp/x"' _ "$TMP/real" || fail "minimal mounts"
  # shellcheck disable=SC2016
  run_real host bash -euc '[[ $(ls "$1/dev" | wc -l) == $(ls /dev | wc -l) ]]; ! touch "$1/run/x" 2>/dev/null' _ "$TMP/real" ||
    fail "host device mounts"
  status=0
  # shellcheck disable=SC2016
  run_real minimal bash -c 'sleep 300 & echo $! >"$1/leftover"; exit 9' _ "$TMP/real" || status=$?
  assert_eq "$status" 9 "command status"
  ! pgrep -f '^sleep 300' >/dev/null || fail "a background process survived the command"
  run_real minimal sleep 301 &
  runner=$!
  for _ in {1..50}; do pgrep -f '^sleep 301' >/dev/null && break; sleep 0.1; done
  pkill -KILL -x unshare
  wait "$runner" 2>/dev/null || true
  for _ in {1..50}; do pgrep -f '^sleep 301' >/dev/null || break; sleep 0.1; done
  ! pgrep -f '^sleep 301' >/dev/null || fail "killing unshare must end the command"
  assert_eq "$(cat /proc/self/mountinfo)" "$before" "host mounts are unchanged"
  [[ -z $(find "$TMP/real/dev" "$TMP/real/run" "$TMP/real/tmp" -mindepth 1) ]] || fail "files leaked below the mounts"
  pass "real mounts give scriptlets /dev, /proc and /sys and never reach the host"
else
  pass "real mounts never reach the host # SKIP needs root on Linux with unshare"
fi

printf '\nS0 target chroot checks passed.\n'
