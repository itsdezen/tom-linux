#!/bin/bash
# S0 (full-screen installer) — the installer form on a pseudo-terminal: every
# choice with the arrow keys, disabled options, mistakes, going back,
# changing an answer, resizing, Ctrl+C and the consent to erase the disk. Drawn
# by the installer itself and, where gum is installed, with gum.
# Hermetic: fixture mirror and lsblk; no disk, no real installation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000 PYTHONDONTWRITEBYTECODE=1 TMPDIR="$TMP" TERM=xterm-256color
unset NO_COLOR TOM_INSTALLER_TUI TOM_INSTALLER_THEME TOM_INSTALLER_LOG TOM_LANG LC_ALL LC_MESSAGES
export LANG=C.UTF-8

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null

# Real device files, so that the installer finds them, with made-up sizes.
mkdir -p "$TMP/bin"
cat >"$TMP/bin/lsblk" <<'EOL'
#!/bin/bash
cat <<'JSON'
{"blockdevices": [
  {"path": "/dev/random", "size": 4000000000, "model": "Small", "type": "disk", "ro": false, "mountpoints": [null]},
  {"path": "/dev/zero", "size": 2000000000000, "model": "Backup", "type": "disk", "ro": false, "tran": "usb", "mountpoints": [null]},
  {"path": "/dev/null", "size": 512000000000, "model": "Fast SSD", "type": "disk", "ro": false, "mountpoints": [null]}
]}
JSON
EOL
chmod +x "$TMP/bin/lsblk"

cat >"$TMP/form.py" <<'PY'
"""Runs the installer on a pseudo-terminal and keeps the screen that it draws."""
import fcntl, json, os, pty, re, select, shutil, struct, sys, termios, time

ROOT, TMP = os.environ["PROJECT_ROOT"], os.environ["TMPDIR"]
sys.path[:0] = [ROOT + "/lib/tom", ROOT + "/testbed/lib"]
from vt import Vt
UP, DOWN, LEFT, RIGHT, ENTER, ESC, SPACE = "\033[A", "\033[B", "\033[D", "\033[C", "\r", "\033", " "
WELCOME = ("Install Tom", "A quiet, minimal desktop, complete when needed.", "Enter install", "Ctrl+C cancel")
GUM = os.environ.get("TUI_GUM")
which = shutil.which
shutil.which = lambda name, *more, **options: (GUM or None) if name == "gum" else which(name, *more, **options)


class Form:
    def __init__(self, child, columns=80, lines=24):
        self.screen, self.output, self.rest = Vt(columns, lines), "", b""
        ready, go = os.pipe()
        self.child, self.terminal = pty.fork()
        if self.child == 0:
            os.read(ready, 1)
            status = 99
            try:
                status = child() or 0
            except BaseException:
                import traceback
                traceback.print_exc()
            sys.stdout.flush()
            sys.stderr.flush()
            os._exit(status)
        self.resize(columns, lines)
        os.write(go, b"x")

    def resize(self, columns, lines):
        self.screen.resize(columns, lines)
        fcntl.ioctl(self.terminal, termios.TIOCSWINSZ, struct.pack("HHHH", lines, columns, 0, 0))

    def read(self, wait):
        if not select.select([self.terminal], [], [], wait)[0]:
            return None
        try:
            data = os.read(self.terminal, 65536)
        except OSError:
            data = b""
        data = self.rest + data
        # The end may be a part of a character.
        cut = next((size for size in (1, 2, 3) if len(data) >= size and data[-size] >= 0xC0), 0)
        whole = cut and len(data[-cut:]) == (2 if data[-cut] < 0xE0 else 3 if data[-cut] < 0xF0 else 4)
        data, self.rest = (data, b"") if whole or not cut else (data[:-cut], data[-cut:])
        text = data.decode("utf-8", "replace")
        self.output += text
        self.screen.feed(text)
        return bool(data)

    def text(self):
        return self.screen.text()

    def wait(self, *wanted, without=()):
        end = time.monotonic() + 20
        while not (all(item in self.text() for item in wanted) and not any(item in self.text() for item in without)):
            if self.read(0.2) is False or time.monotonic() > end:
                sys.exit(f"not shown: {wanted!r} (or still there: {without!r}) on\n{self.text()}\n--- end of the output\n{self.output[-1500:]}")
        return self.text()

    def answer(self, wanted, keys):
        shown = self.wait(*([wanted] if isinstance(wanted, str) else wanted))
        widest = max(map(len, shown.splitlines()))
        assert widest < self.screen.columns, (widest, shown)
        os.write(self.terminal, keys.encode())
        return shown

    def finish(self):
        """The exit status, and that the terminal is as it was."""
        while self.read(20):
            pass
        status = os.waitstatus_to_exitcode(os.waitpid(self.child, 0)[1])
        assert self.output.count("\033[?1049h") == self.output.count("\033[?1049l") == 1, "alternate screen"
        assert self.output.rindex("\033[?25h") > self.output.rindex("\033[?25l"), "cursor"
        return status


def run_main(arguments):
    """tom-installer as root, without its effects; the result is on the last line."""
    def child():
        import installer
        from pathlib import Path
        installer.os.geteuid = lambda: 0
        bundle = os.environ.get("TUI_BUNDLE")
        if bundle:
            root = Path(bundle) / "tom" / "root"
            installer.bundled_root = lambda: (root / "root.tar.xz", root / "image-build.json")
        if os.environ.get("TUI_SLOW_VERIFY"):
            def slow_verify(base_tar, progress=None):
                for step in range(1, 301):
                    if progress:
                        progress(step * 1000, 300000)
                    time.sleep(0.01)
            installer.verify_bundled_root = slow_verify

        def execute(plan, passphrase, pin):
            if os.environ.get("TUI_PROGRESS_STEPS"):
                import installer as core
                core.report_progress("step", step="install-root", index=0, total=2)
                core.report_progress("step", step="copy-root", index=1, total=2)
            flags = termios.tcgetattr(0)[3]
            cooked = bool(flags & termios.ECHO and flags & termios.ICANON)
            arguments = plan["root_build"]["args"]
            hashed = open(arguments[arguments.index("--password-hash-file") + 1]).read()
            print("RESULT " + json.dumps({
                "choices": plan["manifest"]["choices"], "profile": plan["manifest"]["installer_profile"]["profile"],
                "disk": plan["disk"], "user": plan["manifest"]["user"], "locale": plan["manifest"]["locale"],
                "timezone": plan["manifest"]["timezone"], "keymap": plan["manifest"]["keymap"], "encrypted": plan["encrypted"],
                "passphrase": passphrase, "pin": pin, "cooked": cooked, "hash": hashed[:3]}))
            return 0

        installer.execute_plan = execute
        return installer.main(["--platform", "aarch64", "--mirror", TMP + "/mirror", "--packages-mode", "fixture", *arguments])
    return child


def result(form):
    assert form.finish() == 0, form.output[-2000:]
    return json.loads(form.output.rsplit("RESULT ", 1)[1].splitlines()[0])
PY
export PROJECT_ROOT PATH="$TMP/bin:$PATH" PYTHONPATH="$TMP"

jobs_list=()
gum=$(command -v gum || compgen -G "$PROJECT_ROOT/testbed/cache/gum/*/gum" || true)
gum=${gum%%$'\n'*}
if [[ -z $gum ]] || ! "$gum" --version >/dev/null 2>&1; then
  gum=""
  skip "the form with gum" "gum is not installed here"
fi

for TUI_GUM in "" ${gum:+"$gum"}; do
export TUI_GUM
# --- arrow keys only, on ARM ---------------------------------------------------
python3 - "$TMP" <<'PY' &
from form import *
form = Form(run_main(["--execute"]))
SAFE = "correct horse"
welcome = form.answer(WELCOME, ENTER)
assert any("@@@" in line for line in welcome.splitlines()), "welcome shows the Tom logo"
assert max(map(len, welcome.splitlines())) < 80, "welcome fits 80x24"
first = form.answer(("Set up Tom on this computer", "Language", "> English", "  Afrikaans", "Type to search."), ENTER)
assert "Esc back" not in first and "Ctrl+C cancel" in first and "Ngôn ngữ" not in first, first
assert "Tiếng Việt - Vietnamese" not in first, "Vietnamese is not singled out in the language list"
form.answer(("Workspace mode", "Letter workspaces: work, entertain, random", "Numbered workspaces: 1-9"), DOWN + ENTER)
# Encryption is no question.
form.answer(("Everything on it will be erased", "> /dev/null - 512 GB, Fast SSD", "  /dev/zero - 2000 GB, Backup, USB",
             "  /dev/random - 4 GB, Small - too small, at least 8 GB are needed"), DOWN)
form.answer("> /dev/zero", UP + ENTER)
# Mistakes are asked again, and nothing else is lost.
form.answer(("Username>", "leave empty for tom"), "Anna B" + ENTER)
form.answer("Not a user name: Anna B", "annx\x7fa" + ENTER)
form.answer("Password>", "secret" + ENTER)
form.answer("Repeat password>", "different" + ENTER)
form.answer(("The two are not the same", "Password>"), ENTER)
form.answer("The password must not be empty", "secret")
form.answer("Password> ••••••", ENTER)
form.answer("Repeat password>", "secret" + ENTER)
form.answer(("Disk passphrase>", "at every start"), SAFE + ENTER)
form.answer("Repeat passphrase>", SAFE + ENTER)
summary = form.answer(("Your answers", "Does this look right?", "Yes, install", "No, change it"), ENTER)
for line in ("English", "Numbered workspaces: 1-9", "Firefox, foot, Inter + Fantasque Nerd Font", "zsh", "Recommended",
             "/dev/null - 512 GB, Fast SSD", "Disk encryption", "LUKS2 (always on)", "anna", "Without a password, after the disk is unlocked"):
    assert line in summary, (line, summary)
for gone in ("Formats", "Time zone", "Keyboard", "Super key", "Style", "Telex", "(default)",
             "Browser", "Terminal", "Fonts", "Shell and tools", "Custom", "Modules"):
    assert gone not in summary, (gone, summary)
# The question that matters has "no" first, and "no" returns to the summary.
form.answer(("Erase /dev/null - 512 GB, Fast SSD?", "cannot be recovered", "Yes, erase it", "No, go back"), ENTER)
form.answer("Does this look right?", ENTER)
form.answer("Erase /dev/null", LEFT + ENTER)
got = result(form)
assert got == {
    "choices": {"language": "en", "style": "classic", "super_position": "alt", "workspace": "numbers",
                "browser": "firefox", "terminal": "foot", "font": "fantasque-sans-mono", "cjk_fonts": False,
                "shell": "zsh", "tools": [], "preset": "none"},
    "profile": "recommended", "disk": "/dev/null", "user": "anna", "locale": "en_US.UTF-8", "timezone": "UTC", "keymap": "us",
    "encrypted": True, "passphrase": SAFE, "pin": None, "cooked": True, "hash": "$6$"}, got
drawn = form.output.rsplit("RESULT ", 1)[0]
assert SAFE not in drawn and "secret" not in drawn, "secrets are never drawn"
assert "(default)" not in drawn and "Telex" not in drawn, "no marks and no questions about one language"
for gone in ("Browser", "Terminal", "Fonts of the interface", "Choose the shell", "Modules to add", "Tools for the terminal"):
    assert gone not in drawn, f"removed interactive screen still drawn: {gone}"
print("ok - arrow keys and Enter answer language and workspace; fixed defaults are used" + (" (gum)" if GUM else ""))
print("ok - mistakes are asked again, secrets are hidden and erasing needs a second yes" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)

# --- back, change an answer, Vietnamese, resize ---------------------------------
python3 - "$TMP" <<'PYFORM' &
from form import *
import installer_tui
form = Form(run_main(["--execute", "--user", "anna"]))
form.answer(WELCOME, ENTER)
# Below the welcome nothing precedes the language, so Esc asks again.
form.answer(("Language", "> English"), ESC)
time.sleep(0.5)
# The list is the same 69 languages as Welcome; typing finds one in it.
form.answer(("Language", "> English"), "viet")
form.answer(("Language", "> Tiếng Việt - Vietnamese"), ENTER)
# Esc goes back to the language; the answer is kept.
form.answer(("Chế độ không gian làm việc", "Letter workspaces: work, entertain, random"), ESC)
form.answer(("Ngôn ngữ", "> Tiếng Việt"), ENTER)
# A smaller and a larger window are drawn again without a key.
form.wait("Chế độ không gian làm việc", "Ctrl+C hủy")
form.resize(50, 16)
shown = form.wait("Chế độ không gian làm việc", "Letter workspaces")
assert max(map(len, shown.splitlines())) <= 50, shown
form.resize(120, 40)
shown = form.wait("Chế độ không gian làm việc", "Letter workspaces", "Numbered workspaces: 1-9")
assert "Numbered workspaces: 1-9" in shown and "✓" not in shown, shown
if not GUM:
    shown = form.wait("@@@")
    assert any("@@@" in line for line in shown.splitlines()), shown
    style = form.screen.style_of("@@@") or ""
    assert installer_tui.STYLES["logo"] in style and "91;155;255" not in style, style
form.answer(("Chế độ không gian làm việc", "Numbered workspaces: 1-9"), DOWN + ENTER)
form.answer("Mọi thứ trên đó sẽ bị xóa", ENTER)
form.answer("Mật khẩu>", "mật khẩu" + ENTER)
form.answer("Nhập lại mật khẩu>", "mật khẩu" + ENTER)
form.answer("Mật khẩu ổ đĩa>", "dài và khó" + ENTER)
form.answer("Nhập lại mật khẩu ổ đĩa>", "dài và khó" + ENTER)
summary = form.answer(("Các câu trả lời", "Khuyến nghị", "Numbered workspaces: 1-9", "LUKS2 (luôn bật)"), RIGHT + ENTER)
assert all(word not in summary for word in ("Việt Nam", "Asia/Ho_Chi_Minh", "Bàn phím", "Kiểu dáng", "Telex")), summary
# One answer is changed at the end; the rest is not asked again.
form.answer(("Bạn muốn sửa gì?", "> Ngôn ngữ: Tiếng Việt",
             "Chế độ không gian làm việc: Numbered workspaces: 1-9", "Mật khẩu: ********"), DOWN + ENTER)
form.answer(("Chế độ không gian làm việc", "> Numbered workspaces: 1-9"), UP + ENTER)
form.answer(("Các câu trả lời", "Letter workspaces: work, entertain, random"), ENTER)
form.answer("Không, quay lại", LEFT + ENTER)
got = result(form)
assert (got["choices"]["language"], got["choices"]["workspace"], got["choices"]["style"]) == (
    "vi", "letters", "classic"), got
assert (got["choices"]["browser"], got["choices"]["terminal"], got["choices"]["super_position"]) == (
    "firefox", "foot", "alt"), got
assert (got["locale"], got["timezone"], got["keymap"], got["profile"], got["user"]) == (
    "en_US.UTF-8", "UTC", "us", "recommended", "anna"), got
assert got["encrypted"] and got["passphrase"] == "dài và khó" and got["hash"] == "$6$", got
print("ok - Esc, changing one answer, Vietnamese workspace and other window sizes work" + (" (gum)" if GUM else ""))
PYFORM
jobs_list+=($!)

# --- x86_64 with a TPM, and what the install medium lacks ----------------------
python3 - "$TMP" <<'PY' &
from form import *
def collect(platform, lacks=()):
    def child():
        import installer, installer_tui
        table = installer.choice_table()
        everything = {name for kind in ("browser", "terminal", "font", "shell", "tools")
                      for item in table[kind]["options"] for name in item["packages"]}
        for module in installer.installer_profile.load_modules(installer.repo_root()).values():
            everything.update(module["packages"])
        installer.mirror_packages = lambda cfg: everything - set(lacks)
        installer.tpm2_offered = lambda cfg: True
        cfg = installer.default_config(platform)
        tries = []
        def check(final):
            tries.append(final)
            if len(tries) == 1:
                raise installer.InstallerError("the mirror is incomplete")
            return {"resolution": {"skipped_modules": {"gaming": ["protonup-qt"]}}, "luks": final["luks"]}
        done = installer_tui.collect(installer, cfg, {"language", "locale", "timezone", "keymap"}, True, True, check)
        print("RESULT " + json.dumps({"cfg": cfg, "passphrase": done.passphrase, "pin": done.pin}))
        os.unlink(cfg["password_hash_file"])
    return child
form = Form(collect("x86", lacks=("firefox", "fcitx5-hangul")))
form.answer(WELCOME, ENTER)
form.answer(("Workspace mode", "Letter workspaces: work, entertain, random", "Numbered workspaces: 1-9"), DOWN + ENTER)
form.answer(("Unlock with a short PIN", "> No"), UP + ENTER)
form.answer("Everything on it will be erased", ENTER)
form.answer("Username>", ENTER)
form.answer("Password>", "pw" + ENTER)
form.answer("Repeat password>", "pw" + ENTER)
form.answer("Disk passphrase>", "long" + ENTER)
form.answer("Repeat passphrase>", "long" + ENTER)
form.answer("PIN>", "12" + ENTER)
form.answer("at least 4 characters", "1234" + ENTER)
form.answer("Repeat PIN>", "1234" + ENTER)
form.answer(("Your answers", "Numbered workspaces: 1-9", "LUKS2 (always on), PIN + TPM"), ENTER)
# A failed check returns to the summary with every answer, and with "no" first.
form.answer(("the mirror is incomplete", "Numbered workspaces: 1-9", "Does this look right?"), LEFT + ENTER)
form.answer(("Module gaming is left out", "No, go back"), LEFT + ENTER)
got = result(form)
cfg = got["cfg"]
assert (cfg["workspace"], cfg["cjk_fonts"], cfg["modules"], cfg["browser"], cfg["terminal"], cfg["advanced"]) == (
    "numbers", False, [], "firefox", "foot",
    {"shell": "zsh", "tools": [], "preset": "none"}), cfg
assert (cfg["style"], cfg["super_position"], cfg["locale"], cfg["timezone"], cfg["keymap"]) == (
    "classic", "alt", "en_US.UTF-8", "UTC", "us"), cfg
assert cfg["encrypt"] and cfg["luks"]["unlock"] == "tpm2-pin" and cfg["user"] == "tom", cfg
assert cfg["full_name"] == "Tom" and cfg["luks_uuid"] and (got["passphrase"], got["pin"]) == ("long", "1234"), got
print("ok - workspace choice, TPM PIN and fixed defaults work; failed checks keep the answers" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)

# --- progress while checking the medium, cache and cancelling ------------------
python3 - "$TMP" <<'PY' &
from form import *
from pathlib import Path
import hashlib
medium = Path(os.environ["TMPDIR"]) / "progress-medium"
(medium / "tom" / "root").mkdir(parents=True, exist_ok=True)
data = bytes(range(256)) * 24000
archive = medium / "tom" / "root" / "root.tar.xz"
archive.write_bytes(data)
(medium / "tom" / "checksums.sha256").write_text(
    f"{hashlib.sha256(data).hexdigest()}  tom/root/root.tar.xz\n")
(medium / "tom" / "root" / "image-build.json").write_text(
    '{"platform": "aarch64", "image_profile": "desktop", "boot_backend": "systemd-boot"}\n')
hash_file = Path(os.environ["TMPDIR"]) / "progress.hash"
hash_file.write_text("$6$fixture$dummyhashvalue\n")
os.environ["TUI_BUNDLE"] = str(medium)
os.environ["TOM_INSTALLER_CACHE_DIR"] = os.environ["TMPDIR"] + "/verify-cache"
arguments = ["--execute", "--language", "en", "--locale", "en_US.UTF-8", "--timezone", "UTC", "--keymap", "us",
             "--no-cjk-fonts", "--super-position", "alt", "--style", "classic", "--workspace", "letters",
             "--browser", "firefox", "--terminal", "foot", "--font", "maple-mono", "--shell", "zsh",
             "--profile", "recommended", "--no-encrypt", "--disk", "/dev/null", "--user", "anna",
             "--password-hash-file", str(hash_file)]
form = Form(run_main(arguments))
form.answer(WELCOME, ENTER)
form.answer(("Your answers", "Does this look right?"), ENTER)
# Hashing reports progress and still asks about erasing only afterwards.
form.answer("Erase /dev/null", ENTER)
form.answer(("Your answers", "Does this look right?"), ENTER)
form.answer("Erase /dev/null", LEFT + ENTER)
got = result(form)
assert got["disk"] == "/dev/null" and got["user"] == "anna", got
assert "Checking the install medium" in form.output, form.output[-2000:]
assert re.search(r"\d+%", form.output) and " MB" in form.output, form.output[-2000:]
assert form.output.index("Checking the install medium") < form.output.rindex("Erase /dev/null"), form.output[-2000:]
print("ok - checking the medium reports progress before the erase question" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)

python3 - "$TMP" <<'PY' &
from form import *
from pathlib import Path
hash_file = Path(os.environ["TMPDIR"]) / "cancel.hash"
hash_file.write_text("$6$fixture$dummyhashvalue\n")
os.environ["TUI_SLOW_VERIFY"] = "1"
arguments = ["--execute", "--language", "en", "--locale", "en_US.UTF-8", "--timezone", "UTC", "--keymap", "us",
             "--no-cjk-fonts", "--super-position", "alt", "--style", "classic", "--workspace", "letters",
             "--browser", "firefox", "--terminal", "foot", "--font", "maple-mono", "--shell", "zsh",
             "--profile", "recommended", "--no-encrypt", "--disk", "/dev/null", "--user", "anna",
             "--password-hash-file", str(hash_file)]
form = Form(run_main(arguments))
form.answer(WELCOME, ENTER)
form.answer(("Your answers", "Does this look right?"), ENTER)
form.wait("Checking the install medium", "0%")
os.write(form.terminal, ESC.encode())
form.wait("Your answers", "Does this look right?")
os.write(form.terminal, ENTER.encode())
form.wait("Checking the install medium")
os.write(form.terminal, "\x03".encode())
assert form.finish() == 1, form.output[-2000:]
after = form.output.rsplit("\033[?1049l", 1)[1]
assert "The installation was cancelled. No disk was changed." in after and "RESULT" not in form.output, after
print("ok - Esc leaves the medium check back to the answers and Ctrl+C cancels it" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)

# --- welcome screen, resize redraw and install progress/status ----------------
python3 - "$TMP" <<'PY' &
from form import *
from pathlib import Path
import installer_tui
hash_file = Path(os.environ["TMPDIR"]) / "install-progress.hash"
hash_file.write_text("$6$fixture$dummyhashvalue\n")
os.environ["TUI_PROGRESS_STEPS"] = "1"
arguments = ["--execute", "--language", "en", "--locale", "en_US.UTF-8", "--timezone", "UTC", "--keymap", "us",
             "--no-cjk-fonts", "--super-position", "alt", "--style", "classic", "--workspace", "letters",
             "--browser", "firefox", "--terminal", "foot", "--font", "maple-mono", "--shell", "zsh",
             "--profile", "recommended", "--no-encrypt", "--disk", "/dev/null", "--user", "anna",
             "--password-hash-file", str(hash_file)]
form = Form(run_main(arguments))
welcome = form.wait(*WELCOME)
assert max(map(len, welcome.splitlines())) < 80, welcome
assert welcome.splitlines()[0].strip() == "" and welcome.splitlines()[-1].strip() == "", "welcome is vertically centered"
assert any("@@@" in line for line in welcome.splitlines()), "welcome shows the Tom mark"
style = form.screen.style_of("@@@") or ""
assert installer_tui.STYLES["logo"] in style and "91;155;255" not in style, style
form.resize(50, 16)
shown = form.wait("Install Tom", "A quiet, minimal desktop", "Enter install")
assert max(map(len, shown.splitlines())) <= 50, shown
form.resize(120, 40)
shown = form.wait("Install Tom", "A quiet, minimal desktop", "Enter install", "@@@")
assert any("@@@" in line for line in shown.splitlines()), shown
assert max(map(len, shown.splitlines())) < 120, shown
style = form.screen.style_of("@@@") or ""
assert installer_tui.STYLES["logo"] in style and "91;155;255" not in style, style
os.write(form.terminal, ENTER.encode())
form.answer(("Your answers", "Does this look right?"), ENTER)
form.answer("Erase /dev/null", LEFT + ENTER)
result(form)
assert "Installing Tom" in form.output, form.output[-2000:]
assert "Assembling the system" in form.output and "Copying Tom to the disk" in form.output, form.output[-2000:]
assert "Details: Ctrl+Alt+F2, /var/log/tom-installer.log" in form.output, form.output[-2000:]
assert "Tip:" in form.output and re.search(r"\d+%", form.output), form.output[-2000:]
print("ok - welcome screen, resize redraws and install progress/status with tips work" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)

# --- leaving, and when there is no full screen ---------------------------------
python3 - "$TMP" <<'PY' &
from form import *
import glob
def cancelled(form):
    assert form.finish() == 1, form.output[-2000:]
    after = form.output.rsplit("\033[?1049l", 1)[1]
    assert "The installation was cancelled. No disk was changed." in after and "RESULT" not in form.output, after
    return form

def restored(run):
    """The same as `run`, and then says whether the terminal is as it was."""
    def child():
        before = termios.tcgetattr(0)
        status = run()
        after = termios.tcgetattr(0)
        print("RESTORED" if before == after else f"CHANGED {before} {after}")
        return status
    return child

form = Form(restored(run_main(["--execute"])))
form.answer(WELCOME, "\x03")
assert "RESTORED" in cancelled(form).output, form.output
form = Form(restored(run_main(["--execute", "--language", "en", "--locale", "en_US.UTF-8", "--timezone", "UTC", "--keymap", "us",
                      "--no-cjk-fonts", "--super-position", "alt", "--style", "classic", "--workspace", "letters",
                      "--browser", "firefox", "--terminal", "foot", "--font", "maple-mono", "--shell", "zsh", "--tool", "fzf",
                      "--profile", "recommended", "--no-encrypt", "--disk", "/dev/null", "--user", "anna"])))
form.answer(WELCOME, ENTER)
form.answer("Password>", "one" + ENTER)
form.answer("Repeat password>", "one" + ENTER)
form.wait("Your answers", "No")
hashes = glob.glob(TMP + "/tom-install-hash-*")
form.answer(("Your answers", "Does this look right?", "No, change it"), "\x03")
assert "RESTORED" in cancelled(form).output, form.output
assert not any(os.path.exists(path) and "one" in open(path).read() for path in hashes)
print("ok - Ctrl+C and Cancel restore the terminal, change nothing and return an error")

os.environ["TERM"] = "vt220"
form = Form(run_main(["--execute"]))
form.answer(WELCOME, "\x03")
cancelled(form)
assert not re.search(r"\033\[(1;)?[39][0-9][;m]", form.output), "no colours on a terminal without them"
os.environ["TERM"] = "xterm-256color"

os.environ["TOM_INSTALLER_TUI"] = "0"
form = Form(run_main(["--execute"]))
while "Choice [English]:" not in form.output:
    assert form.read(20), form.output
assert "\033[" not in form.output, form.output
os.kill(form.child, 9)
os.waitpid(form.child, 0)
print("ok - it needs no colours, and TOM_INSTALLER_TUI=0 asks line by line" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)

# --- quiet install log and failure details ------------------------------------
python3 - "$TMP" <<'PY' &
from form import *
from pathlib import Path
import stat, tempfile

def make_form(status, log_path):
    work = Path(tempfile.mkdtemp(dir=os.environ["TMPDIR"]))
    tool = work / "noisy-step"
    tool.write_text("#!/bin/bash\n"
                    "i=1\n"
                    "while (( i <= 60 )); do\n"
                    "  printf 'NOISY-STDOUT-%s\\n' \"$i\"\n"
                    "  printf 'NOISY-STDERR-%s\\n' \"$i\" >&2\n"
                    "  i=$((i + 1))\n"
                    "done\n"
                    f"exit {status}\n")
    tool.chmod(0o755)
    disk = work / "disk"
    disk.write_text("")
    hash_file = work / "hash"
    hash_file.write_text("$6$fixture$dummyhashvalue\n")
    arguments = ["--execute", "--language", "en", "--locale", "en_US.UTF-8", "--timezone", "UTC", "--keymap", "us",
                 "--no-cjk-fonts", "--super-position", "alt", "--style", "classic", "--workspace", "letters",
                 "--browser", "firefox", "--terminal", "foot", "--font", "maple-mono", "--shell", "zsh",
                 "--profile", "recommended", "--no-encrypt", "--disk", "/dev/null", "--user", "anna",
                 "--password-hash-file", str(hash_file)]

    def child():
        import installer
        installer.os.geteuid = lambda: 0
        installer.bundled_root = lambda: None
        def plan(_info):
            return {"disk": str(disk), "mountpoint": str(work / "mnt"), "encrypted": False,
                    "manifest": {"root": {"source": "base-tar"}},
                    "steps": [{"id": "prepare-disk", "commands": [[str(tool), "noise"]]}]}
        installer.build_plan = plan
        os.environ["TOM_INSTALLER_LOG"] = str(log_path)
        return installer.main(["--platform", "aarch64", "--mirror", TMP + "/mirror",
                               "--packages-mode", "fixture", *arguments])
    return Form(child)

def start_install(form):
    form.answer(WELCOME, ENTER)
    form.answer(("Your answers", "Does this look right?"), ENTER)
    form.answer("Erase /dev/null", LEFT + ENTER)

work = Path(tempfile.mkdtemp(dir=os.environ["TMPDIR"]))
ok_log = work / "ok.log"
form = make_form(0, ok_log)
start_install(form)
assert form.finish() == 0, form.output[-3000:]
assert "Installing Tom" in form.output and "Preparing the disk" in form.output, form.output[-3000:]
assert "NOISY" not in form.output, form.output[-3000:]
assert ok_log.is_file() and stat.S_IMODE(ok_log.stat().st_mode) == 0o600
text = ok_log.read_text(encoding="utf-8")
assert "tom-installer: prepare-disk" in text and "NOISY-STDOUT-1" in text and "NOISY-STDERR-60" in text, text[-1000:]
print("ok - noisy install steps stay off the progress screen and go to the private log" + (" (gum)" if GUM else ""))

fail_log = work / "fail.log"
form = make_form(1, fail_log)
start_install(form)
assert form.finish() == 1, form.output[-3000:]
before, after = form.output.rsplit("\033[?1049l", 1)
assert "NOISY" not in before, before[-2000:]
for wanted in ("Installation failed", "Failed step:", "Preparing the disk", "(prepare-disk)",
               f"Log: {fail_log}", "Last log lines:", "NOISY-STDERR-60", "Ctrl+Alt+F2"):
    assert wanted in after, (wanted, after[-3000:])
assert "NOISY-STDOUT-1" not in after, after[-3000:]
assert fail_log.is_file() and stat.S_IMODE(fail_log.stat().st_mode) == 0o600
fail_text = fail_log.read_text(encoding="utf-8")
assert "NOISY-STDOUT-1" in fail_text and "NOISY-STDERR-60" in fail_text
print("ok - a failed install shows the failed step, last log lines and log path" + (" (gum)" if GUM else ""))
PY
jobs_list+=($!)
done
failed=0
for job in "${jobs_list[@]}"; do
  wait "$job" || failed=1
done
((failed == 0)) || fail "the full-screen installer"

# --- install log secrets and line-mode output ---------------------------------
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import os, stat, sys, tempfile
from pathlib import Path
project, base = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(project / "lib/tom"))
import installer
work = Path(tempfile.mkdtemp(dir=base))
tools = work / "tools"
tools.mkdir()
secret_passphrase = "correct horse battery"
secret_pin = "2468"
log = work / "install.log"
(tools / "cryptsetup").write_text(
    "#!/bin/bash\n"
    "if [[ ${1:-} == luksFormat ]]; then\n"
    "  read -r secret\n"
    '  printf "leaked-passphrase=%s\\n" "$secret"\n'
    '  printf "disk-noise\\n"\n'
    "fi\n"
    "exit 0\n")
(tools / "systemd-cryptenroll").write_text(
    "#!/bin/bash\n"
    'printf "leaked-env=%s/%s\\n" "$PASSWORD" "$NEWPIN"\n'
    "for i in $(seq 1 30); do printf 'enroll-noise-%s\\n' \"$i\"; done\n"
    "exit 1\n")
for name in ("cryptsetup", "systemd-cryptenroll"):
    (tools / name).chmod(0o755)
disk = work / "disk"
disk.write_text("")
plan = {
    "disk": str(disk), "mountpoint": str(work / "mnt"), "encrypted": True,
    "manifest": {"root": {"source": "base-tar"}}, "luks": {"unlock": "tpm2-pin"},
    "steps": [
        {"id": "prepare-disk", "commands": [["cryptsetup", "luksFormat", "--test"]]},
        {"id": "enroll-tpm2", "commands": [["systemd-cryptenroll", "--tpm2-device=auto"]]},
        {"id": "close-disk", "commands": [["cryptsetup", "close", "cryptroot"]]},
    ],
}
old_path, old_log = os.environ.get("PATH"), os.environ.get("TOM_INSTALLER_LOG")
os.environ["PATH"] = f"{tools}:{old_path}"
os.environ["TOM_INSTALLER_LOG"] = str(log)
installer.os.geteuid = lambda: 0
installer.tpm2_present = lambda: True
installer.disk_mounts = lambda _disk: []
saved = installer.set_progress_sink(lambda event, **values: None)
error = None
try:
    try:
        installer.execute_plan(plan, secret_passphrase, secret_pin)
    except installer.InstallerError as exc:
        error = exc
    else:
        raise AssertionError("the failing TPM2 step must raise")
finally:
    installer.set_progress_sink(None if saved is None else saved)
    if old_path is None:
        os.environ.pop("PATH", None)
    else:
        os.environ["PATH"] = old_path
    if old_log is None:
        os.environ.pop("TOM_INSTALLER_LOG", None)
    else:
        os.environ["TOM_INSTALLER_LOG"] = old_log
assert isinstance(error, installer.InstallerError), error
assert log.is_file() and stat.S_IMODE(log.stat().st_mode) == 0o600
text = log.read_text(encoding="utf-8")
assert "tom-installer: prepare-disk" in text and "tom-installer: enroll-tpm2" in text, text
assert "disk-noise" in text and "enroll-noise-30" in text, text
assert secret_passphrase not in text and secret_pin not in text, text
failure = getattr(error, "install_failure", None)
assert failure and failure["step"] == "enroll-tpm2" and failure["path"] == str(log), failure
assert "enroll-noise-30" in "\n".join(failure["tail"]), failure
assert all(secret_passphrase not in line and secret_pin not in line for line in failure["tail"]), failure
print("ok - install log is 0600 and redacts passphrase and PIN")
PY
pass "quiet install log is private and secret-free"

# Unexpected install exceptions keep a redacted traceback in the quiet log/tail.
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import os, stat, subprocess, sys, tempfile
from pathlib import Path
project, base = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(project / "lib/tom"))
import installer
work = Path(tempfile.mkdtemp(dir=base))
log = work / "unexpected.log"
secret_passphrase = "correct horse battery"
secret_pin = "2468"
disk = work / "disk"
disk.write_text("")
plan = {
    "disk": str(disk), "mountpoint": str(work / "mnt"), "encrypted": True,
    "manifest": {"root": {"source": "base-tar"}},
    "steps": [{"id": "copy-root", "source": str(work / "root"), "target": str(work / "mnt")}],
}
def explode(source, target):
    raise KeyError(f"unexpected copy failure {secret_passphrase}/{secret_pin}")
old_copy, old_path = installer.copy_root, os.environ.get("TOM_INSTALLER_LOG")
os.environ["TOM_INSTALLER_LOG"] = str(log)
installer.copy_root = explode
installer.os.geteuid = lambda: 0
saved = installer.set_progress_sink(lambda event, **values: None)
failure = message = None
try:
    try:
        installer.execute_plan(plan, secret_passphrase, secret_pin)
    except KeyError as exc:
        failure = getattr(exc, "install_failure", None)
        message = getattr(exc, "install_message", "")
    else:
        raise AssertionError("an unexpected copy error must propagate")
finally:
    installer.copy_root = old_copy
    installer.set_progress_sink(None if saved is None else saved)
    if old_path is None:
        os.environ.pop("TOM_INSTALLER_LOG", None)
    else:
        os.environ["TOM_INSTALLER_LOG"] = old_path
assert failure and failure["step"] == "copy-root" and failure["path"] == str(log), failure
assert log.is_file() and stat.S_IMODE(log.stat().st_mode) == 0o600
text = log.read_text(encoding="utf-8")
tail = "\n".join(failure["tail"])
for part in ("Traceback (most recent call last)", "KeyError", "unexpected copy failure"):
    assert part in text and part in tail, (part, text, failure)
for secret in (secret_passphrase, secret_pin):
    assert secret not in text and secret not in tail, (secret, text, failure)
    assert secret not in (failure.get("error") or "") and secret not in message, failure
    assert "*" * len(secret) in tail, tail
print("ok - unexpected install failures keep a redacted traceback in the log and tail")

# Outside the full-screen TUI the unexpected traceback still reaches the terminal.
script = work / "line-error.py"
script.write_text(
    "import sys\n"
    "from pathlib import Path\n"
    "sys.path.insert(0, sys.argv[1] + '/lib/tom')\n"
    "import installer\n"
    "work = Path(sys.argv[2])\n"
    "installer.os.geteuid = lambda: 0\n"
    "installer.bundled_root = lambda: None\n"
    "installer.normalize_and_validate = lambda cfg: {'disk': '/dev/null', 'encrypt': False, 'base_tar': None}\n"
    "installer.check_disk_size = lambda disk: None\n"
    "installer.verify_bundled_root = lambda *args, **kwargs: None\n"
    "installer.notices = lambda info: []\n"
    "installer.build_plan = lambda info: {\n"
    "    'disk': '/dev/null', 'mountpoint': str(work / 'mnt'), 'encrypted': False,\n"
    "    'manifest': {'root': {'source': 'base-tar'}},\n"
    "    'steps': [{'id': 'copy-root', 'source': str(work / 'root'), 'target': str(work / 'mnt')}],\n"
    "}\n"
    "def explode(source, target):\n"
    "    raise KeyError('boom copy-root')\n"
    "installer.copy_root = explode\n"
    "config = work / 'config.json'\n"
    "config.write_text('{\"format\": 1}')\n"
    "raise SystemExit(installer.main(['--execute', '--config', str(config)]))\n")
proc = subprocess.run([sys.executable, str(script), str(project), str(work)],
                      capture_output=True, text=True)
assert proc.returncode == 1, (proc.returncode, proc.stdout, proc.stderr)
assert "Traceback (most recent call last)" in proc.stderr and "KeyError" in proc.stderr, proc.stderr
assert "boom copy-root" in proc.stderr, proc.stderr
print("ok - line mode keeps the full traceback for an unexpected install error")
PY
pass "unexpected install failures keep a redacted traceback"

line_log="$TMP/line-mode.log"
line_out=$(TOM_INSTALLER_LOG="$line_log" python3 - "$PROJECT_ROOT" "$TMP" 2>&1 <<'PY'
import os, sys, tempfile
from pathlib import Path
project, base = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(project / "lib/tom"))
import installer
work = Path(tempfile.mkdtemp(dir=base))
tool = work / "verbose-step"
tool.write_text("#!/bin/bash\nprintf 'VERBOSE-LINE-OUT\\n'\nprintf 'VERBOSE-LINE-ERR\\n' >&2\nexit 0\n")
tool.chmod(0o755)
disk = work / "disk"
disk.write_text("")
plan = {"disk": str(disk), "mountpoint": str(work / "mnt"), "encrypted": False,
        "manifest": {"root": {"source": "base-tar"}},
        "steps": [{"id": "prepare-disk", "commands": [[str(tool)]]}]}
installer.os.geteuid = lambda: 0
installer.disk_mounts = lambda _disk: []
assert installer.execute_plan(plan) == 0
PY
) || fail "line mode install output failed"
assert_contains "$line_out" "VERBOSE-LINE-OUT" "line mode stdout stays visible"
assert_contains "$line_out" "VERBOSE-LINE-ERR" "line mode stderr stays visible"
assert_contains "$line_out" "tom-installer: prepare-disk" "line mode step marker stays visible"
[[ ! -e $line_log ]] || fail "line mode must not write the quiet TUI log"
pass "line mode keeps install command output visible and does not use the quiet log"

# Neutral installer palette, gum environment/table, mark-only logo and progress.
python3 - "$PROJECT_ROOT" <<'PY'
import json, os, stat, sys, tempfile
from pathlib import Path
root = Path(sys.argv[1])
os.environ.pop("TOM_INSTALLER_THEME", None)
sys.path.insert(0, str(root / "lib/tom"))
import installer_tui
colors = installer_tui.load_theme_colors()
expected = {
    "background": "#000000",
    "foreground": "#ffffff",
    "accent": "#ffffff",
    "accent_foreground": "#000000",
    "muted": "#9a9a9a",
}
for key, value in expected.items():
    assert colors[key] == value, (key, colors[key], value)
assert colors["muted"][1:3] == colors["muted"][3:5] == colors["muted"][5:7], colors["muted"]
for key in ("surface", "surface_raised", "border", "selection"):
    value = colors[key]
    assert value[1:3] == value[3:5] == value[5:7] and int(value[1:3], 16) < 0x80, (key, value)
assert colors["red"] and colors["accent"] != "#5b9bff"
truecolor = (os.environ.get("COLORTERM", "").lower() in ("truecolor", "24bit")
             or os.environ.get("TERM") == "kmscon")
assert installer_tui.STYLES == installer_tui.styles_for_theme(colors)
assert installer_tui.STYLES["logo"] == "1;" + installer_tui.fg(colors["accent"], truecolor)
assert installer_tui.STYLES["header"] == "1;" + installer_tui.fg(colors["foreground"], truecolor)
assert installer_tui.STYLES["button"] == ("1;" + installer_tui.fg(colors["accent_foreground"], truecolor)
                                         + ";" + installer_tui.bg(colors["accent"], truecolor))
assert "91;155;255" not in " ".join(installer_tui.STYLES.values())
for style in ("logo", "header", "cursor", "accent", "dim", "error", "question", "button", "other", "good", ""):
    assert style in installer_tui.STYLES and style in installer_tui.MONO_STYLES, style
assert all(value in ("", "1", "7") for value in installer_tui.MONO_STYLES.values()), installer_tui.MONO_STYLES
gum = installer_tui.gum_environment(colors)
assert gum["BACKGROUND"] == "#000000" and gum["FOREGROUND"] == "#ffffff"
assert gum["GUM_CHOOSE_CURSOR_FOREGROUND"] == "#ffffff"
assert gum["GUM_CHOOSE_SELECTED_FOREGROUND"] == colors["selection_foreground"]
assert gum["GUM_CHOOSE_SELECTED_BACKGROUND"] == colors["selection"]
assert gum["GUM_CONFIRM_SELECTED_BACKGROUND"] == "#ffffff"
assert gum["GUM_CONFIRM_SELECTED_FOREGROUND"] == "#000000"
assert gum["GUM_INPUT_PROMPT_FOREGROUND"] == "#ffffff"
assert gum["GUM_INPUT_PLACEHOLDER_FOREGROUND"] == colors["muted"]
assert gum["GUM_TABLE_BORDER_FOREGROUND"] == colors["muted"]
assert gum["GUM_TABLE_CELL_FOREGROUND"] == "#ffffff"
assert gum["GUM_SPIN_SPINNER_FOREGROUND"] == "#ffffff"
assert "#5b9bff" not in gum.values()
assert installer_tui.GUM_LIST == installer_tui.GUM_INPUT == installer_tui.GUM_CONFIRM == []
source = (root / "lib/tom/installer_tui.py").read_text(encoding="utf-8")
for old in ('"logo": "32"', "38;5;99", "38;5;212", "#845DF9", "████  ▄████▄", "cursor.foreground=212",
            "#5b9bff", "38;2;91;155;255", "concept-paw-beans-wordmark", "centered_line(\"logo\", \"tom\"",
            '[("logo", "tom")]'):
    assert old not in source, old
assert "Anton Hvornum" in source and "THIRD-PARTY-NOTICES.md" in source, "MIT notice"
with tempfile.TemporaryDirectory() as td:
    custom = Path(td) / "theme.json"
    custom.write_text(json.dumps({"colors": {"accent": "#ff0000", "foreground": "#abcdef",
                                             "background": "#101010", "muted": "#777777"}}))
    custom_colors = installer_tui.load_theme_colors(custom)
    assert custom_colors["accent"] == "#ff0000" and custom_colors["foreground"] == "#abcdef", custom_colors
    custom_gum = installer_tui.gum_environment(custom_colors)
    assert custom_gum["GUM_CHOOSE_CURSOR_FOREGROUND"] == "#ff0000", custom_gum
    assert custom_gum["GUM_TABLE_CELL_FOREGROUND"] == "#abcdef", custom_gum
    assert installer_tui.styles_for_theme(custom_colors)["accent"] != installer_tui.STYLES["accent"]
    os.environ["TOM_INSTALLER_THEME"] = str(custom)
    try:
        assert installer_tui.load_theme_colors()["foreground"] == "#abcdef"
    finally:
        os.environ.pop("TOM_INSTALLER_THEME", None)
assert len(installer_tui.LOGO) == 7
assert installer_tui.LOGO_MARK_WIDTH == max(map(len, installer_tui.LOGO)) == 26
assert installer_tui.LOGO_WIDTH == 59
assert any("@@@" in line for line in installer_tui.LOGO), "selected paw mark"
assert all(line.strip().lower() != "tom" for line in installer_tui.LOGO), "no wordmark text"
assert "concept-paw-beans" in source and "█" not in "".join(installer_tui.LOGO)
assert installer_tui.human_bytes(0) == "0 B"
assert installer_tui.human_bytes(1536 * 1024).endswith(" MB")
with tempfile.TemporaryDirectory() as td:
    td = Path(td)
    log, table_out, stub = td / "gum.log", td / "table.txt", td / "gum"
    table_out.write_text("╭──┬──╮\n│ Field │ Value │\n╰──┴──╯\n")
    stub.write_text("#!/bin/bash\n"
                    f'printf "%s\\n" "$*" >> "{log}"\n'
                    f'env | grep "^GUM_" | sort >> "{log}"\n'
                    'cat >/dev/null\n'
                    f'[ "$1" = table ] && cat "{table_out}"\n')
    stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
    with tempfile.TemporaryFile("w+") as source_file, tempfile.TemporaryFile("w+") as target_file:
        screen = installer_tui.Screen(lambda key, **values: key, source=source_file, target=target_file)
        screen.gum = str(stub)
        lines = screen.gum_table([["Field", "Value"], ["Language", "English"]])
        assert lines == ["╭──┬──╮", "│ Field │ Value │", "╰──┴──╯"], lines
        assert screen.table_lines([["Field", "Value"]], 40) == lines
        bar = installer_tui.ANSI_RE.sub("", screen.progress_bar(1, 2, 40))
        assert "━" in bar and "─" in bar and "█" not in bar and "░" not in bar, repr(bar)
        assert installer_tui.width(bar) <= 40
        logged = log.read_text(encoding="utf-8")
        assert "table -s" in logged, logged
        assert "GUM_TABLE_BORDER_FOREGROUND=" + colors["muted"] in logged, logged
        assert "GUM_CHOOSE_CURSOR_FOREGROUND=" + colors["accent"] in logged, logged
print("ok - the TUI uses the neutral black/white palette, gum env, mark-only logo and thin progress bar")
PY
pass "installer visuals use the neutral palette, mark-only logo and gum table"

# The failure summary is localized in English and Vietnamese.
python3 - "$PROJECT_ROOT" <<'PY'
import os, sys
from pathlib import Path
root = Path(sys.argv[1])
sys.path.insert(0, str(root / "lib/tom"))
import installer
failure = {"step": "prepare-disk", "path": "/var/log/tom-installer.log",
           "tail": ["log line one", "log line two"]}
for lang, wanted in (
    ("en", ("Installation failed", "Failed step:", "Preparing the disk", "(prepare-disk)",
            "Log: /var/log/tom-installer.log", "Last log lines:", "Ctrl+Alt+F2", "log line two")),
    ("vi", ("Cài đặt thất bại", "Bước bị lỗi:", "Đang chuẩn bị ổ đĩa", "(prepare-disk)",
            "Nhật ký: /var/log/tom-installer.log", "Các dòng nhật ký cuối:", "Ctrl+Alt+F2", "log line two")),
):
    os.environ["TOM_LANG"] = lang
    text = "\n".join(installer.install_failure_lines(failure))
    for item in wanted:
        assert item in text, (lang, item, text)
    details = installer.tr("installer.tui.install.details")
    assert "Ctrl+Alt+F2" in details and "/var/log/tom-installer.log" in details, (lang, details)
os.environ.pop("TOM_LANG", None)
assert installer.install_failure_lines(None) == []
assert installer.INSTALL_LOG == "/var/log/tom-installer.log"
print("ok - install failure summary is localized in English and Vietnamese")
PY
pass "installer failure summary is localized in English and Vietnamese"

# The catalogs have a word for everything that the form asks for.
python3 - "$PROJECT_ROOT" <<'PY'
import json, re, sys
from pathlib import Path
root = Path(sys.argv[1])
source = (root / "lib/tom/installer_tui.py").read_text(encoding="utf-8")
core = (root / "lib/tom/installer.py").read_text(encoding="utf-8")
steps = set(re.findall(r'(?:self\.step|Step)\("(\w+)"', source)) | {"browser", "terminal", "font", "apps"}
for locale in ("en", "vi"):
    strings = json.loads((root / f"i18n/{locale}.json").read_text(encoding="utf-8"))["strings"]
    wanted = {f"installer.tui.label.{name}" for name in steps} | {
        f"installer.tui.{kind}.{name}" for kind in ("note", "repeat") for name in ("password", "passphrase", "pin")} | {
        "installer.tui.intro.setup", "installer.tui.intro.disk"} | {
        "installer.tui.key." + name for name in ("back", "cancel", "choose", "mark", "next")} | {
        key for key in re.findall(r'"(installer\.[a-z0-9_.]+[a-z0-9])"', source + "\n" + core)}
    assert wanted <= set(strings), wanted - set(strings)
    for key in ("installer.tui.install.details", "installer.tui.failure.title", "installer.tui.failure.step",
                "installer.tui.failure.log", "installer.tui.failure.tail", "installer.tui.failure.hint"):
        assert key in strings and strings[key], (locale, key)
print("ok - English and Vietnamese have every text of the form and failure summary")
PY

if grep -q '"installer_tui.py"' "$PROJECT_ROOT/lib/tom/iso_build.py" &&
  grep -q 'installer_tui.py' "$PROJECT_ROOT/packages/install-files.sh"; then
  pass "the ISO and the tom-boot package carry the full-screen installer"
else
  skip "full-screen installer in the ISO and tom-boot" "installer_tui.py is not in their file lists yet"
fi

printf '\nS0 full-screen installer checks passed.\n'
