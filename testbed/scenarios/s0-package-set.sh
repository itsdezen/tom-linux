#!/bin/bash
# S0 (package set) — which packages a Tom root gets: the default list matches
# `tom pkg defaults`, dependencies are resolved against the mirror and the base
# root, incomplete mirrors and modules are refused or left out before anything
# is written, and a root from a complete mirror has its services, login session,
# modules and first-boot hardware setup in place. pacman is a stub that unpacks
# the fixture mirror; no network, no root, no host mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
# shellcheck source=../lib/m3-fixture.sh
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1 SOURCE_DATE_EPOCH=1700000000
ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"

# --- lists --------------------------------------------------------------------
for platform in x86 aarch64 aarch64-apple aarch64-qualcomm aarch64-n1x aarch64-gb10; do
  assert_eq "$(python3 - "$PROJECT_ROOT" "$platform" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import package_set
print("\n".join(package_set.default_packages(sys.argv[1] + "/install", sys.argv[2])))
PY
)" "$("$PROJECT_ROOT/bin/tom-pkg-defaults" "$platform")" "default packages of $platform"
done
pass "the root builder and tom pkg defaults compose the same lists"

# --- default basic desktop apps -----------------------------------------------
basic_apps=(file-roller gnome-calculator gnome-calendar gnome-clocks gnome-text-editor
  gnome-weather loupe papers)
for platform in x86 aarch64 aarch64-apple aarch64-qualcomm aarch64-n1x aarch64-gb10; do
  defaults=$("$PROJECT_ROOT/bin/tom-pkg-defaults" "$platform")
  for app in "${basic_apps[@]}"; do
    assert_contains "$defaults" "$app" "default app $app for $platform"
  done
done
pass "the eight basic desktop apps are part of every platform's default set"

# --- resolver -----------------------------------------------------------------
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import io, lzma, sys, tarfile
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import installer_profile as profiles
import package_set as p
tmp = Path(sys.argv[2])


def repo(**entries):
    return {name: {"name": name, "version": "1-1", "arch": "any", "depends": [], "provides": [],
                   "conflicts": [], **fields} for name, fields in entries.items()}


def resolve(packages, required, installed=()):
    selected, unresolved = p.resolve(packages, "aarch64", required, list(installed))
    assert len(selected) == len(set(selected))
    return selected, unresolved


def base(name, version="1-1", provides=()):
    return {"name": name, "version": version, "provides": list(provides)}


# Dependencies come first, and cycles end.
cycle = repo(app={"depends": ["mesa"]}, mesa={"depends": ["glvnd"]}, glvnd={"depends": ["mesa"]})
assert resolve(cycle, ["app"]) == (["glvnd", "mesa", "app"], {})

# A virtual dependency: requested first, then the base root's, then by name.
audio = repo(app={"depends": ["jack"]}, jack2={"provides": ["jack"]}, pipejack={"provides": ["jack"]})
assert resolve(audio, ["app"])[0] == ["jack2", "app"]
assert resolve(audio, ["app", "pipejack"])[0] == ["pipejack", "app"]
assert resolve(audio, ["app"], [base("pipejack", provides=["jack"])])[0] == ["pipejack", "app"]
assert resolve(audio, ["app"], [base("other", provides=["jack"])])[0] == ["app"]
audio["jack2"]["conflicts"] = ["sound"]
audio["sound"] = {**audio["app"], "name": "sound", "depends": []}
assert "pipejack" in resolve(audio, ["app", "sound"])[0], "a conflicting provider is not chosen"
# Without the base root's packages, virtual names are left to pacman.
assert p.resolve(audio, "aarch64", ["app"]) == (["app"], {})

# Versions and sonames.
versions = repo(app={"depends": ["lib>=2"]}, lib={}, so={"depends": ["libx.so=2-64"]},
                x={"provides": ["libx.so=2-64"]}, old={"depends": ["libx.so=1-64"]})
assert resolve(versions, ["app"])[1] == {"app": ["lib>=2"]}
assert resolve(versions, ["app"], [base("lib2", provides=["lib=2"])]) == (["app"], {})
assert resolve(versions, ["so"])[0] == ["x", "so"]
assert resolve(versions, ["old"])[1] == {"old": ["libx.so=1-64"]}
# The base root's own version does not help: pacman upgrades it to the mirror's.
assert resolve(versions, ["app"], [base("lib", "2-1")])[1] == {"app": ["lib>=2"]}

for packages, required, text in (
    (cycle, ["app", "bluez", "gone"], "missing from repository: bluez, gone"),
    (repo(app={"arch": "x86_64"}), ["app"], "not compatible with aarch64"),
    (repo(app={"depends": ["lib"]}, lib={"arch": "x86_64"}), ["app"], "required by 'app'"),
):
    try:
        resolve(packages, required)
    except p.PackageSetError as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(text)
print("ok - dependencies, provisions, versions and cycles are resolved like pacman does")

# Module gaps: the module's own packages and the dependencies they bring.
modules = {key: {"packages": names} for key, names in {
    "good": ["app"], "lacking": ["app", "zed", "ack"], "broken": ["old"]}.items()}
assert p.module_gaps({**cycle, **versions, "app": cycle["app"]}, "aarch64", ["mesa"], modules, []) == {
    "broken": ["libx.so=1-64"], "lacking": ["ack", "zed"]}

# The package database of a base tarball, with and without "./".
with tarfile.open(tmp / "base.tar.gz", "w:gz") as tar:
    for name, text in (
        ("./var/lib/pacman/local/zlib-1-1/desc", "%NAME%\nzlib\n\n%VERSION%\n1-1\n\n%PROVIDES%\nlibz.so=1-64\n"),
        ("var/lib/pacman/local/bash-5-1/desc", "%NAME%\nbash\n\n%VERSION%\n5-1\n"),
        ("var/lib/pacman/local/bash-5-1/files", "%FILES%\n"),
    ):
        info = tarfile.TarInfo(name)
        info.size = len(text)
        tar.addfile(info, io.BytesIO(text.encode()))
assert p.installed_in_tar(tmp / "base.tar.gz") == [
    base("bash", "5-1"), base("zlib", provides=["libz.so=1-64"])]
with lzma.open(tmp / "base.tar.xz", "wb", format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC64, preset=6) as xz:
    with tarfile.open(fileobj=xz, mode="w") as tar:
        for name, text in (
            ("./var/lib/pacman/local/zlib-1-1/desc", "%NAME%\nzlib\n\n%VERSION%\n1-1\n\n%PROVIDES%\nlibz.so=1-64\n"),
            ("var/lib/pacman/local/bash-5-1/desc", "%NAME%\nbash\n\n%VERSION%\n5-1\n"),
        ):
            info = tarfile.TarInfo(name)
            info.size = len(text)
            tar.addfile(info, io.BytesIO(text.encode()))
assert p.installed_in_tar(tmp / "base.tar.xz") == [
    base("bash", "5-1"), base("zlib", provides=["libz.so=1-64"])]
print("ok - module gaps and the base root's packages are found (gzip and xz)")
PY

# --- a complete mirror --------------------------------------------------------
tom_fixture_write_spec "$TMP/spec.json"
fcitx=(fcitx5 fcitx5-configtool fcitx5-gtk fcitx5-qt fcitx5-chinese-addons fcitx5-hangul fcitx5-m17n fcitx5-unikey noto-fonts-cjk)
tom_fixture_add_defaults "$TMP/spec.json" aarch64 docker docker-compose docker-buildx "${fcitx[@]}" sof-firmware \
  firefox fish webapp-manager tom-font-maple-mono starship zoxide
python3 - "$TMP/spec.json" "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
spec, project = sys.argv[1], Path(sys.argv[2])
data = json.load(open(spec))
for package in data["packages"]:
    if package["name"] == "tom":
        for fragment in sorted(project.glob("modules/*/fragments/**/*")):
            if fragment.is_file():
                rel = fragment.relative_to(project).as_posix()
                package["files"][f"usr/share/tom/{rel}"] = fragment.read_text()
json.dump(data, open(spec, "w"))
PY
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_arch_base "$TMP/arch.tar.gz"
tom_fixture_pacman "$TMP"
export TOM_ROOT_PACMAN="$TMP/pacman" TOM_ROOT_PACMAN_KEY="$TMP/pacman-key"

build() {
  local root=$1
  shift
  "$PROJECT_ROOT/bin/tom-root-build" --root "$root" --base-tar "$TMP/arch.tar.gz" --packages-mode pacman \
    --mirror "$TMP/mirror" --platform aarch64 --boot limine --user tom --root-uuid "$ROOT_UUID" \
    --esp-uuid "$ESP_UUID" "$@" 2>"$TMP/stderr"
}
root="$TMP/recommended"
out=$(build "$root" --dry-run) || fail "$(cat "$TMP/stderr")"
assert_contains "$out" "not packaged yet: linux-tom (the kernel of the base image is used)" "kernel fallback reported"
assert_contains "$out" "not packaged yet: tom-boot-secure" "missing Secure Boot support reported"
out=$(build "$root") || fail "$(cat "$TMP/stderr")"
assert_contains "$out" "profile recommended (modules: none)" "recommended profile"
assert_eq "$(cat "$TMP/pacman.removed")" "ex-vi-compat vim vim-runtime" "the editor is Neovim"
python3 - "$PROJECT_ROOT" "$root" <<'PY'
import json, subprocess, sys
project, root = sys.argv[1:]
manifest = json.load(open(root + "/etc/tom/image-build.json"))
names = {package["name"] for package in manifest["packages"]}
defaults = set(subprocess.run([project + "/bin/tom-pkg-defaults", "aarch64"], text=True, check=True,
                              stdout=subprocess.PIPE).stdout.split())
assert defaults - names == {"linux-tom", "tom-boot-secure"}, defaults - names
assert {"fcitx5", "fcitx5-unikey"} <= names, "the input method framework and Telex are defaults"
assert not names & {"docker", "docker-compose", "docker-buildx", "lazydocker", "tailscale", "fcitx5-configtool", "fcitx5-hangul"}, \
    "optional module packages are not part of the default"
assert manifest["packages_mode"] == "pacman" and manifest["package_set"]["complete"] is True
assert set(manifest["package_set"]["fallbacks"]) == {"linux-tom", "tom-boot-secure"}
installed = {entry["name"] for entry in manifest["installed"]}
assert installed == names | {"linux-aarch64"}, "Vim of the base image is gone"
assert "neovim" in installed
assert {"btop", "starship", "superfile", "tmux"} <= installed, "seeded template tools are installed by default"
assert "foot" in installed, "foot is the default terminal"
assert "firefox" in installed, "Firefox is the only preinstalled browser"
assert {"btop", "starship", "superfile", "tmux", "fzf", "zoxide", "fastfetch", "lazygit", "eza", "neovim"} <= installed, "default tools"
assert {"file-roller", "gnome-calculator", "gnome-calendar", "gnome-clocks",
        "gnome-text-editor", "gnome-weather", "loupe", "papers"} <= installed
assert {"file-roller", "gnome-calculator", "gnome-calendar", "gnome-clocks",
        "gnome-text-editor", "gnome-weather", "loupe", "papers"} <= defaults
assert len(manifest["services"]) == 9 and manifest["module_services"] == []
PY
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import subprocess, sys
from pathlib import Path
project, tmp = sys.argv[1], Path(sys.argv[2])
installed = set((tmp / "pacman.log").read_text().splitlines()[-1].split())
dependencies = set((tmp / "pacman.asdeps").read_text().split())
defaults = set(subprocess.run([project + "/bin/tom-pkg-defaults", "aarch64"], text=True, check=True,
                              stdout=subprocess.PIPE).stdout.split())
assert dependencies and dependencies < installed, dependencies - installed
assert not dependencies & defaults, dependencies & defaults
PY
pass "what only came for other packages is marked as a dependency"
wants="$root/etc/systemd/system"
assert_eq "$(readlink "$wants/display-manager.service")" "/usr/lib/systemd/system/greetd.service" "greetd alias"
assert_eq "$(readlink "$wants/timers.target.wants/fstrim.timer")" "/usr/lib/systemd/system/fstrim.timer" "timer"
assert_eq "$(readlink "$wants/multi-user.target.wants/power-profiles-daemon.service")" \
  "/usr/lib/systemd/system/power-profiles-daemon.service" "power profiles"
assert_file "$root/usr/lib/systemd/system/bluetooth.service"
assert_contains "$(cat "$root/etc/greetd/config.toml")" \
  'command = "bash /usr/share/tom/config/hypr/greeter.sh"' "the graphical login"
assert_not_contains "$(cat "$root/etc/greetd/config.toml")" "initial_session" "it asks for the password without encryption"
assert_contains "$(cat "$root/etc/systemd/system/greetd.service.d/10-tom-console.conf")" \
  "ExecStartPre=-/usr/bin/kill -s RTMIN+21 1" "boot messages stay out of the login prompt"
assert_eq "$(cat "$root/etc/issue")" '\S \r (\l)' "the login prompt uses only what agreety understands"
assert_eq "$(cat "$root/etc/locale.gen")" $'#en_US.UTF-8 UTF-8\nen_US.UTF-8 UTF-8' "locale to generate"
[[ ! -e $root/etc/tom/modules.json ]] || fail "no module state without modules"
[[ ! -e $root/var/lib/pacman/sync ]] || fail "package databases must not outlive the mirror"
pass "the recommended root has the complete default set, its services and a desktop login"

# --- modules --------------------------------------------------------------------
root="$TMP/custom"
build "$root" --profile custom --module containers >/dev/null || fail "$(cat "$TMP/stderr")"
assert_eq "$(jq -c . "$root/etc/tom/modules.json")" \
  '{"version":2,"modules":["containers"],"packages":["docker","docker-buildx","docker-compose"],"fragments":["etc/tom/fragments/containers/docker/daemon.json"],"services":{"enabled":["docker.service"],"disabled":[]}}' \
  "module state"
assert_eq "$(readlink "$root/etc/tom/fragments/containers/docker/daemon.json")" \
  "/usr/share/tom/modules/containers/fragments/docker/daemon.json" "module fragment"
for unit in multi-user.target.wants/docker.service sockets.target.wants/docker.socket; do
  [[ -L $root/etc/systemd/system/$unit ]] || fail "module service not enabled: $unit"
done
# The module engine takes over what the root builder left. Its links name the
# directory that it runs from: /usr/share/tom/modules there, the repository here.
ln -sfn "$PROJECT_ROOT/modules/containers/fragments/docker/daemon.json" \
  "$root/etc/tom/fragments/containers/docker/daemon.json"
jq -r '.installed[].name' "$root/etc/tom/image-build.json" >"$root/etc/tom/mock-packages.txt"
printf 'docker.service\n' >"$root/etc/tom/mock-services.txt"
engine() {
  env TOM_TARGET_ROOT="$root" TOM_STATE_FILE="$root/etc/tom/modules.json" TOM_PACKAGE_BACKEND=mock \
    TOM_SERVICE_BACKEND=mock "$PROJECT_ROOT/bin/tom" module "$@"
}
assert_contains "$(engine list)" "containers       installed" "module engine sees the module"
out=$(engine apply --dry-run)
assert_contains "$out" "packages to install: none" "nothing left to install"
assert_contains "$out" "services to enable: none" "nothing left to enable"
out=$(engine remove --dry-run containers)
assert_contains "$out" "packages to remove: docker docker-buildx docker-compose" "module packages are removable"
assert_contains "$out" "services to disable: docker.service" "module service is removable"
pass "a custom root carries its modules in the state of the module engine"

if build "$TMP/refused" --profile custom --module dev; then
  fail "a module the mirror cannot deliver must be refused"
fi
assert_contains "$(cat "$TMP/stderr")" \
  "module 'dev' needs package(s) missing from the offline mirror: base-devel, clang" "missing module packages named"
[[ ! -e $TMP/refused ]] || fail "refused module must not leave a root"
out=$(build "$TMP/full" --profile full) || fail "$(cat "$TMP/stderr")"
assert_contains "$out" "(modules: cjk-fonts, containers, input-methods, webapps)" "full installs what the mirror has"
assert_contains "$(cat "$TMP/stderr")" "module media is left out, the mirror lacks: ffmpeg" "left out module reported"
assert_eq "$(jq -c '.selected_modules, (.skipped_modules | has("media"))' "$TMP/full/etc/tom/install-profile.json")" \
  $'["cjk-fonts","containers","input-methods","webapps"]\ntrue' "left out modules recorded"
pass "missing module packages stop Custom and are left out of Full as whole modules"

# --- incomplete mirrors -----------------------------------------------------------
python3 - "$TMP/spec.json" "$TMP" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1]))
without = {"packages": [p for p in spec["packages"] if p["name"] not in ("bluez", "firefox")]}
json.dump(without, open(sys.argv[2] + "/spec-gap.json", "w"))
for package in spec["packages"]:
    if package["name"] == "hyprland":
        package["depends"] = ["aquamarine>=1"]
json.dump(spec, open(sys.argv[2] + "/spec-dep.json", "w"))
PY
for kind in gap dep; do
  tom_fixture_mirror "$TMP/spec-$kind.json" "$TMP/mirror-$kind" --platform aarch64 >/dev/null
done
refused() {
  local mirror=$1 text=$2
  if build "$TMP/refused" --mirror "$mirror"; then fail "must be refused: $text"; fi
  assert_contains "$(cat "$TMP/stderr")" "$text" "$text"
}
: >"$TMP/pacman.log"
refused "$TMP/mirror-gap" "missing from repository: bluez, firefox"
refused "$TMP/mirror-dep" "the mirror does not satisfy these dependencies: hyprland needs aquamarine>=1"
[[ ! -s $TMP/pacman.log ]] || fail "pacman must not run with an incomplete mirror"
if out=$("$PROJECT_ROOT/bin/tom-installer" --plan --no-encrypt --disk /dev/vda --user tom --platform aarch64 \
  --profile recommended --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --base-tar "$TMP/arch.tar.gz" \
  --mirror "$TMP/mirror-gap" --browser firefox </dev/null 2>&1); then
  fail "the installer must refuse an incomplete mirror"
fi
assert_contains "$out" "missing from repository: bluez, firefox" "installer checks the mirror before the disk"
pass "a missing default package or dependency is reported before anything is written"

# --- the install medium -------------------------------------------------------------
iso() {
  "$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/recommended" --output "$TMP/iso" --fixture "$@"
}
iso --mirror "$TMP/mirror" >/dev/null
assert_eq "$(jq -c '.profiles.modules, .profiles.missing_modules.media[0]' "$TMP/iso/iso/tom/manifest.json")" \
  $'["cjk-fonts","containers","input-methods","webapps"]\n"ffmpeg"' "modules on the medium"
if out=$(iso --mirror "$TMP/mirror-gap" 2>&1); then fail "an ISO needs a complete mirror"; fi
assert_contains "$out" "missing from repository: bluez, firefox" "incomplete ISO mirror"
cp -R "$TMP/iso/iso/tom" "$TMP/medium"
plan() {
  "$TMP/medium/installer/bin/tom-installer" --plan --no-encrypt --disk /dev/vda --user alice --root-uuid "$ROOT_UUID" \
    --esp-uuid "$ESP_UUID" "$@" </dev/null 2>"$TMP/stderr"
}
plan --profile full >"$TMP/plan.json" || fail "$(cat "$TMP/stderr")"
assert_contains "$(cat "$TMP/stderr")" "Module media is left out: the install medium lacks ffmpeg" "installer names it"
assert_eq "$(jq -c '[.root_build.args[] | select(. == "--detect-hardware")], .manifest.root.package_set.complete' \
  "$TMP/plan.json")" $'["--detect-hardware"]\ntrue' "installs from the medium detect this machine's hardware"
pass "the ISO carries the lists, checks its mirror and offers only complete modules"

# --- hardware packages at install time ------------------------------------------------
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import contextlib, io, json, sys
from pathlib import Path
tmp = Path(sys.argv[2])
sys.path.insert(0, str(tmp / "medium/installer/lib/tom"))
import root_build as r

args = json.loads((tmp / "plan.json").read_text())["root_build"]["args"]
args[args.index("--root") + 1] = str(tmp / "installed")
leaves = "usr/share/tom/install/hardware/leaves.list"
commands = []


def run_in_root(root, command, what):
    commands.append(what)
    assert (root / leaves).is_file(), "the prebuilt root brings the leaves"
    environment = dict(item.split("=", 1) for item in command if "=" in item and item[0] in "TPLH")
    assert environment["TOM_TARGET_ROOT"] == f"/{r.SCAN_REL}/root", "leaves must not write into the root"
    assert environment["TOM_PKG_DEFER"] == "1"
    queue = root / environment["TOM_PKG_QUEUE_FILE"].lstrip("/")
    queue.write_text("sof-firmware\nmesa\nsof-firmware\nbroadcom-wl-dkms\n")
    return "scan: n1x.sh failed\n"


r.run_in_root = run_in_root
(tmp / "pacman.log").write_text("")
errors = io.StringIO()
with contextlib.redirect_stderr(errors), contextlib.redirect_stdout(io.StringIO()):
    assert r.main(args) == 0, errors.getvalue()
root = tmp / "installed"
manifest = json.loads((root / "etc/tom/image-build.json").read_text())
assert commands == ["hardware detection"]
assert manifest["package_set"]["hardware"] == ["sof-firmware"]
assert manifest["package_set"]["hardware_pending"] == ["broadcom-wl-dkms"]
assert "needed by this hardware: broadcom-wl-dkms" in errors.getvalue()
assert "n1x.sh failed" in errors.getvalue()
assert (root / r.PENDING_REL).read_text() == "broadcom-wl-dkms\n"
assert not (root / r.SCAN_REL).exists()
transactions = (tmp / "pacman.log").read_text().splitlines()
assert len(transactions) == 1 and "sof-firmware" in transactions[0].split()
assert json.loads((root / "etc/tom/modules.json").read_text())["modules"] == [
    "cjk-fonts", "containers", "input-methods", "webapps"]

# nvidia-utils disables nouveau: it is no use without the kernel module.
packages = {name: {"name": name, "version": "1", "arch": "any", "depends": [], "provides": [], "conflicts": []}
            for name in ("nvidia-utils", "nvidia-open", "sof-firmware")}
r.verify_package_files = lambda *_args: None
for mirror, added, pending in (
        (packages, ["nvidia-open", "nvidia-utils", "sof-firmware"], []),
        ({key: value for key, value in packages.items() if key != "nvidia-open"},
         ["sof-firmware"], ["nvidia-open", "nvidia-utils"])):
    info = {"packages": mirror, "arch": "x86_64", "selected": [], "wanted": [], "base_installed": [], "repo_dir": tmp}
    assert r.add_hardware(info, ["nvidia-open", "nvidia-utils", "sof-firmware"]) == (added, pending)
    assert sorted(info["wanted"]) == added, "hardware packages are no dependencies"

# BCM4352 on x86_64 pulls broadcom-wl-dkms and linux-headers plus their DKMS
# build closure (dkms, gcc, make, pahole); all resolve in one transaction.
network = {
    "broadcom-wl-dkms": {"name": "broadcom-wl-dkms", "version": "6.30.223.271-51", "arch": "x86_64",
                         "depends": ["dkms"], "provides": [], "conflicts": []},
    "linux-headers": {"name": "linux-headers", "version": "7.3.11.arch1-2", "arch": "x86_64",
                      "depends": ["pahole"], "provides": [], "conflicts": []},
    "dkms": {"name": "dkms", "version": "3.5.2-1", "arch": "any",
             "depends": ["gcc", "make"], "provides": [], "conflicts": []},
    "gcc": {"name": "gcc", "version": "1", "arch": "x86_64", "depends": [], "provides": [], "conflicts": []},
    "make": {"name": "make", "version": "1", "arch": "x86_64", "depends": [], "provides": [], "conflicts": []},
    "pahole": {"name": "pahole", "version": "1:1.32-1", "arch": "x86_64", "depends": [], "provides": [], "conflicts": []},
}
info = {"packages": network, "arch": "x86_64", "selected": [], "wanted": [], "base_installed": [], "repo_dir": tmp}
assert r.add_hardware(info, ["broadcom-wl-dkms", "linux-headers"]) == (
    ["broadcom-wl-dkms", "linux-headers"], [])
assert set(info["selected"]) == set(network), info["selected"]
assert info["wanted"] == ["broadcom-wl-dkms", "linux-headers"], "hardware packages stay explicit"
print("ok - detected hardware is installed from the medium and the rest is noted")
PY
# --- choices of the installer -----------------------------------------------------------
# The root on the medium has the defaults, so choosing others also removes those.
plan --profile custom --module webapps --language vi --style sleek --super-position win --workspace numbers --browser firefox \
  --terminal foot --font maple-mono --shell bash --tool starship --tool zoxide >"$TMP/plan-choices.json" ||
  fail "$(cat "$TMP/stderr")"
root="$TMP/chosen"
rm -f "$TMP/pacman.removed"
jq -r --arg root "$root" '.root_build.args | .[index("--root") + 1] = $root | map(select(. != "--detect-hardware")) | .[]' \
  "$TMP/plan-choices.json" >"$TMP/args"
args=()
while IFS= read -r arg; do args+=("$arg"); done <"$TMP/args"
"$TMP/medium/installer/bin/tom-root-build" "${args[@]}" >/dev/null 2>"$TMP/stderr" || fail "$(cat "$TMP/stderr")"
assert_eq "$(cat "$TMP/pacman.removed")" "ttf-fantasque-nerd zsh" "defaults that were not chosen leave"
names=" $(jq -r '[.installed[].name] | join(" ")' "$root/etc/tom/image-build.json") "
for name in firefox foot tom-font-maple-mono starship zoxide fcitx5 fcitx5-unikey inter-font fzf fastfetch lazygit eza; do
  assert_contains "$names" " $name " "$name is installed"
done
for name in zsh ttf-fantasque-nerd fcitx5-qt; do
  assert_not_contains "$names" " $name " "$name is not installed"
done
home="$root/home/alice"
assert_eq "$(head -n 5 "$root/etc/xdg/mimeapps.list")" "[Default Applications]
text/html=firefox.desktop
application/xhtml+xml=firefox.desktop
x-scheme-handler/http=firefox.desktop
x-scheme-handler/https=firefox.desktop" "default browser"
assert_contains "$(cat "$root/etc/xdg/mimeapps.list")" "inode/directory=org.gnome.Nautilus.desktop" "default file manager"
assert_contains "$(cat "$root/etc/xdg/mimeapps.list")" "text/plain=org.gnome.TextEditor.desktop" "default text editor"
assert_contains "$(cat "$root/etc/xdg/mimeapps.list")" "application/pdf=org.gnome.Papers.desktop" "default document viewer"
assert_contains "$(cat "$root/etc/xdg/mimeapps.list")" "application/zip=org.gnome.FileRoller.desktop" "default archive manager"
assert_contains "$(cat "$root/etc/xdg/mimeapps.list")" "image/png=org.gnome.Loupe.desktop" "default image viewer"
assert_eq "$(cat "$root/etc/xdg/xdg-terminals.list")" "foot.desktop" "default terminal"
assert_eq "$(cd "$home/.config/tom" && head -n 3 language.conf style keyboard.conf fonts.conf | tr '
' ' ')" \
  '==> language.conf <== language = vi  ==> style <== sleek  ==> keyboard.conf <== super-position = win workspace-mode = numbers  ==> fonts.conf <== mono = Maple Mono ' \
  "settings of the first user"
[[ ! -e $home/.config/tom/shell.json ]] || fail "default terminal needs no shell.json"
assert_eq "$(cat "$home/.config/tom/keyboard.conf")" $'super-position = win\nworkspace-mode = numbers' \
  "workspace mode keeps the Super position line"
assert_eq "$(awk -F: '$1 == "alice" { print $7 }' "$root/etc/passwd")" "/bin/bash" "shell"
assert_contains "$(cat "$home/.bashrc")" 'command -v zoxide >/dev/null && eval "$(zoxide init bash)"' "tools in the shell"
bash -n "$home/.bashrc" || fail ".bashrc has an error"
assert_eq "$(jq -c '[.modules, .packages]' "$root/etc/tom/modules.json")" \
  '[["webapps"],["webapp-manager"]]' \
  "Web App Manager belongs to web apps with Firefox"
[[ ! -e $root/etc/tom/fragments/vietnamese-telex ]] || fail "no Telex module is installed"
assert_contains "$(cat "$root/etc/skel/.config/fcitx5/profile")" "Name=keyboard-us" "the default keyboard is seeded"
assert_not_contains "$(cat "$root/etc/skel/.config/fcitx5/profile")" "Name=unikey" "Telex is not auto-added outside region Vietnam"
# What the files say reaches the first session.
settings() {
  env -u TOM_LANG HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state" TOM_TARGET_ROOT= \
    PATH="$PROJECT_ROOT/bin:$PATH" "$PROJECT_ROOT/bin/tom" settings "$@"
}
settings apply >/dev/null || fail "the first session cannot apply the choices"
assert_eq "$(for key in appearance.style keyboard.super-position apps.terminal appearance.mono-font language.locale; do
  settings get "$key"; done | tr '\n' ' ')" "sleek win foot Maple Mono vi " "Settings shows the choices"
assert_contains "$(cat "$home/.config/foot/foot.ini")" "theme/foot.ini" "the terminal has the theme"
assert_contains "$(cat "$home/.local/state/tom/current/theme/foot.ini")" "font=Maple Mono:" "and the font"
# Installing the defaults over such a root brings them back and clears the rest.
python3 - "$PROJECT_ROOT" "$root" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import choices, root_build
repo, root = Path(sys.argv[1]), Path(sys.argv[2])
chosen = choices.defaults(choices.load(repo))
(root / "etc/skel/.zshrc").write_text("source x\n")
for tools, text in ((["fzf"], "fzf --zsh"), (["oh-my-zsh"], "export ZSH=/usr/share/oh-my-zsh"), ([], None)):
    for _ in range(2):
        root_build.configure_choices(root, repo, {**chosen, "tools": tools}, 0)
    rc = (root / "etc/skel/.zshrc").read_text()
    assert rc.startswith("source x\n") and (text is None or text in rc), rc
    assert rc.count("# --- chosen in the installer ---") == (2 if tools else 0), rc
assert not list((root / "etc/skel/.config/tom").glob("*"))
fish = root / "etc/skel/.config/fish/config.fish"
root_build.configure_choices(root, repo, {**chosen, "shell": "fish", "tools": ["zoxide"]}, 0)
text = fish.read_text()
assert "/config/fish/config.fish" in text and "command -q zoxide; and zoxide init fish | source" in text, text
root_build.configure_choices(root, repo, chosen, 0)
assert not fish.exists(), "other shells leave no file of fish"
firefox_files = choices.files(choices.load(repo), {**chosen, "browser": "firefox"})
assert not any("firefox" in name and name.endswith(("policies.json", "autoconfig.js", "firefox.cfg"))
               for name in firefox_files), "no unverified Firefox window policy is generated"
assert "firefox" in (root / "etc/xdg/mimeapps.list").read_text()
assert not any("flags.conf" in name for name in firefox_files), "no browser flags config is generated"
table = choices.load(repo)
keyboard = "etc/skel/.config/tom/keyboard.conf"
numbered = choices.check(table, {"workspace": "numbers"}, "aarch64")
assert choices.files(table, numbered)[keyboard] == "workspace-mode = numbers\n", \
    "numbered workspaces persist in keyboard.conf"
both = choices.check(table, {"workspace": "numbers", "super_position": "win"}, "aarch64")
assert choices.files(table, both)[keyboard] == "super-position = win\nworkspace-mode = numbers\n", \
    "workspace mode keeps the Super position line"
assert choices.files(table, choices.check(table, {}, "aarch64"))[keyboard] is None, \
    "default letters and Super position write no keyboard.conf"
root_build.configure_choices(root, repo, both, 0)
assert (root / keyboard).read_text() == "super-position = win\nworkspace-mode = numbers\n"
(root / keyboard).write_text("super-position = win\nlayout = de\n")
root_build.configure_choices(root, repo, numbered, 0)
assert (root / keyboard).read_text() == "super-position = win\nlayout = de\nworkspace-mode = numbers\n", \
    "writing workspace mode keeps an existing Super position line"
PY
pass "only the chosen apps are installed, and they are the defaults of the new system"

for bad in "--base-tar=$TMP/arch.tar.gz --packages-mode=fixture" --fixture; do
  read -ra options <<<"$bad"
  if out=$("$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/bad" --mirror "$TMP/mirror" --platform aarch64 \
    --user tom "${options[@]}" --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --detect-hardware 2>&1); then
    fail "hardware detection needs real packages (${options[*]})"
  fi
  assert_contains "$out" "--detect-hardware needs" "detection refused with ${options[-1]}"
done

# --- first boot -------------------------------------------------------------------------
stubs="$TMP/stubs"
mkdir -p "$stubs"
cat >"$stubs/pacman" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$TMP/first-boot.log"
case "\$1" in
  -Qq) printf 'bluez\nmesa\n' ;;
  -Q) [[ \${!#} == bluez || \${!#} == mesa ]] ;;
  -Si) [[ \${!#} == known-driver ]] ;;
  -S) [[ ! -e $TMP/offline ]] ;;
  *) exit 9 ;;
esac
SH
chmod +x "$stubs/pacman"
request() {
  : >"$TMP/first-boot.log"
  env PATH="$stubs:$PROJECT_ROOT/bin:$PATH" TOM_PKG_BACKEND=pacman TOM_PKG_PENDING_FILE="$TMP/pending" \
    bash -c 'set -e; source "$1/lib/tom/common.sh"; source "$1/lib/tom/hw.sh"; shift; tom_hw_pkg_add "$@"' \
    _ "$PROJECT_ROOT" "$@" 2>&1
}
out=$(request mesa rare-driver) || fail "a package that no repository has must not fail the step: $out"
assert_contains "$out" "rare-driver is in no repository" "unavailable hardware package reported"
assert_eq "$(cat "$TMP/pending")" "rare-driver" "unavailable hardware package noted"
assert_not_contains "$(cat "$TMP/first-boot.log")" "-S --needed" "nothing to install"
request known-driver >/dev/null || fail "an available package must be installed"
assert_contains "$(cat "$TMP/first-boot.log")" "-S --needed --noconfirm known-driver" "available package installed"
touch "$TMP/offline"
if request known-driver >/dev/null; then fail "a failed download must be tried again"; fi
gpu="$TMP/gpu"
mkdir -p "$gpu/sys/bus/pci/devices/0000:01:00.0" "$gpu/target"
for entry in vendor:0x10de device:0x2684 class:0x030000; do
  printf '%s\n' "${entry#*:}" >"$gpu/sys/bus/pci/devices/0000:01:00.0/${entry%%:*}"
done
: >"$TMP/pending"
out=$(env PATH="$stubs:$PROJECT_ROOT/bin:$PATH" TOM_PKG_BACKEND=pacman TOM_PKG_PENDING_FILE="$TMP/pending" \
  TOM_SYS_ROOT="$gpu/sys" TOM_TARGET_ROOT="$gpu/target" bash "$PROJECT_ROOT/install/hardware/nvidia.sh" 2>&1) ||
  fail "a missing NVIDIA driver must not fail the step: $out"
assert_contains "$out" "keeping nouveau" "missing NVIDIA driver reported"
assert_eq "$(cat "$TMP/pending")" "linux-tom-nvidia-open" "NVIDIA driver noted"
assert_eq "$(find "$gpu/target" -type f)" "" "no initramfs asks for a missing module"
cat >"$stubs/systemctl" <<SH
#!/bin/bash
printf 'systemctl %s\n' "\$*" >>"$TMP/first-boot.log"
exit 1
SH
chmod +x "$stubs/systemctl"
out=$(env -u TOM_TARGET_ROOT -u TOM_IMAGE_ROOT PATH="$stubs:$PATH" bash -c \
  'set -e; source "$1/lib/tom/common.sh"; source "$1/lib/tom/hw.sh"; tom_hw_service_enable tom-no-such.service' \
  _ "$PROJECT_ROOT" 2>&1) || fail "a missing optional service must not fail the step"
assert_contains "$out" "Not enabling tom-no-such.service: it is not installed" "missing service reported"
pass "the first boot reports missing hardware packages and services instead of failing forever"

# The whole first boot on the installed root, on a machine with nothing special.
root="$TMP/installed"
mkdir -p "$root/proc" "$root/sys/bus/pci/devices" "$TMP/boot-stubs"
printf '#!/bin/bash\nexit 0\n' >"$TMP/boot-stubs/mkinitcpio"
chmod +x "$TMP/boot-stubs/mkinitcpio"
printf 'MemTotal: 8000000 kB\n' >"$root/proc/meminfo"
out=$(env -i PATH="$TMP/boot-stubs:$PROJECT_ROOT/bin:$PATH" HOME="$TMP" LC_ALL=C TOM_ROOT="$root" TOM_TARGET_ROOT="$root" \
  TOM_IMAGE_ROOT="$root" TOM_PROC_ROOT="$root/proc" TOM_SYS_ROOT="$root/sys" TOM_PKG_BACKEND=mock \
  "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || fail "first boot failed: $out"
assert_contains "$out" "no repository has them: broadcom-wl-dkms" "pending hardware packages reported"
assert_contains "$out" "Deferred hardware setup is complete" "first boot completes"
[[ ! -e $root/var/lib/tom/image/deferred-steps ]] || fail "first boot must empty the queue"
pass "first boot of an installed root completes and names what is still missing"

printf '\nS0 package set checks passed.\n'
