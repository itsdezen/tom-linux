#!/bin/bash
# S0 (module catalog) — shipped optional module inventory, manifest schema,
# dependency/capability/conflict/profile integrity, offline package closure
# against architecture/platform restrictions, generated module catalog data,
# module engine materialization and no ghost apps. Hermetic: reads repository
# files and temp state only; no network, no real pacman/systemctl.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for f in modules/README.md modules/schema/module.schema.json \
  install/tom-modules.packages install/tom-modules-x86_64.packages \
  install/tom-modules-aarch64.packages catalog/modules.json \
  testbed/lib/package-closure.py lib/tom/repo_catalog.py; do
  assert_file "$PROJECT_ROOT/$f"
done
pass "module README, lists, schema and generated data are present"

# --- schema and inventory -----------------------------------------------------
module_count=0
for manifest in "$PROJECT_ROOT"/modules/*/module.json; do
  module_count=$((module_count + 1))
  jq -e . "$manifest" >/dev/null || fail "invalid JSON: ${manifest#"$PROJECT_ROOT"/}"
  errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/modules/schema/module.schema.json" \
    -f "$PROJECT_ROOT/lib/tom/validate.jq" "$manifest")
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" >&2
    fail "module manifest does not match schema: ${manifest#"$PROJECT_ROOT"/}"
  fi
done
pass "$module_count optional module manifests validate against module.schema.json"

python3 - "$PROJECT_ROOT" <<'PY'
import json
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
expected = {
    "dev": "development",
    "containers": "system",
    "containers-podman": "system",
    "gaming": "gaming",
    "office": "work",
    "media": "multimedia",
    "printing": "system",
    "input-methods": "language",
    "vietnamese-telex": "language",
    "cjk-fonts": "language",
    "screen-recording": "multimedia",
    "text-recognition": "accessibility",
    "dictation": "accessibility",
    "ai-agents": "development",
    "webapps": "network",
    "vm": "system",
    "themes": "desktop",
    "plugins": "desktop",
}
manifests = {}
for path in sorted((root / "modules").glob("*/module.json")):
    data = json.loads(path.read_text())
    assert data["id"] == path.parent.name, path
    manifests[data["id"]] = data
assert set(manifests) == set(expected), (set(manifests), set(expected))
package_re = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
size_re = re.compile(r"^~?[0-9]+(\.[0-9]+)? ?(KB|MB|GB)$")
names = set()
for module_id, data in manifests.items():
    assert data.get("category") == expected[module_id], (module_id, data.get("category"))
    assert data.get("description") and len(data["description"]) >= 20, module_id
    assert data.get("size") and size_re.match(data["size"]), (module_id, data.get("size"))
    assert data["name"] not in names, f"duplicate module name: {data['name']}"
    names.add(data["name"])
    packages = data.get("packages") or []
    assert packages, f"module {module_id} has no packages"
    assert len(packages) == len(set(packages)), f"module {module_id} has duplicate packages"
    for package in packages:
        assert package_re.match(package), (module_id, package)
    assert isinstance(data.get("offline", True), bool), module_id
    assert isinstance(data.get("recommended", False), bool), module_id
    for fragment in data.get("fragments") or []:
        assert fragment.startswith("fragments/"), (module_id, fragment)
        target = root / "modules" / module_id / fragment
        assert target.is_file(), f"missing fragment: {target}"
        assert not fragment.endswith(".desktop"), f"module fragment must not be a desktop entry: {fragment}"
    for hook in data.get("hooks") or []:
        assert hook.get("event") in ("install", "remove", "updated", "first-login"), (module_id, hook)
        assert hook.get("script", "").startswith("hooks/"), (module_id, hook)
        target = root / "modules" / module_id / hook["script"]
        assert target.is_file(), f"missing hook script: {target}"
    services = data.get("services") or {}
    for action in ("enable", "disable"):
        for service in services.get(action) or []:
            assert re.match(r"^[A-Za-z0-9@._+-]+\.(service|socket|timer|target)$", service), (module_id, service)
    for field in ("requires", "conflicts", "provides"):
        value = data.get(field) or []
        assert len(value) == len(set(value)), (module_id, field)
        for item in value:
            assert re.match(r"^[a-z0-9][a-z0-9.-]*$", item), (module_id, field, item)
    assert module_id not in (data.get("conflicts") or []), f"module {module_id} conflicts with itself"

# Roadmap categories are all covered by at least one module.
roadmap = {
    "development": ["dev", "ai-agents"],
    "containers": ["containers", "containers-podman"],
    "gaming": ["gaming"],
    "office": ["office"],
    "media": ["media"],
    "printing": ["printing"],
    "input-methods": ["input-methods", "vietnamese-telex"],
    "ai-agents": ["ai-agents"],
    "dictation": ["dictation"],
    "webapps": ["webapps"],
    "vm": ["vm"],
    "themes": ["themes"],
    "plugins": ["plugins"],
}
for category, members in roadmap.items():
    assert all(member in manifests for member in members), f"roadmap category not covered: {category}"

provides = {}
for module_id, data in manifests.items():
    for cap in data.get("provides") or []:
        provides.setdefault(cap, []).append(module_id)
for module_id, data in manifests.items():
    for requirement in data.get("requires") or []:
        assert requirement in manifests or requirement in provides, (
            f"module {module_id} requires unknown module/capability {requirement}"
        )
    for conflict in data.get("conflicts") or []:
        assert conflict in manifests or conflict in provides, (
            f"module {module_id} conflicts with unknown module/capability {conflict}"
        )

# Representative real features and dependency/conflict relationships.
assert manifests["gaming"]["architectures"] == ["x86_64"]
assert "media.codecs" in manifests["gaming"]["requires"]
assert "media.codecs" in manifests["media"]["provides"]
assert "media.playback" in manifests["media"]["provides"]
assert "media.codecs" in manifests["dictation"]["requires"]
assert manifests["containers"]["provides"] == ["containers.engine"]
assert manifests["containers"]["conflicts"] == ["containers-podman"]
assert manifests["containers-podman"]["conflicts"] == ["containers"]
assert manifests["containers"]["services"]["enable"] == ["docker.service"]
assert manifests["containers-podman"]["offline"] is False
assert manifests["printing"]["services"]["enable"] == ["cups.service"]
assert manifests["vm"]["services"]["enable"] == ["libvirtd.service"]
assert manifests["ai-agents"]["services"]["enable"] == ["ollama.service"]
assert manifests["vietnamese-telex"]["packages"] == ["fcitx5", "fcitx5-unikey"]
full = json.loads((root / "install/profiles/full.json").read_text())
assert full["exclude"] == ["vietnamese-telex"], "Vietnamese typing has to be chosen"
assert manifests["input-methods"]["fragments"] == ["fragments/env.d/50-input-methods.conf"]
# Availability decisions from M6d-pack: only packages present in the Arch ARM
# offline repositories stay in offline modules and carriers.
assert manifests["dev"]["packages"] == ["base-devel", "clang", "llvm", "gdb", "python-pip", "nodejs", "npm", "shfmt", "tmux"]
assert manifests["themes"]["packages"] == ["kvantum", "nwg-look", "papirus-icon-theme"]
assert manifests["vm"]["packages"] == ["qemu-desktop", "libvirt", "virt-manager", "virt-viewer", "dnsmasq", "dmidecode", "swtpm", "openbsd-netcat"]
for online in ("ai-agents", "dictation", "plugins", "containers-podman"):
    assert manifests[online]["offline"] is False, online
for offline in ("cjk-fonts", "screen-recording", "text-recognition", "dev", "themes", "vm", "containers", "input-methods", "media", "office", "printing", "webapps"):
    assert manifests[offline].get("offline", True) is True, offline

# The only offline full-selection conflict is kept out of Full.
assert manifests["containers-podman"]["offline"] is False
for module_id, data in manifests.items():
    if data.get("offline", True) is False:
        continue
    for conflict in data.get("conflicts") or []:
        other = manifests.get(conflict)
        assert other is None or other.get("offline", True) is False, (
            f"offline modules {module_id} and {conflict} would conflict in Full"
        )
print(f"ok - {len(manifests)} module manifests cover inventory, capabilities and conflicts")
PY
pass "module inventory covers roadmap categories with real capabilities and conflicts"

# Hooks and fragments are real files, and hooks parse as bash.
desktop_files=$(find "$PROJECT_ROOT/modules" -name '*.desktop' -print -quit)
[[ -z $desktop_files ]] || fail "modules must not ship desktop files or ghost apps"
for hook in "$PROJECT_ROOT"/modules/*/hooks/*.sh; do
  [[ -f $hook ]] || continue
  bash -n "$hook" || fail "invalid hook script syntax: ${hook#"$PROJECT_ROOT"/}"
done
pass "module fragments/hooks exist, hooks parse, and no ghost desktop files exist"

# --- package closure and architecture stamps ---------------------------------
out=$(python3 "$PROJECT_ROOT/testbed/lib/package-closure.py" "$PROJECT_ROOT")
assert_contains "$out" "$module_count offline module manifests" "closure module count"
python3 - "$PROJECT_ROOT" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("package_closure", root / "testbed/lib/package-closure.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
checker = mod.Checker(root)
checker.load_lists()
x86 = checker.universe("x86")
arm = checker.universe("aarch64")
apple = checker.universe("aarch64-apple")
import json
manifests = {p.parent.name: json.loads(p.read_text()) for p in (root / "modules").glob("*/module.json")}
assert manifests["webapps"]["packages"] == ["webapp-manager"]
assert manifests["webapps"]["description"].startswith("Web App Manager with Firefox")
for package in ("docker", "shellcheck", "libreoffice-fresh", "fcitx5", "qemu-desktop",
                "papirus-icon-theme", "shfmt", "swtpm", "firefox", "fzf", "fastfetch",
                "webapp-manager"):
    assert package in x86 and package in arm and package in apple, package
for package in ("steam", "lutris", "mangohud", "gamescope"):
    assert package in x86, package
    assert package not in arm and package not in apple, (package, "leaked")
for package in ("podman", "ollama", "llama-cpp", "aider-chat", "whisper-cpp",
                "nerd-dictation-git", "voxtype-bin", "wtype", "ydotool", "sox", "portaudio",
                "hyprland-plugin-hyprbars", "bibata-cursor-theme", "colloid-gtk-theme",
                "colloid-icon-theme", "edk2-ovmf", "edk2-riscv64", "seabios",
                "bridge-utils", "qemu-full"):
    assert package not in x86 and package not in arm and package not in apple, package
print("ok - module packages resolve on their allowed architectures and stay out elsewhere")
PY
pass "offline module packages close against the carrier lists per architecture"

# --- installer profiles -------------------------------------------------------
out=$("$PROJECT_ROOT/bin/tom-installer-profile" --check)
assert_contains "$out" "ok - 3 installer profiles, $module_count modules" "profile check with shipped modules"

out=$("$PROJECT_ROOT/bin/tom-installer-profile" --resolve full --platform x86 --arch x86_64)
python3 - "$out" "$PROJECT_ROOT" <<'PY'
import json
import sys
from pathlib import Path
resolved = json.loads(sys.argv[1])
root = Path(sys.argv[2])
manifests = {
    p.parent.name: json.loads(p.read_text())
    for p in (root / "modules").glob("*/module.json")
}
offline_standard = sorted(
    mid for mid, m in manifests.items()
    if m.get("offline", True) and not m.get("hidden", False) and mid != "vietnamese-telex"
)
assert resolved["modules"] == offline_standard, (resolved["modules"], offline_standard)
assert "containers-podman" not in resolved["modules"]
assert "gaming" in resolved["modules"]
expected_pkgs = sorted({
    pkg for mid in resolved["modules"] for pkg in manifests[mid].get("packages", [])
})
assert resolved["module_packages"] == expected_pkgs
assert "steam" in expected_pkgs and "docker" in expected_pkgs
print("ok - Full profile on x86 resolves every standard offline module and package")
PY

out=$("$PROJECT_ROOT/bin/tom-installer-profile" --resolve full --platform aarch64 --arch aarch64)
python3 - "$out" <<'PY'
import json
import sys
resolved = json.loads(sys.argv[1])
assert "gaming" not in resolved["modules"]
assert "media" in resolved["modules"]
assert "steam" not in resolved["module_packages"]
assert "qemu-desktop" in resolved["module_packages"]
assert "qemu-full" not in resolved["module_packages"]
print("ok - Full profile on aarch64 excludes x86_64-only gaming but keeps dependencies")
PY

out=$("$PROJECT_ROOT/bin/tom-installer-profile" --resolve custom --module gaming \
  --platform x86 --arch x86_64)
python3 - "$out" <<'PY'
import json
import sys
resolved = json.loads(sys.argv[1])
assert resolved["modules"] == ["gaming", "media"], resolved["modules"]
assert "ffmpeg" in resolved["module_packages"] and "steam" in resolved["module_packages"]
print("ok - Custom gaming selection pulls its media.codecs provider")
PY

if out=$("$PROJECT_ROOT/bin/tom-installer-profile" --resolve custom --module gaming \
  --platform aarch64 --arch aarch64 2>&1); then
  fail "gaming must be rejected on aarch64"
fi
assert_contains "$out" "not available for this platform" "gaming architecture restriction error"

if out=$("$PROJECT_ROOT/bin/tom-installer-profile" --resolve custom --module containers-podman 2>&1); then
  fail "online-only container alternative must be rejected by offline profiles"
fi
assert_contains "$out" "not available offline" "online-only module profile error"

mkdir -p "$TMP/conflict/modules"
cp -R "$PROJECT_ROOT/modules/containers" "$PROJECT_ROOT/modules/containers-podman" "$TMP/conflict/modules/"
jq '.offline = true' "$PROJECT_ROOT/modules/containers-podman/module.json" \
  >"$TMP/conflict/modules/containers-podman/module.json"
if out=$(TOM_MODULES_DIR="$TMP/conflict/modules" "$PROJECT_ROOT/bin/tom-installer-profile" \
  --resolve custom --module containers --module containers-podman 2>&1); then
  fail "shipped Docker/Podman conflict must fail when both are offline"
fi
assert_contains "$out" "conflicts with" "shipped conflict error"
pass "installer profiles resolve modules, capabilities, conflicts and architecture filters"

# --- generated catalog data ---------------------------------------------------
out=$("$PROJECT_ROOT/bin/tom-repo-catalog-index" --manifests-only \
  --out "$PROJECT_ROOT/catalog" --check)
assert_contains "$out" "ok - catalog/modules.json" "shipped module catalog check"
python3 - "$PROJECT_ROOT" <<'PY'
import json
import sys
from pathlib import Path
root = Path(sys.argv[1])
catalog = json.loads((root / "catalog/modules.json").read_text())
index = json.loads((root / "catalog/index.json").read_text())
assert catalog["version"] == 1
assert index == {"version": 1, "apps": []}, "no signed repo means no shipped app entries"
mods = {m["id"]: m for m in catalog["modules"]}
manifests = {
    p.parent.name: json.loads(p.read_text())
    for p in (root / "modules").glob("*/module.json")
}
assert set(mods) == set(manifests)
for module_id, entry in mods.items():
    assert entry["apps"] == [], (module_id, entry["apps"])
    assert entry["offline"] == manifests[module_id].get("offline", True)
    assert isinstance(entry["package_availability"], list)
    assert entry["packages"] == manifests[module_id]["packages"]
assert mods["gaming"]["architectures"] == ["x86_64"]
assert {p["package"]: p["architectures"] for p in mods["gaming"]["package_availability"]}["steam"] == ["x86_64"]
assert all(p["architectures"] == [] for p in mods["containers-podman"]["package_availability"])
for online in ("ai-agents", "dictation", "plugins"):
    assert mods[online]["offline"] is False and all(p["architectures"] == [] for p in mods[online]["package_availability"]), online
for offline in ("cjk-fonts", "screen-recording", "text-recognition", "dev", "themes", "vm"):
    assert mods[offline]["offline"] is True and all(p["architectures"] == ["aarch64", "x86_64"] for p in mods[offline]["package_availability"]), offline
assert {p["package"] for p in mods["vm"]["package_availability"]} >= {"qemu-desktop", "swtpm"}
assert not ({p["package"] for p in mods["vm"]["package_availability"]} & {"qemu-full", "edk2-ovmf", "bridge-utils"})
print("ok - generated module catalog matches manifests, availability and empty app index")
PY
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/modules.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$PROJECT_ROOT/catalog/modules.json")
[[ -z $errors ]] || fail "catalog/modules.json does not match modules schema: $errors"
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/catalog.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$PROJECT_ROOT/catalog/index.json")
[[ -z $errors ]] || fail "catalog/index.json does not match catalog schema: $errors"
pass "generated module catalog data is schema-valid and matches shipped manifests"

# --- module engine and user modules list integration --------------------------
mkdir -p "$TMP/engine/state" "$TMP/engine/root"
engine_env=(
  "TOM_MODULES_DIR=$PROJECT_ROOT/modules"
  "TOM_STATE_DIR=$TMP/engine/state"
  "TOM_STATE_FILE=$TMP/engine/state/modules.json"
  "TOM_TARGET_ROOT=$TMP/engine/root"
  "TOM_PACKAGE_BACKEND=mock"
  "TOM_SERVICE_BACKEND=mock"
)
out=$(env "${engine_env[@]}" "$PROJECT_ROOT/bin/tom" module list)
assert_contains "$out" "dev" "module engine lists dev"
assert_contains "$out" "containers-podman" "module engine lists online alternative"
for manifest in "$PROJECT_ROOT"/modules/*/module.json; do
  id=$(jq -r .id "$manifest")
  env "${engine_env[@]}" "$PROJECT_ROOT/bin/tom" module plan "$id" >/dev/null ||
    fail "module engine plan failed for shipped module: $id"
done
env "${engine_env[@]}" "$PROJECT_ROOT/bin/tom" module add containers >/dev/null
assert_contains "$(cat "$TMP/engine/state/modules.json")" '"containers"' "engine state records added module"
[[ -L $TMP/engine/root/etc/tom/fragments/containers/docker/daemon.json ]] ||
  fail "engine materializes shipped containers fragment"
assert_contains "$(cat "$TMP/engine/state/mock-services.txt")" "docker.service" "engine enables shipped service"
env "${engine_env[@]}" "$PROJECT_ROOT/bin/tom" module remove containers >/dev/null
[[ ! -e $TMP/engine/root/etc/tom/fragments/containers/docker/daemon.json ]] ||
  fail "engine removes shipped containers fragment"
[[ $(jq -c .modules "$TMP/engine/state/modules.json") == "[]" ]] ||
  fail "engine clears module selection after removal"
pass "shipped modules plan, add and remove through the real module engine"

mkdir -p "$TMP/bin" "$TMP/home" "$TMP/state" "$TMP/root"
cat >"$TMP/bin/uname" <<'SH'
#!/bin/bash
if [[ ${1:-} == -m ]]; then
  printf '%s\n' "${TOM_TEST_UNAME:-x86_64}"
  exit 0
fi
exec /usr/bin/uname "$@"
SH
chmod +x "$TMP/bin/uname"
modules_env=(
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME
  "HOME=$TMP/home"
  "PATH=$TMP/bin:$PATH"
  "TOM_TARGET_ROOT=$TMP/root"
  "TOM_STATE_DIR=$TMP/state"
  "TOM_MODULES_DIR=$PROJECT_ROOT/modules"
  "TOM_CATALOG_FILE=$PROJECT_ROOT/catalog/index.json"
  "TOM_PACKAGE_BACKEND=none"
  "TOM_SERVICE_BACKEND=mock"
)
out=$("${modules_env[@]}" "$PROJECT_ROOT/bin/tom" modules list --json)
[[ $(jq '.modules | length' <<<"$out") == "$module_count" ]] ||
  fail "tom modules list does not read every shipped module"
[[ $(jq -r '.modules[] | select(.id == "gaming") | .offline' <<<"$out") == "true" ]] ||
  fail "x86_64 host sees gaming as offline-available"
out=$(TOM_TEST_UNAME=aarch64 "${modules_env[@]}" "$PROJECT_ROOT/bin/tom" modules list --json)
[[ $(jq -r '.modules[] | select(.id == "gaming") | .offline' <<<"$out") == "false" ]] ||
  fail "aarch64 host does not see x86_64-only gaming as offline-available"
[[ $(jq -r '.modules[] | select(.id == "containers-podman") | .offline' <<<"$out") == "false" ]] ||
  fail "online-only module is not marked offline-available"
pass "tom modules list reads shipped modules and availability metadata"

printf '\nS0 module catalog checks passed.\n'
