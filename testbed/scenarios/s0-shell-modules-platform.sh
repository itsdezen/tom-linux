#!/bin/bash
# S0 (shell modules platform) — platform-aware Modules/App catalog UI: generated
# catalog/modules.json metadata, fixture host architecture/platform cases,
# compatibility states and localized reasons in CatalogModel, the read-only
# platform detector seam, i18n keys and (with PySide6) the
# Install Software window against Quickshell stubs.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in \
  shell/models/CatalogModel.js shell/services/Catalog.qml shell/catalog/AppList.qml shell/catalog/AppPage.qml \
  shell/i18n/en.json shell/i18n/vi.json shell/tests/modules_platform.py \
  catalog/modules.json; do
  assert_file "$PROJECT_ROOT/$file"
done
hash_before=$(sha256sum catalog/modules.json | cut -d' ' -f1)
pass "platform-aware module files and generated metadata are present"

# --- catalogs and new i18n keys ------------------------------------------------
for locale in en vi; do
  python3 -m json.tool "shell/i18n/$locale.json" >/dev/null || fail "shell/i18n/$locale.json is not JSON"
  errors=$(jq -r --slurpfile schema "i18n/schema/catalog.schema.json" \
    -f lib/tom/validate.jq "shell/i18n/$locale.json")
  [[ -z $errors ]] || fail "shell/i18n/$locale.json does not match the catalog schema: $errors"
done
python3 shell/i18n/shell-i18n.py validate >"$TMP/validate"
assert_contains "$(cat "$TMP/validate")" "ok - shell catalogs validate (en, vi;" "catalog validation"
python3 shell/i18n/shell-i18n.py missing --locale vi >"$TMP/missing" || fail "Vietnamese shell catalog has missing keys"
[[ ! -s $TMP/missing ]] || fail "Vietnamese shell catalog is missing: $(cat "$TMP/missing")"
for key in shell.catalog.state_unavailable shell.catalog.incompatible_arch shell.catalog.incompatible_platform; do
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/en.json)" string "$key English"
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/vi.json)" string "$key Vietnamese"
  grep -qF "\"$key\"" shell/models/CatalogModel.js || fail "CatalogModel does not use $key"
done
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.catalog.state_unavailable --locale vi)" "Không khả dụng" \
  "Vietnamese unavailable badge"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.catalog.incompatible_arch --locale vi architectures=x86_64 arch=aarch64)" \
  "Cần x86_64; máy này là aarch64." "Vietnamese architecture reason"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.catalog.incompatible_platform --locale vi platforms=x86 platform=aarch64)" \
  "Chỉ dành cho x86; máy này là aarch64." "Vietnamese platform reason"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.catalog.incompatible_arch architectures=x86_64 arch=aarch64)" \
  "Needs x86_64; this computer is aarch64." "English architecture reason"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.catalog.incompatible_platform platforms=x86 platform=aarch64)" \
  "Only for x86; this computer is aarch64." "English platform reason"
pass "catalog keys validate and translate for English and Vietnamese"

# --- shipped catalog/modules.json covers the shipped manifests and M5b shape --
manifest_ids=$(for file in modules/*/module.json; do jq -r .id "$file"; done | sort | tr '\n' ',' | sed 's/,$//')
catalog_ids=$(jq -r '.modules | map(.id) | sort | join(",")' catalog/modules.json)
assert_eq "$catalog_ids" "$manifest_ids" "catalog/modules.json covers every shipped module"
assert_eq "$(jq -c '.modules[] | select(.id == "gaming") | [.architectures, .platforms]' catalog/modules.json)" \
  '[["x86_64"],null]' "gaming keeps its x86_64 restriction"
bad_restrictions=$(jq -r '
  [.modules[] | select((((.architectures // []) - ["x86_64","aarch64"]) | length) > 0 or (((.platforms // []) - ["x86","aarch64","aarch64-apple","aarch64-qualcomm","aarch64-n1x","aarch64-gb10"]) | length) > 0) | .id] | join(",")' catalog/modules.json)
assert_eq "$bad_restrictions" "" "metadata restrictions use only known architectures/platforms"
pass "generated metadata matches the shipped manifests and restriction vocabulary"

# --- host platform detector fixture seam --------------------------------------
fixture_platform() { # <label> <platform> <uname -m answer>
  local label=$1 platform=$2 machine=$3 dir="$TMP/host-$1" bin="$TMP/host-bin-$1" out
  mkdir -p "$dir/var/lib/tom/image" "$bin"
  chmod 0755 "$dir" "$dir/var" "$dir/var/lib" "$dir/var/lib/tom" "$dir/var/lib/tom/image"
  printf 'format=1\nplatform=%s\n' "$platform" >"$dir/var/lib/tom/image/target"
  chmod 0644 "$dir/var/lib/tom/image/target"
  printf '#!/bin/bash\necho %s\n' "$machine" >"$bin/uname"
  chmod 0755 "$bin/uname"
  out=$(env -u TOM_PROC_ROOT -u TOM_SYS_ROOT -u TOM_IMAGE_ROOT -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    PATH="$bin:$PATH" TOM_IMAGE_ROOT="$dir" "$PROJECT_ROOT/bin/tom-hw-platform") ||
    fail "platform detector fixture $label failed"
  assert_eq "$out" "$platform" "platform detector fixture $label"
}
fixture_platform x86 x86 x86_64
fixture_platform aarch64 aarch64 aarch64
fixture_platform apple aarch64-apple aarch64
fixture_platform qualcomm aarch64-qualcomm aarch64
fixture_platform n1x aarch64-n1x aarch64
fixture_platform gb10 aarch64-gb10 aarch64
pass "read-only platform detector seam reports all six fixture platforms"

# --- real module listing fixture for the Node model tests ---------------------
SHIPPED="$TMP/shipped"
mkdir -p "$SHIPPED/home" "$SHIPPED/state" "$SHIPPED/root/usr/share/applications" "$SHIPPED/bin"
printf '%s\n' '{"version":2,"modules":[],"packages":[],"fragments":[],"services":{"enabled":[],"disabled":[]}}' >"$SHIPPED/state/modules.json"
cat >"$SHIPPED/bin/pacman" <<'EOL'
#!/bin/bash
if [[ ${1:-} == "-Qq" ]]; then echo base; exit 0; fi
exit 1
EOL
printf '#!/bin/sh\nexit 0\n' >"$SHIPPED/bin/systemctl"
printf '#!/bin/sh\nexit 1\n' >"$SHIPPED/bin/pkexec"
printf '#!/bin/bash\necho x86_64\n' >"$SHIPPED/bin/uname"
chmod +x "$SHIPPED/bin/pacman" "$SHIPPED/bin/systemctl" "$SHIPPED/bin/pkexec" "$SHIPPED/bin/uname"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_PKG_BACKEND -u TOM_PACKAGE_BACKEND -u TOM_SERVICE_BACKEND \
  -u TOM_STATE_FILE -u TOM_PROC_ROOT -u TOM_SYS_ROOT -u TOM_IMAGE_ROOT \
  HOME="$SHIPPED/home" PATH="$SHIPPED/bin:$PATH" TOM_TARGET_ROOT="$SHIPPED/root" \
  TOM_STATE_DIR="$SHIPPED/state" TOM_MODULES_DIR="$PROJECT_ROOT/modules" \
  TOM_CATALOG_FILE="$PROJECT_ROOT/catalog/index.json" \
  "$PROJECT_ROOT/bin/tom" modules list --json >"$SHIPPED/list.json" ||
  fail "tom modules list --json with fixture environment"
assert_eq "$(jq -r '.modules | length' "$SHIPPED/list.json")" "$(find modules -name module.json | wc -l | tr -d ' ')" \
  "the fixture listing reads every shipped module"
assert_eq "$(jq -c '[.obstacle, .problem]' "$SHIPPED/list.json")" '[null,null]' "the fixture environment has no obstacle"
pass "a real engine listing is available for the shell model tests"

# --- Node model tests ----------------------------------------------------------
command -v node >/dev/null || { skip "shell modules platform models" "node not found"; exit 0; }
PROJECT_ROOT="$PROJECT_ROOT" SHIPPED_LIST="$SHIPPED/list.json" node <<'EOL' || fail "shell modules platform models"
const assert = require("assert/strict")
const fs = require("fs")
const root = process.env.PROJECT_ROOT
const model = name => require(`${root}/shell/models/${name}.js`)
const Catalog = model("CatalogModel"), Search = model("SearchModel"), App = model("AppModel"), I18n = model("I18nModel")
const strings = I18n.merge(
  fs.readFileSync(`${root}/i18n/en.json`, "utf8"), fs.readFileSync(`${root}/i18n/vi.json`, "utf8"),
  fs.readFileSync(`${root}/shell/i18n/en.json`, "utf8"), fs.readFileSync(`${root}/shell/i18n/vi.json`, "utf8"))
const t = (key, values, fallback) => I18n.translate(strings, key, values, fallback)

// --- metadata parsing ----------------------------------------------------------
const metaText = fs.readFileSync(`${root}/catalog/modules.json`, "utf8")
const meta = Catalog.parseMetadata(metaText)
const shippedIds = fs.readdirSync(`${root}/modules`).filter(id => fs.existsSync(`${root}/modules/${id}/module.json`))
assert.equal(Object.keys(meta).length, shippedIds.length, "all shipped modules have metadata")
assert.deepEqual(meta.gaming.architectures, ["x86_64"])
assert.equal(meta.gaming.platforms, undefined)
assert.equal(meta.dev.architectures, undefined)
assert.equal(meta.dev.platforms, undefined)
assert.equal(Catalog.parseMetadata("{broken"), null, "broken metadata is neutral")
assert.equal(Catalog.parseMetadata(""), null)
assert.equal(Catalog.parseMetadata(JSON.stringify({ version: 2, modules: [] })), null, "unsupported version is neutral")
assert.equal(Catalog.parseMetadata(JSON.stringify({ version: 1 })), null, "missing modules array is neutral")
assert.equal(Catalog.parseMetadata(JSON.stringify({ version: 1, modules: {} })), null)
assert.deepEqual(Object.keys(Catalog.parseMetadata(JSON.stringify({
  version: 1, modules: [{ id: "x", platforms: ["x86"] }, { id: 3 }, {}, null]
}))), ["x"], "invalid metadata entries are ignored")
assert.deepEqual(Object.keys(Catalog.metadataMap(null)), [])
assert.deepEqual(Object.keys(Catalog.metadataMap('{"version":1,"modules":[{"id":"a"}]}')), ["a"])

// --- host/platform mapping -----------------------------------------------------
const arches = { x86: "x86_64", aarch64: "aarch64", "aarch64-apple": "aarch64", "aarch64-qualcomm": "aarch64", "aarch64-n1x": "aarch64", "aarch64-gb10": "aarch64" }
for (const [platform, arch] of Object.entries(arches)) {
  assert.deepEqual(Catalog.hostFromPlatform(platform), { platform, arch }, platform)
}
assert.equal(Catalog.hostFromPlatform(""), null)
assert.equal(Catalog.hostFromPlatform("riscv64"), null)
assert.equal(Catalog.hostFromPlatform(null), null)
assert.deepEqual(Catalog.PLATFORM_ARCH, arches)
assert.deepEqual(Catalog.normalizeHost("aarch64-apple"), { platform: "aarch64-apple", arch: "aarch64" })
assert.deepEqual(Catalog.normalizeHost({ platform: "x86" }), { platform: "x86", arch: "x86_64" })
assert.deepEqual(Catalog.normalizeHost({ arch: "arm64" }), { platform: null, arch: "aarch64" })
assert.deepEqual(Catalog.normalizeHost({ arch: "x86_64" }), { platform: "x86", arch: "x86_64" })
assert.equal(Catalog.normalizeHost(null), null)
assert.equal(Catalog.normalizeHost({}), null)

// --- metadata merging and compatibility matrix ---------------------------------
const mod = (id, name, extra) => Object.assign({
  id, name, description: `${name} description`, state: "available", category: "other", selected: false, hidden: false,
  offline: true, size: "~100 MB", packages: [`pkg-${id}`], requires: [], conflicts: [], provides: [],
  services: { enable: [], disable: [] }, files: [], scripts: false, choices: []
}, extra || {})
const listing = {
  version: 1, obstacle: null, problem: null,
  modules: [
    mod("dev", "Development"),
    mod("gaming", "Gaming", { offline: false, size: "~4.5 GB", description: "Games description" }),
    mod("appleOnly", "Apple only"),
    mod("x86OrApple", "X86 or Apple"),
    mod("bothPlatforms", "Both platforms"),
    mod("unrestricted", "Unrestricted"),
    mod("hiddenCore", "Hidden core", { hidden: true, provides: ["desktop.core"] })
  ]
}
const metaDoc = {
  version: 1,
  modules: [
    { id: "gaming", name: "Metadata name must not win", architectures: ["x86_64"], offline: false, apps: ["steam-desktop"] },
    { id: "appleOnly", platforms: ["aarch64-apple"] },
    { id: "x86OrApple", architectures: ["x86_64", "aarch64"], platforms: ["x86", "aarch64-apple"] },
    { id: "bothPlatforms", architectures: ["aarch64"], platforms: ["aarch64-apple", "aarch64-qualcomm"] },
    { id: "unrestricted" },
    { id: "ghost", platforms: ["x86"], name: "Ghost" }
  ]
}
const modsFor = host => Catalog.modules(listing, metaDoc, host)
const item = (mods, id) => Catalog.find(mods, id)
assert.equal(item(modsFor("x86"), "ghost"), null, "metadata never invents a module without a manifest")
const x86 = modsFor("x86")
assert.deepEqual([x86.length, item(x86, "gaming").compatible, item(x86, "gaming").incompatibleKind], [7, true, ""])
assert.equal(item(x86, "gaming").name, "Gaming", "listing fields win over metadata")
assert.equal(item(x86, "gaming").offline, false)
assert.deepEqual(item(x86, "gaming").apps, ["steam-desktop"], "app associations are kept")
assert.equal(item(x86, "appleOnly").compatible, false, "apple-only is unavailable on x86")
assert.equal(item(x86, "appleOnly").incompatibleKind, "platform")
assert.equal(item(x86, "x86OrApple").compatible, true)
assert.equal(item(x86, "unrestricted").compatible, true)
assert.equal(item(x86, "bothPlatforms").compatible, false, "aarch64 architecture excludes x86")
assert.equal(item(x86, "bothPlatforms").incompatibleKind, "architecture")

const arm = modsFor("aarch64")
assert.equal(item(arm, "gaming").compatible, false)
assert.equal(item(arm, "gaming").incompatibleKind, "architecture")
assert.equal(item(arm, "appleOnly").compatible, false)
assert.equal(item(arm, "appleOnly").incompatibleKind, "platform")
assert.equal(item(arm, "x86OrApple").compatible, false, "arch matches but platform excludes")
assert.equal(item(arm, "x86OrApple").incompatibleKind, "platform")
assert.equal(item(arm, "bothPlatforms").compatible, false)
assert.equal(item(arm, "bothPlatforms").incompatibleKind, "platform")
assert.equal(item(arm, "unrestricted").compatible, true)

const apple = modsFor("aarch64-apple")
assert.equal(item(apple, "gaming").compatible, false)
assert.equal(item(apple, "gaming").incompatibleKind, "architecture")
assert.equal(item(apple, "appleOnly").compatible, true)
assert.equal(item(apple, "x86OrApple").compatible, true)
assert.equal(item(apple, "bothPlatforms").compatible, true)
assert.equal(item(apple, "unrestricted").compatible, true)

const qualcomm = modsFor("aarch64-qualcomm")
assert.equal(item(qualcomm, "gaming").compatible, false)
assert.equal(item(qualcomm, "appleOnly").compatible, false)
assert.equal(item(qualcomm, "appleOnly").incompatibleKind, "platform")
assert.equal(item(qualcomm, "x86OrApple").compatible, false)
assert.equal(item(qualcomm, "bothPlatforms").compatible, true)
assert.equal(item(qualcomm, "unrestricted").compatible, true)

for (const host of ["aarch64-n1x", "aarch64-gb10"]) {
  const mods = modsFor(host)
  assert.equal(item(mods, "gaming").compatible, false, host + " gaming")
  assert.equal(item(mods, "appleOnly").compatible, false, host + " appleOnly")
  assert.equal(item(mods, "x86OrApple").compatible, false, host + " x86OrApple")
  assert.equal(item(mods, "bothPlatforms").compatible, false, host + " bothPlatforms")
  assert.equal(item(mods, "bothPlatforms").incompatibleKind, "platform", host + " platform")
  assert.equal(item(mods, "unrestricted").compatible, true, host + " unrestricted")
}

// Neutral defaults: no metadata, no host or unknown host never blocks.
for (const neutral of [null, undefined, "", "unknown", {}]) {
  const mods = modsFor(neutral)
  assert.ok(mods.every(m => m.compatible === true), "neutral host " + JSON.stringify(neutral))
  assert.ok(mods.every(m => Catalog.verb(m) === "add"), "neutral verb " + JSON.stringify(neutral))
}
const noMeta = Catalog.modules(listing, null, "aarch64")
assert.ok(noMeta.every(m => m.compatible === true), "absent metadata is neutral")
assert.deepEqual(Catalog.modules(listing, "{broken", "aarch64").map(m => m.compatible), noMeta.map(m => m.compatible))
assert.equal(Catalog.modules(listing, JSON.stringify(metaDoc), "aarch64").find(m => m.id === "gaming").compatible, false,
  "raw metadata text works too")
assert.equal(Catalog.modules(null, metaDoc, "x86").length, 0)
const own = Catalog.modules({ modules: [mod("own", "Own", { architectures: ["x86_64"] })] }, null, "aarch64")
assert.equal(own[0].compatible, false, "a listing carrying its own restriction is also respected")
const archOnly = Catalog.modules(listing, metaDoc, { arch: "x86_64" })
assert.equal(item(archOnly, "gaming").compatible, true, "known x86_64 arch with inferred platform")
assert.equal(item(archOnly, "bothPlatforms").compatible, false, "architecture restriction still applies")
assert.equal(item(archOnly, "appleOnly").compatible, false, "x86_64 infers the x86 platform for platform-only rules")
assert.equal(item(archOnly, "x86OrApple").compatible, true)
assert.equal(item(Catalog.modules(listing, metaDoc, { arch: "aarch64" }), "appleOnly").compatible, true,
  "an unknown aarch64 platform stays neutral")

// --- localized reasons ---------------------------------------------------------
const reason = (id, host, translator) => Catalog.incompatibleReason(item(modsFor(host), id), translator || null)
assert.equal(reason("gaming", "aarch64"), "Needs x86_64; this computer is aarch64.")
assert.equal(reason("gaming", "aarch64", t), "Cần x86_64; máy này là aarch64.")
assert.equal(reason("appleOnly", "aarch64"), "Only for aarch64-apple; this computer is aarch64.")
assert.equal(reason("appleOnly", "aarch64", t), "Chỉ dành cho aarch64-apple; máy này là aarch64.")
assert.equal(reason("bothPlatforms", "aarch64"),
  "Only for aarch64-apple and aarch64-qualcomm; this computer is aarch64.")
assert.equal(reason("bothPlatforms", "aarch64", t),
  "Chỉ dành cho aarch64-apple và aarch64-qualcomm; máy này là aarch64.")
assert.equal(reason("unrestricted", "aarch64"), "")
assert.equal(reason("unrestricted", "aarch64", t), "")
assert.equal(Catalog.incompatibleReason({ architectures: ["x86_64"] }, null, "aarch64"),
  "Needs x86_64; this computer is aarch64.", "host can be passed directly")
assert.equal(Catalog.incompatibleReason(item(x86, "unrestricted"), null, "aarch64"), "")

// --- badges, verbs and notes ---------------------------------------------------
assert.equal(Catalog.badge(item(arm, "gaming"), false), "Unavailable")
assert.equal(Catalog.badge(item(arm, "gaming"), true), "Unavailable")
assert.equal(Catalog.badge(item(arm, "gaming"), false, t), "Không khả dụng")
assert.equal(Catalog.badge({ ...item(arm, "gaming"), state: "installed" }, false), "Added")
assert.equal(Catalog.badge({ ...item(arm, "gaming"), state: "incomplete" }, false), "Needs repair")
assert.equal(Catalog.badge(item(arm, "dev"), true), "Module")
assert.equal(Catalog.badge(item(arm, "dev"), false), "~100 MB")
assert.equal(Catalog.badge({ kind: "app", id: "ink", state: "available", size: "6 MiB" }, false), "6 MiB")
assert.equal(Catalog.verb(item(arm, "gaming")), "", "incompatible available module has no verb")
assert.equal(Catalog.verb({ ...item(arm, "gaming"), state: "installed", selected: true }), "remove",
  "an already installed module can still be removed")
assert.equal(Catalog.verb({ ...item(arm, "gaming"), state: "incomplete", selected: true }), "remove")
assert.equal(Catalog.verb({ ...item(arm, "gaming"), state: "installed", selected: false }), "")
assert.equal(Catalog.verb(item(arm, "dev")), "add")
assert.equal(Catalog.verb(item(x86, "gaming")), "add")
assert.equal(Catalog.verb({ kind: "app", id: "ink", state: "available" }), "install")
assert.equal(Catalog.moduleNote(item(arm, "gaming"), arm), "Needs x86_64; this computer is aarch64.")
assert.equal(Catalog.moduleNote(item(arm, "gaming"), arm, t), "Cần x86_64; máy này là aarch64.")
assert.equal(Catalog.moduleNote(item(arm, "dev"), arm), "")

// --- listing, places and search ------------------------------------------------
const ids = (mods, place, query) => Catalog.list([], mods, place, query, Search.rank, App.fold).map(m => m.id)
assert.deepEqual(ids(arm, "modules", ""),
  ["dev", "unrestricted", "appleOnly", "bothPlatforms", "gaming", "x86OrApple"],
  "compatible modules first, incompatible still shown, hidden excluded")
assert.ok(!ids(arm, "modules", "").includes("hiddenCore"))
assert.deepEqual(ids(x86, "modules", ""),
  ["dev", "gaming", "unrestricted", "x86OrApple", "appleOnly", "bothPlatforms"],
  "x86 order puts compatible modules first, then unavailable ones")
const found = Catalog.list([], arm, "modules", "gaming", Search.rank, App.fold)
assert.ok(found.some(m => m.id === "gaming" && m.compatible === false), "search keeps the unavailable state")
const places = Catalog.places([], arm, "modules")
assert.equal(places.find(row => row.id === "modules").count, 6, "the Modules count includes visible unavailable modules")

// --- real shipped metadata + engine listing ------------------------------------
const shipped = JSON.parse(fs.readFileSync(process.env.SHIPPED_LIST, "utf8"))
const shippedX86 = Catalog.modules(shipped, meta, "x86")
const shippedArm = Catalog.modules(shipped, meta, "aarch64-apple")
assert.equal(shippedX86.filter(m => !m.hidden).length, shippedIds.length)
assert.deepEqual(shippedX86.filter(m => m.compatible === false).map(m => m.id), [],
  "all shipped modules are compatible on x86")
assert.deepEqual(shippedArm.filter(m => m.compatible === false).map(m => m.id), ["gaming"],
  "only gaming is unavailable on Apple Silicon")
const armGaming = Catalog.find(shippedArm, "gaming")
assert.equal(armGaming.compatible, false)
assert.equal(armGaming.incompatibleKind, "architecture")
assert.equal(Catalog.verb(armGaming), "")
assert.equal(Catalog.verb(Catalog.find(shippedArm, "dev")), "add")
assert.equal(Catalog.badge(armGaming, false), "Unavailable")
assert.equal(Catalog.badge(armGaming, false, t), "Không khả dụng")
assert.equal(Catalog.incompatibleReason(armGaming, null), "Needs x86_64; this computer is aarch64.")
assert.equal(Catalog.incompatibleReason(armGaming, t), "Cần x86_64; máy này là aarch64.")
assert.equal(Catalog.verb(Catalog.find(shippedX86, "gaming")), "add")
assert.equal(Catalog.badge(Catalog.find(shippedX86, "gaming"), false), "~4.5 GB")
EOL
pass "module models parse metadata, filter by fixture host and explain incompatibility"

hash_after=$(sha256sum catalog/modules.json | cut -d' ' -f1)
assert_eq "$hash_after" "$hash_before" "catalog/modules.json stayed read-only"
pass "generated module metadata was only read"

# --- QML runtime against stubs, where PySide6 is available --------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "modules platform against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

Q="$TMP/qml"
mkdir -p "$Q/home" "$Q/bin" "$Q/data/applications" "$Q/modules/gaming" "$Q/modules/dev" \
  "$Q/state" "$Q/catalog" "$Q/root/usr/share/applications" "$Q/image/var/lib/tom/image"
chmod 0755 "$Q" "$Q/image" "$Q/image/var" "$Q/image/var/lib" "$Q/image/var/lib/tom" "$Q/image/var/lib/tom/image"
printf 'format=1\nplatform=aarch64\n' >"$Q/image/var/lib/tom/image/target"
chmod 0644 "$Q/image/var/lib/tom/image/target"
cat >"$Q/modules/gaming/module.json" <<'JSON'
{"id":"gaming","name":"Gaming","description":"Games for x86_64.","category":"gaming","packages":["steam"],"provides":["gaming.stack"],"services":{"enable":[],"disable":[]},"hooks":[]}
JSON
cat >"$Q/modules/dev/module.json" <<'JSON'
{"id":"dev","name":"Development","description":"Editors and tools.","category":"development","packages":["git"],"provides":["development.toolchain"],"services":{"enable":[],"disable":[]},"hooks":[]}
JSON
printf '%s\n' '{"version":2,"modules":[],"packages":[],"fragments":[],"services":{"enabled":[],"disabled":[]}}' >"$Q/state/modules.json"
cp catalog/modules.json "$Q/catalog/modules.json"
printf '%s\n' '{"version":1,"apps":[]}' >"$Q/catalog/index.json"
printf '#!/bin/bash\necho aarch64\n' >"$Q/bin/uname"
cat >"$Q/bin/pacman" <<'EOL'
#!/bin/bash
if [[ ${1:-} == "-Qq" ]]; then echo base; exit 0; fi
exit 1
EOL
printf '#!/bin/sh\nexit 0\n' >"$Q/bin/systemctl"
printf '#!/bin/sh\nexit 1\n' >"$Q/bin/pkexec"
chmod +x "$Q/bin/uname" "$Q/bin/pacman" "$Q/bin/systemctl" "$Q/bin/pkexec"
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT -u TOM_LANG -u TOM_PKG_BACKEND \
  -u TOM_PACKAGE_BACKEND -u TOM_SERVICE_BACKEND -u TOM_STATE_FILE -u TOM_PROC_ROOT -u TOM_SYS_ROOT \
  HOME="$Q/home" XDG_DATA_HOME="$Q/data" XDG_DATA_DIRS="$Q/none" XDG_RUNTIME_DIR="$Q" XDG_SESSION_ID=1 \
  TOM_PATH="$PROJECT_ROOT" PATH="$Q/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  TOM_MODULES_DIR="$Q/modules" TOM_CATALOG_FILE="$Q/catalog/index.json" \
  TOM_STATE_DIR="$Q/state" TOM_TARGET_ROOT="$Q/root" TOM_IMAGE_ROOT="$Q/image" \
  "$PYTHON" shell/tests/modules_platform.py "$PROJECT_ROOT" "$Q" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "modules platform against stubs"

pass "s0-shell-modules-platform"
