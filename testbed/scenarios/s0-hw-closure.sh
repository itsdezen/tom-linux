#!/bin/bash
# S0 (T7 offline package closure) — module, catalog, leaf and candidate package
# requirements resolve against the offline package lists per platform, with
# negative fixtures proving missing/conflicting packages fail. Pure file check:
# no network, no pacman and no subprocesses from the checker.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

checker="$PROJECT_ROOT/testbed/lib/package-closure.py"
assert_file "$checker"

# The checker only imports file-reading stdlib modules and calls no processes.
python3 - "$checker" <<'PY'
import ast
import sys
from pathlib import Path

tree = ast.parse(Path(sys.argv[1]).read_text())
imports = set()
for node in ast.walk(tree):
    if isinstance(node, ast.Import):
        for alias in node.names:
            imports.add(alias.name.split(".")[0])
    elif isinstance(node, ast.ImportFrom) and node.module:
        imports.add(node.module.split(".")[0])
allowed = {"hashlib", "json", "re", "sys", "tarfile", "pathlib"}
bad = imports - allowed
if bad:
    raise SystemExit(f"unexpected imports in closure checker: {sorted(bad)}")
for forbidden in ("subprocess", "socket", "urllib", "http", "requests", "ctypes"):
    if forbidden in Path(sys.argv[1]).read_text().split():
        raise SystemExit(f"forbidden token in closure checker: {forbidden}")
print("ok - closure checker imports only local file parsing modules")
PY
pass "T7 checker is pure offline file inspection"

out=$(python3 "$checker" "$PROJECT_ROOT")
assert_contains "$out" "offline package closure:" "closure summary"
module_count=$(find "$PROJECT_ROOT/modules" -name module.json | wc -l | tr -d ' ')
assert_contains "$out" "$module_count offline module manifests" "closure module count"
assert_contains "$out" "119 leaf scripts" "closure leaf count"
assert_contains "$out" "141 leaf fixture cases" "closure fixture count"
pass "repository package closure resolves offline"

# Helper: copy the real install lists into a temp tree for negative fixtures.
make_repo() {
  local dir=$1
  rm -rf "$dir"
  mkdir -p "$dir/modules" "$dir/catalog" "$dir/testbed/fixtures/hardware"
  cp -R "$PROJECT_ROOT/install" "$dir/install"
  printf '{"version":1,"apps":[]}\n' >"$dir/catalog/index.json"
}

run_closure() {
  python3 "$checker" "$1"
}

# Clean synthetic repo passes with modules, a catalog app and a leaf.
good="$TMP/good"
make_repo "$good"
mkdir -p "$good/modules/demo"
cat >"$good/modules/demo/module.json" <<'JSON'
{"id":"demo","name":"Demo","description":"Demo module.","packages":["git","mesa"],"offline":true}
JSON
cat >"$good/catalog/index.json" <<'JSON'
{"version":1,"apps":[{"id":"demo-app","name":"Demo","description":"Demo app.","package":"firefox","desktop":"demo.desktop","offline":true}]}
JSON
cat >"$good/install/hardware/demo.sh" <<'SH'
#!/bin/bash
tom_hw_pkg_add vulkan-intel
SH
out=$(run_closure "$good")
assert_contains "$out" "1 offline module manifests" "synthetic module closure"
assert_contains "$out" "1 offline catalog apps" "synthetic catalog closure"
pass "synthetic offline module, catalog and leaf requirements resolve"

# Missing module package fails.
bad="$TMP/bad-module"
make_repo "$bad"
mkdir -p "$bad/modules/demo"
cat >"$bad/modules/demo/module.json" <<'JSON'
{"id":"demo","name":"Demo","description":"Demo module.","packages":["definitely-missing-pkg"],"offline":true}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "module with missing package must fail closure"
fi
assert_contains "$out" "definitely-missing-pkg" "missing module package reported"
assert_contains "$out" "offline package index" "missing module package context"
# offline:false modules are not required to be in the offline carrier.
cat >"$bad/modules/demo/module.json" <<'JSON'
{"id":"demo","name":"Demo","description":"Demo module.","packages":["definitely-missing-pkg"],"offline":false}
JSON
run_closure "$bad" >/dev/null || fail "offline:false module should not block closure"
pass "missing offline module package is caught while offline:false is allowed"

# Missing offline catalog app package fails.
bad="$TMP/bad-catalog"
make_repo "$bad"
cat >"$bad/catalog/index.json" <<'JSON'
{"version":1,"apps":[{"id":"bad-app","name":"Bad","description":"Missing package.","package":"not-in-list","desktop":"bad.desktop","offline":true},{"id":"online-app","name":"Online","description":"Not offline.","package":"also-missing","desktop":"online.desktop","offline":false}]}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "offline catalog app with missing package must fail closure"
fi
assert_contains "$out" "catalog app 'bad-app'" "missing catalog package names app"
assert_contains "$out" "not-in-list" "missing catalog package named"
if grep -q "also-missing" <<<"$out"; then
  fail "non-offline catalog app must not be checked against offline lists"
fi
pass "missing offline catalog package is caught and online-only apps are ignored"

# Conflicting/duplicate/overlapping package lists fail.
bad="$TMP/bad-lists"
make_repo "$bad"
printf 'vulkan-intel\n' >>"$bad/install/tom-base.packages"
if out=$(run_closure "$bad" 2>&1); then
  fail "hardware candidate in core list must fail closure"
fi
assert_contains "$out" "conflict:" "core/candidate conflict reported"
assert_contains "$out" "vulkan-intel" "conflicting package named"

make_repo "$bad"
printf 'base\n' >>"$bad/install/tom-base.packages"
if out=$(run_closure "$bad" 2>&1); then
  fail "duplicate package list entry must fail closure"
fi
assert_contains "$out" "duplicate package 'base'" "duplicate list entry reported"

make_repo "$bad"
printf 'vulkan-panfrost\n' >>"$bad/install/tom-hardware-candidates.packages"
if out=$(run_closure "$bad" 2>&1); then
  fail "candidate list overlap must fail closure"
fi
assert_contains "$out" "hardware candidate lists overlap" "candidate overlap reported"

make_repo "$bad"
printf 'linux-headers\n' >>"$bad/install/tom-hardware-candidates-aarch64.packages"
if out=$(run_closure "$bad" 2>&1); then
  fail "x86_64 candidate in aarch64 list must fail closure"
fi
assert_contains "$out" "hardware candidate lists overlap" "architecture candidate overlap reported"
pass "duplicate and conflicting package lists fail closure"

# aarch64-only candidate cannot satisfy a cross-platform module or x86 leaf.
bad="$TMP/bad-arch"
make_repo "$bad"
mkdir -p "$bad/modules/arm"
cat >"$bad/modules/arm/module.json" <<'JSON'
{"id":"arm","name":"Arm","description":"Arm only package.","packages":["vulkan-freedreno"],"offline":true}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "aarch64-only module package must fail x86 closure"
fi
assert_contains "$out" "x86 offline package index" "architecture conflict reported for module"
cat >"$bad/testbed/fixtures/hardware/leaf-cases.json" <<'JSON'
{"cases":[{"name":"x86 unfree","leaf":"vulkan.sh","arch":"x86_64","expected_pkg_calls":["vulkan-freedreno"]}]}
JSON
rm -rf "$bad/modules/arm"
if out=$(run_closure "$bad" 2>&1); then
  fail "aarch64-only leaf fixture package on x86 must fail closure"
fi
assert_contains "$out" "leaf fixture 'x86 unfree'" "architecture conflict reported for leaf fixture"
make_repo "$bad"
mkdir -p "$bad/modules/x86"
cat >"$bad/modules/x86/module.json" <<'JSON'
{"id":"x86","name":"x86","description":"x86 only package.","packages":["linux-headers"],"offline":true}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "x86_64-only candidate must fail aarch64 closure"
fi
assert_contains "$out" "aarch64 offline package index" "x86_64 candidate rejected on aarch64"
pass "packages unavailable on a platform fail closure"

# Module architecture/platform restrictions are honored: x86_64-only packages
# require an x86_64 module, Apple platform packages need the Apple platform,
# and invalid restriction fields fail clearly.
bad="$TMP/bad-restricted"
make_repo "$bad"
mkdir -p "$bad/modules/x86" "$bad/modules/apple"
cat >"$bad/modules/x86/module.json" <<'JSON'
{"id":"x86","name":"x86","description":"x86 module.","packages":["steam"],"offline":true}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "x86-only module package without architecture restriction must fail closure"
fi
assert_contains "$out" "aarch64 offline package index" "x86-only package rejected on aarch64"
cat >"$bad/modules/x86/module.json" <<'JSON'
{"id":"x86","name":"x86","description":"x86 module.","architectures":["x86_64"],"packages":["steam"],"offline":true}
JSON
run_closure "$bad" >/dev/null || fail "x86_64-restricted module should pass closure"
cat >"$bad/modules/apple/module.json" <<'JSON'
{"id":"apple","name":"Apple","description":"Apple module.","platforms":["aarch64-apple"],"packages":["avd-fw"],"offline":true}
JSON
run_closure "$bad" >/dev/null || fail "Apple platform-restricted module should pass closure"
cat >"$bad/modules/apple/module.json" <<'JSON'
{"id":"apple","name":"Apple","description":"Apple module.","platforms":["x86"],"packages":["avd-fw"],"offline":true}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "platform-restricted module package unavailable on that platform must fail closure"
fi
assert_contains "$out" "avd-fw" "platform-restricted missing package named"
cat >"$bad/modules/apple/module.json" <<'JSON'
{"id":"apple","name":"Apple","description":"Apple module.","architectures":["mips"],"packages":[],"offline":true}
JSON
if out=$(run_closure "$bad" 2>&1); then
  fail "unknown module architecture must fail closure"
fi
assert_contains "$out" "unknown architecture" "unknown module architecture reported"
pass "module architecture and platform restrictions are enforced by closure"

# Optional module package lists stay disjoint from core/candidate lists.
bad="$TMP/bad-module-list"
make_repo "$bad"
printf 'git\n' >>"$bad/install/tom-modules.packages"
if out=$(run_closure "$bad" 2>&1); then
  fail "module package overlapping core list must fail closure"
fi
assert_contains "$out" "conflict:" "module/core overlap reported"
assert_contains "$out" "git" "overlapping module package named"
make_repo "$bad"
printf 'steam\n' >>"$bad/install/tom-modules.packages"
printf 'steam\n' >>"$bad/install/tom-modules-x86_64.packages"
if out=$(run_closure "$bad" 2>&1); then
  fail "overlapping module carriers must fail closure"
fi
assert_contains "$out" "tom-modules.packages and install/tom-modules-x86_64.packages share" \
  "module carrier overlap reported"
pass "module package carrier lists are checked for overlap"

# Missing static leaf package fails.
bad="$TMP/bad-leaf"
make_repo "$bad"
cat >"$bad/install/hardware/missing-pkg-leaf.sh" <<'SH'
#!/bin/bash
tom_hw_pkg_add missing-leaf-pkg
SH
if out=$(run_closure "$bad" 2>&1); then
  fail "leaf package missing from all lists must fail closure"
fi
assert_contains "$out" "missing-pkg-leaf.sh" "missing leaf package names script"
assert_contains "$out" "missing-leaf-pkg" "missing leaf package named"
pass "missing hardware leaf package is caught"

echo
echo "S0 hardware closure checks passed."
