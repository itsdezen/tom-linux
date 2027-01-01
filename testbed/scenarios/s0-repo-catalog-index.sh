#!/bin/bash
# S0 (repository catalog metadata) — deterministic catalog index/module data
# generation from local M2e mirror/repository metadata and module manifests.
# Hermetic: fixture packages, temp outputs, gpg stub only; no network, no real
# package manager and no launcher/desktop writes.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

generator="$PROJECT_ROOT/bin/tom-repo-catalog-index"
assert_file "$generator"
[[ -x $generator ]] || fail "tom-repo-catalog-index is executable"
for f in lib/tom/repo_catalog.py catalog/modules.json catalog/schema/modules.schema.json \
  catalog/schema/catalog.schema.json; do
  assert_file "$PROJECT_ROOT/$f"
done
python3 -m json.tool "$PROJECT_ROOT/catalog/modules.json" >/dev/null ||
  fail "catalog/modules.json parses"
python3 -m json.tool "$PROJECT_ROOT/catalog/schema/modules.schema.json" >/dev/null ||
  fail "catalog modules schema parses"
python3 -m json.tool "$PROJECT_ROOT/catalog/schema/catalog.schema.json" >/dev/null ||
  fail "catalog schema parses"
out=$("$PROJECT_ROOT/bin/tom" repo catalog-index --help)
assert_contains "$out" "Generate deterministic catalog metadata" "catalog generator router help"
pass "catalog metadata generator, schemas and shipped empty module data are present"

# The generator is offline: no network modules are referenced in its source.
if grep -Eq '(^|[^A-Za-z_])(socket|urllib|http\.client|requests|ftplib)([^A-Za-z_]|$)' \
  "$PROJECT_ROOT/lib/tom/repo_catalog.py"; then
  fail "catalog generator must not reference network code"
fi
pass "catalog generator is local file inspection only"

cat >"$TMP/spec.json" <<'JSON'
{
  "packages": [
    {
      "name": "firefox",
      "version": "1.0.0",
      "rel": 1,
      "arch": "any",
      "description": "Web browser package",
      "files": {
        "usr/share/applications/firefox.desktop": {"content": "[Desktop Entry]\nType=Application\nName=Firefox Web Browser\nComment=Browse the web\nCategories=Network;WebBrowser;\n", "mode": "0644"},
        "usr/bin/firefox": {"content": "#!/bin/sh\nexit 0\n", "mode": "0755"}
      }
    },
    {
      "name": "demo-app",
      "version": "2.0.0",
      "rel": 1,
      "arch": "any",
      "description": "Demo graphics application",
      "files": {
        "usr/share/applications/demo-app.desktop": {"content": "[Desktop Entry]\nType=Application\nName=Demo App\nComment=Draw things\nName[vi]=Ứng dụng\nCategories=Graphics;\n", "mode": "0644"}
      }
    },
    {
      "name": "hidden-app",
      "version": "1.0.0",
      "rel": 1,
      "arch": "any",
      "description": "Hidden helper entry",
      "files": {
        "usr/share/applications/hidden-app.desktop": "[Desktop Entry]\nType=Application\nName=Hidden Helper\nNoDisplay=true\n"
      }
    },
    {
      "name": "nodekstop",
      "version": "1.0.0",
      "rel": 1,
      "arch": "any",
      "description": "Package without desktop entry",
      "files": {"usr/share/doc/nodekstop/README": "no desktop here\n"}
    },
    {
      "name": "x86-tool",
      "version": "1.0.0",
      "rel": 1,
      "arch": "x86_64",
      "description": "x86-only application package",
      "files": {
        "usr/share/applications/x86-tool.desktop": "[Desktop Entry]\nType=Application\nName=X86 Tool\nComment=x86 only\nCategories=Development;\n"
      }
    }
  ]
}
JSON
mkdir -p "$TMP/modules/dev" "$TMP/modules/online"
cat >"$TMP/modules/dev/module.json" <<'JSON'
{"id":"dev","name":"Development","description":"Developer tools.","category":"development","packages":["firefox","missing-tool"],"offline":true,"size":"~10 MB"}
JSON
cat >"$TMP/modules/online/module.json" <<'JSON'
{"id":"online","name":"Online","description":"Online-only module.","packages":["demo-app"],"offline":false,"recommended":true}
JSON

"$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" --output "$TMP/mirror" --name tom >/dev/null
out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules" --out "$TMP/catalog")
assert_contains "$out" "generated catalog metadata" "catalog generator summary"
assert_contains "$out" "2 apps" "catalog generator app count"
assert_contains "$out" "2 modules" "catalog generator module count"
[[ -f $TMP/catalog/index.json && -f $TMP/catalog/modules.json && -f $TMP/catalog/repo-metadata.json ]] ||
  fail "catalog generator must write index, modules and repo metadata"

# Only JSON data may be generated: no launchers, icons or desktop files.
generated_files=$(cd "$TMP/catalog" && find . -type f | LC_ALL=C sort)
assert_eq "$generated_files" $'./index.json\n./modules.json\n./repo-metadata.json' \
  "catalog output contains only metadata files"
[[ ! -e $TMP/catalog/usr/share/applications/firefox.desktop ]] ||
  fail "catalog generator must never create desktop files"
pass "catalog generator writes only deterministic metadata files, never launchers"

python3 - "$TMP/catalog" "$TMP/mirror" "$PROJECT_ROOT" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

out = Path(sys.argv[1])
mirror = Path(sys.argv[2])
root = Path(sys.argv[3])
index = json.loads((out / "index.json").read_text())
assert index["version"] == 1
apps = {app["id"]: app for app in index["apps"]}
assert list(apps) == ["demo-app", "firefox"], list(apps)
firefox = apps["firefox"]
assert firefox["name"] == "Firefox Web Browser"
assert firefox["description"] == "Browse the web"
assert firefox["package"] == "firefox"
assert firefox["desktop"] == "firefox.desktop"
assert firefox["category"] == "network"
assert firefox["source"] == "tom"
assert firefox["offline"] is True
assert firefox["recommended"] is False
assert firefox["size"].startswith("~") and firefox["size"].endswith(" KB"), firefox["size"]
assert apps["demo-app"]["name"] == "Demo App"
assert apps["demo-app"]["description"] == "Draw things"
assert apps["demo-app"]["category"] == "graphics"
assert apps["demo-app"]["offline"] is False
for skipped in ("hidden-app", "nodekstop", "x86-tool"):
    assert skipped not in apps, f"unexpected catalog entry {skipped}"
for app in apps.values():
    desktop = mirror / "x86_64" / "usr/share/applications" / app["desktop"]
    assert not desktop.exists()
    assert app["desktop"].endswith(".desktop")
assert "missing-tool" not in apps
# The generated index validates against the real catalog schema.
schema = json.loads((root / "catalog/schema/catalog.schema.json").read_text())
assert schema["properties"]["version"]["enum"] == [1]

modules = json.loads((out / "modules.json").read_text())
assert modules["version"] == 1
mods = {m["id"]: m for m in modules["modules"]}
assert list(mods) == ["dev", "online"], list(mods)
assert mods["dev"]["category"] == "development" and mods["dev"]["offline"] is True
assert mods["online"]["recommended"] is True and mods["online"]["offline"] is False
assert mods["dev"]["apps"] == ["firefox"], mods["dev"]
assert mods["online"]["apps"] == ["demo-app"], mods["online"]
avail = {a["package"]: a for a in mods["dev"]["package_availability"]}
assert avail["firefox"]["architectures"] == ["aarch64", "x86_64"]
assert avail["firefox"]["versions"] == {"aarch64": "1.0.0-1", "x86_64": "1.0.0-1"}
assert avail["missing-tool"] == {"package": "missing-tool", "architectures": [], "versions": {}}

meta = json.loads((out / "repo-metadata.json").read_text())
assert meta["format"] == 1 and meta["source_date_epoch"] == 1700000000
assert meta["counts"] == {"apps": 2, "modules": 2, "offline_apps": 1, "packages": 9}
for arch in ("x86_64", "aarch64"):
    repo = meta["repositories"][arch]
    db = mirror / repo["db"]
    files = mirror / repo["files"]
    assert hashlib.sha256(db.read_bytes()).hexdigest() == repo["db_sha256"]
    assert hashlib.sha256(files.read_bytes()).hexdigest() == repo["files_sha256"]
    assert repo["signed"] is False
    assert repo["signature_files_present"] is False
    assert repo["signature_verification"] == "not-performed"
assert meta["repositories"]["x86_64"]["packages"] == 5
assert meta["repositories"]["aarch64"]["packages"] == 4
print("ok - generated index, modules and repository metadata match fixture inputs")
PY
# Validate generated index and module data with the real jq schema validator.
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/catalog.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$TMP/catalog/index.json")
[[ -z $errors ]] || fail "generated catalog index does not match schema: $errors"
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/modules.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$TMP/catalog/modules.json")
[[ -z $errors ]] || fail "generated catalog modules do not match schema: $errors"
pass "generated catalog index and module data validate against their schemas"

# Deterministic output on repeat.
"$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules" --out "$TMP/catalog2" >/dev/null
for f in index.json modules.json repo-metadata.json; do
  cmp -s "$TMP/catalog/$f" "$TMP/catalog2/$f" || fail "catalog $f is not deterministic"
done
pass "catalog metadata generation is byte-for-byte deterministic"

# --check verifies current files and reports tamper/missing files.
out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules" --out "$TMP/catalog" --check)
assert_contains "$out" "ok - catalog/index.json matches repository metadata" "catalog check"
cp "$TMP/catalog/index.json" "$TMP/index.json.keep"
printf ' ' >>"$TMP/catalog/index.json"
if out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules" --out "$TMP/catalog" --check 2>&1); then
  fail "tampered catalog output must fail --check"
fi
assert_contains "$out" "catalog/index.json is out of date" "catalog check tamper message"
mv "$TMP/index.json.keep" "$TMP/catalog/index.json"
rm "$TMP/catalog/modules.json"
if out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules" --out "$TMP/catalog" --check 2>&1); then
  fail "missing catalog output must fail --check"
fi
assert_contains "$out" "catalog/modules.json is missing" "catalog check missing message"
pass "catalog --check catches stale and missing generated files"

# Single repository mode supports one architecture and does not require the
# package to exist in both architectures.
"$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" --repo-dir "$TMP/repo" --name tom >/dev/null
"$generator" --repo "$TMP/repo" --arch x86_64 --name tom --modules-dir "$TMP/modules" \
  --out "$TMP/catalog-repo" >/dev/null
python3 - "$TMP/catalog-repo" <<'PY'
import json, sys
from pathlib import Path
out = Path(sys.argv[1])
index = json.loads((out / "index.json").read_text())
apps = {a["id"]: a for a in index["apps"]}
assert list(apps) == ["demo-app", "firefox", "x86-tool"], list(apps)
assert apps["x86-tool"]["category"] == "development"
meta = json.loads((out / "repo-metadata.json").read_text())
assert meta["source_date_epoch"] == 0
assert list(meta["repositories"]) == ["x86_64"]
assert meta["repositories"]["x86_64"]["db"] == "tom.db"
assert meta["counts"]["packages"] == 5
print("ok - single repository catalog generation includes that architecture's apps")
PY
pass "catalog generator supports a single local repository"

# Module architecture/platform restrictions and app association flow into
# generated modules.json; invalid restriction shapes fail clearly.
mkdir -p "$TMP/modules-arch/x86only" "$TMP/modules-arch/appleonly"
cat >"$TMP/modules-arch/x86only/module.json" <<'JSON'
{"id":"x86only","name":"x86 only","description":"x86 module.","architectures":["x86_64"],"packages":["x86-tool","firefox"],"offline":true}
JSON
cat >"$TMP/modules-arch/appleonly/module.json" <<'JSON'
{"id":"appleonly","name":"Apple only","description":"Apple module.","platforms":["aarch64-apple"],"packages":["demo-app"],"offline":true}
JSON
"$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules-arch" --out "$TMP/catalog-arch" >/dev/null
python3 - "$TMP/catalog-arch/modules.json" <<'PY'
import json, sys
mods = {m["id"]: m for m in json.load(open(sys.argv[1]))["modules"]}
assert mods["x86only"]["architectures"] == ["x86_64"]
assert mods["x86only"]["apps"] == ["firefox"], mods["x86only"]["apps"]
assert mods["x86only"]["package_availability"] == [
    {"package": "firefox", "architectures": ["x86_64"], "versions": {"x86_64": "1.0.0-1"}},
    {"package": "x86-tool", "architectures": ["x86_64"], "versions": {"x86_64": "1.0.0-1"}},
]
assert mods["appleonly"]["platforms"] == ["aarch64-apple"]
assert mods["appleonly"]["apps"] == ["demo-app"]
assert mods["appleonly"]["package_availability"][0]["architectures"] == ["aarch64"]
print("ok - module architecture/platform restrictions and real app associations are generated")
PY
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/modules.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$TMP/catalog-arch/modules.json")
[[ -z $errors ]] || fail "generated restricted module catalog does not match schema: $errors"
"$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules-arch" --out "$TMP/catalog-arch" --check >/dev/null
mkdir -p "$TMP/modules-badarch/badarch" "$TMP/modules-badplatform/badplatform"
cat >"$TMP/modules-badarch/badarch/module.json" <<'JSON'
{"id":"badarch","name":"Bad arch","description":"Bad.","architectures":["mips"],"packages":[]}
JSON
if out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules-badarch" --out "$TMP/bad" 2>&1); then
  fail "unknown module architecture must fail catalog generation"
fi
assert_contains "$out" "invalid architectures" "unknown module architecture error"
cat >"$TMP/modules-badplatform/badplatform/module.json" <<'JSON'
{"id":"badplatform","name":"Bad platform","description":"Bad.","architectures":["x86_64"],"platforms":["aarch64-apple"],"packages":[]}
JSON
if out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/modules-badplatform" --out "$TMP/bad" 2>&1); then
  fail "inconsistent module platform/architecture restriction must fail generation"
fi
assert_contains "$out" "not covered by architectures" "inconsistent restriction error"
pass "module restrictions and module-app associations are validated and generated"

# Manifest-only mode generates modules.json from manifests and offline lists,
# matching the committed module catalog without needing a signed repository.
out=$("$generator" --manifests-only --modules-dir "$TMP/modules" --out "$TMP/catalog-modules")
assert_contains "$out" "generated module catalog metadata" "manifests-only summary"
assert_contains "$out" "2 modules" "manifests-only module count"
assert_eq "$(cd "$TMP/catalog-modules" && find . -type f | LC_ALL=C sort)" "./modules.json" \
  "manifests-only writes only modules.json"
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/modules.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$TMP/catalog-modules/modules.json")
[[ -z $errors ]] || fail "manifests-only modules.json does not match schema: $errors"
"$generator" --manifests-only --modules-dir "$TMP/modules" --out "$TMP/catalog-modules2" >/dev/null
cmp -s "$TMP/catalog-modules/modules.json" "$TMP/catalog-modules2/modules.json" ||
  fail "manifests-only modules.json is not deterministic"
out=$("$generator" --manifests-only --out "$PROJECT_ROOT/catalog" --check)
assert_contains "$out" "ok - catalog/modules.json" "shipped module catalog matches manifests"
if out=$("$generator" --manifests-only --arch x86_64 --out "$TMP/bad" 2>&1); then
  fail "manifests-only must reject --arch"
fi
assert_contains "$out" "--arch and --name are only valid with --repo" "manifests-only option error"
pass "manifest-only module catalog mode is deterministic and matches committed data"

# Signed mirror metadata is recorded without invoking gpg or running verification.
STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"
GPG_LOG="$TMP/gpg.log"
: >"$GPG_LOG"
cat >"$STUB_BIN/gpg" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$GPG_LOG"
out=""
prev=""
for arg in "\$@"; do
  if [[ \$prev == "--output" ]]; then out=\$arg; fi
  prev=\$arg
done
if [[ -n \$out ]]; then
  printf -- '-----BEGIN PGP SIGNATURE-----\nfixture\n-----END PGP SIGNATURE-----\n' >"\$out"
fi
SH
chmod +x "$STUB_BIN/gpg"
PATH="$STUB_BIN:$PATH" TOM_GPG="$STUB_BIN/gpg" \
  "$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" --output "$TMP/mirror-signed" \
  --name tom --sign-key TESTKEY >/dev/null
: >"$GPG_LOG"
"$generator" --mirror "$TMP/mirror-signed" --modules-dir "$TMP/modules" --out "$TMP/catalog-signed" >/dev/null
[[ ! -s $GPG_LOG ]] || fail "catalog generation must not invoke gpg; log: $(cat "$GPG_LOG")"
python3 - "$TMP/catalog-signed/repo-metadata.json" <<'PY'
import json, sys
meta = json.load(open(sys.argv[1]))
for arch in ("x86_64", "aarch64"):
    repo = meta["repositories"][arch]
    assert repo["signed"] is True, repo
    assert repo["signature_files_present"] is True, repo
    assert repo["signature_verification"] == "not-performed", repo
print("ok - signed mirror metadata records signatures without pretending to verify them")
PY
pass "signed repository metadata feeds provenance fields; real gpg verification remains separate"

# Tampered metadata, package payloads and invalid modules fail clearly.
cp -R "$TMP/mirror" "$TMP/mirror-bad-db"
printf 'tamper' >>"$TMP/mirror-bad-db/aarch64/tom.db"
if out=$("$generator" --mirror "$TMP/mirror-bad-db" --modules-dir "$TMP/modules" --out "$TMP/bad" 2>&1); then
  fail "tampered repository database must fail catalog generation"
fi
assert_contains "$out" "database checksum mismatch" "tampered db error"

cp -R "$TMP/mirror" "$TMP/mirror-bad-pkg"
first_pkg=$(find "$TMP/mirror-bad-pkg/aarch64" -maxdepth 1 -name '*-any.pkg.tar.zst' | LC_ALL=C sort | sed -n '1p')
printf 'tamper' >>"$first_pkg"
if out=$("$generator" --mirror "$TMP/mirror-bad-pkg" --modules-dir "$TMP/modules" --out "$TMP/bad" 2>&1); then
  fail "tampered package payload must fail catalog generation"
fi
assert_contains "$out" "package checksum mismatch" "tampered package error"

mkdir -p "$TMP/bad-modules/broken"
printf '{not json\n' >"$TMP/bad-modules/broken/module.json"
if out=$("$generator" --mirror "$TMP/mirror" --modules-dir "$TMP/bad-modules" --out "$TMP/bad" 2>&1); then
  fail "invalid module manifest must fail catalog generation"
fi
assert_contains "$out" "cannot parse module manifest" "invalid module error"

if out=$("$generator" --mirror "$TMP/does-not-exist" --out "$TMP/bad" 2>&1); then
  fail "missing mirror must fail catalog generation"
fi
assert_contains "$out" "mirror manifest not found" "missing mirror error"
pass "tampered repository/package metadata and invalid modules fail clearly"

# Generated offline metadata integrates with T7 closure and the app CLI without
# creating any ghost desktop files before a package is installed.
mkdir -p "$TMP/closure/catalog" "$TMP/closure/modules"
cp -R "$PROJECT_ROOT/install" "$TMP/closure/install"
cp "$TMP/catalog/index.json" "$TMP/closure/catalog/index.json"
out=$(python3 "$PROJECT_ROOT/testbed/lib/package-closure.py" "$TMP/closure")
assert_contains "$out" "1 offline catalog apps" "generated catalog T7 closure"
# The offline=false demo-app is ignored; forcing it offline must fail closure.
python3 - "$TMP/catalog/index.json" "$TMP/closure/catalog/index.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for app in data["apps"]:
    if app["id"] == "demo-app":
        app["offline"] = True
open(sys.argv[2], "w").write(json.dumps(data, indent=2) + "\n")
PY
if out=$(python3 "$PROJECT_ROOT/testbed/lib/package-closure.py" "$TMP/closure" 2>&1); then
  fail "offline=true generated app missing from carrier lists must fail closure"
fi
assert_contains "$out" "demo-app" "generated catalog closure failure names app"
pass "generated catalog metadata works with T7 closure and keeps offline flags honest"

# The existing catalog CLI reads the generated index and only installs the real
# package-owned desktop file from the mock payload.
mkdir -p "$TMP/payloads/firefox/usr/share/applications" "$TMP/cli-root" "$TMP/cli-state"
python3 - "$TMP/spec.json" "$TMP/payloads/firefox/usr/share/applications/firefox.desktop" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1]))
content = spec["packages"][0]["files"]["usr/share/applications/firefox.desktop"]["content"]
open(sys.argv[2], "w").write(content)
PY
cli_env=(
  "TOM_TARGET_ROOT=$TMP/cli-root"
  "TOM_STATE_DIR=$TMP/cli-state"
  "TOM_CATALOG_FILE=$TMP/catalog/index.json"
  "TOM_CATALOG_SCHEMA=$PROJECT_ROOT/catalog/schema/catalog.schema.json"
  "TOM_MOCK_PAYLOADS_DIR=$TMP/payloads"
)
out=$(env "${cli_env[@]}" "$PROJECT_ROOT/bin/tom" app search firefox)
assert_contains "$out" "firefox" "generated catalog CLI search"
[[ ! -e $TMP/cli-root/usr/share/applications/firefox.desktop ]] ||
  fail "searching generated catalog must not create desktop files"
out=$(env "${cli_env[@]}" "$PROJECT_ROOT/bin/tom" app install firefox)
assert_contains "$out" "installed app: firefox (firefox)" "generated catalog CLI install"
[[ -f $TMP/cli-root/usr/share/applications/firefox.desktop ]] ||
  fail "install must create the real package-owned desktop entry"
assert_contains "$(cat "$TMP/cli-root/usr/share/applications/firefox.desktop")" "Name=Firefox Web Browser" "installed desktop content"
pass "catalog CLI can search/install from generated metadata with real payloads only"

printf '\nS0 repository catalog metadata checks passed.\n'
