#!/bin/bash
# S0 (package lists) — core/platform package list contract and tom-pkg-defaults.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

BASE="$PROJECT_ROOT/install/tom-base.packages"
AARCH64="$PROJECT_ROOT/install/tom-aarch64.packages"
X86ONLY="$PROJECT_ROOT/install/tom-x86_64-only.packages"
CAND="$PROJECT_ROOT/install/tom-hardware-candidates.packages"
CAND_X86_64="$PROJECT_ROOT/install/tom-hardware-candidates-x86_64.packages"
CAND_AARCH64="$PROJECT_ROOT/install/tom-hardware-candidates-aarch64.packages"
MODULES="$PROJECT_ROOT/install/tom-modules.packages"
MODULES_X86="$PROJECT_ROOT/install/tom-modules-x86_64.packages"
MODULES_AARCH64="$PROJECT_ROOT/install/tom-modules-aarch64.packages"

for f in install/tom-base.packages install/tom-aarch64.packages   install/tom-x86_64-only.packages   install/tom-hardware-candidates.packages install/tom-hardware-candidates-x86_64.packages install/tom-hardware-candidates-aarch64.packages \
  install/tom-aarch64-apple.packages install/tom-aarch64-qualcomm.packages \
  install/tom-aarch64-n1x.packages install/tom-aarch64-gb10.packages \
  install/tom-modules.packages install/tom-modules-x86_64.packages install/tom-modules-aarch64.packages \
  bin/tom-pkg-defaults bin/tom-pkg-add bin/tom-pkg-present bin/tom-pkg-missing \
  bin/tom-pkg-drop bin/tom-pkg-aur-add lib/tom/pkg.sh; do
  assert_file "$PROJECT_ROOT/$f"
done

names() {
  sed -e 's/[[:space:]]*#.*$//' -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' -e '/^[[:space:]]*$/d' "$@"
}

core_lists=("$BASE" "$AARCH64" \
  "$PROJECT_ROOT/install/tom-aarch64-apple.packages" \
  "$PROJECT_ROOT/install/tom-aarch64-qualcomm.packages" \
  "$PROJECT_ROOT/install/tom-aarch64-n1x.packages" \
  "$PROJECT_ROOT/install/tom-aarch64-gb10.packages")

for file in "${core_lists[@]}" "$X86ONLY"; do
  name=$(basename "$file")
  invalid=0
  while IFS= read -r line; do
    if [[ ! $line =~ ^[a-z0-9][a-z0-9@._+-]*$ ]]; then
      printf 'invalid package line in %s: %q\n' "$name" "$line" >&2
      invalid=1
    fi
  done < <(names "$file")
  (( invalid == 0 )) || fail "$name package list syntax"
  dups=$(names "$file" | LC_ALL=C sort | uniq -d)
  [[ -z $dups ]] || fail "$name has duplicate entries: $dups"
done
pass "core and platform package list syntax and uniqueness"

# Every base and platform entry carries a trailing explanation comment.
undocumented=0
for file in "$BASE" "$AARCH64" \
  "$PROJECT_ROOT/install/tom-aarch64-apple.packages" \
  "$PROJECT_ROOT/install/tom-aarch64-qualcomm.packages" \
  "$PROJECT_ROOT/install/tom-aarch64-n1x.packages" \
  "$PROJECT_ROOT/install/tom-aarch64-gb10.packages"; do
  while IFS= read -r raw || [[ -n $raw ]]; do
    [[ -n $raw && $raw != \#* ]] || continue
    if [[ ! $raw =~ ^[a-z0-9][a-z0-9@._+-]*[[:space:]]+#[[:space:]]+[^[:space:]] ]]; then
      printf 'undocumented entry in %s: %s\n' "${file#"$PROJECT_ROOT"/}" "$raw" >&2
      undocumented=1
    fi
  done <"$file"
done
(( undocumented == 0 )) || fail "every core/platform package entry is documented"
pass "every core and platform package entry has a trailing explanation comment"

# Optional module package carriers follow the same syntax/comment rules, stay
# disjoint from core/platform/candidates and from each other, and do not leak
# into the default package set.
all_candidates=$(names "$CAND" "$CAND_X86_64" "$CAND_AARCH64" | LC_ALL=C sort -u)
module_lists=("$MODULES" "$MODULES_X86" "$MODULES_AARCH64")
for file in "${module_lists[@]}"; do
  name=$(basename "$file")
  invalid=0
  while IFS= read -r line; do
    if [[ ! $line =~ ^[a-z0-9][a-z0-9@._+-]*$ ]]; then
      printf 'invalid package line in %s: %q\n' "$name" "$line" >&2
      invalid=1
    fi
  done < <(names "$file")
  (( invalid == 0 )) || fail "$name package list syntax"
  dups=$(names "$file" | LC_ALL=C sort | uniq -d)
  [[ -z $dups ]] || fail "$name has duplicate entries: $dups"
  while IFS= read -r raw || [[ -n $raw ]]; do
    [[ -n $raw && $raw != \#* ]] || continue
    if [[ ! $raw =~ ^[a-z0-9][a-z0-9@._+-]*[[:space:]]+#[[:space:]]+[^[:space:]] ]]; then
      printf 'undocumented entry in %s: %s\n' "${file#"$PROJECT_ROOT"/}" "$raw" >&2
      fail "$name module package entry lacks a trailing explanation comment"
    fi
  done <"$file"
done
for i in "${!module_lists[@]}"; do
  file=${module_lists[$i]}
  bad=$(LC_ALL=C comm -12 <(names "$file" | LC_ALL=C sort -u) <(printf '%s\n' "$all_candidates"))
  [[ -z $bad ]] || fail "$(basename "$file") overlaps hardware candidates: $bad"
  for core in "${core_lists[@]}"; do
    bad=$(LC_ALL=C comm -12 <(names "$file" | LC_ALL=C sort -u) <(names "$core" | LC_ALL=C sort -u))
    [[ -z $bad ]] || fail "$(basename "$file") overlaps $(basename "$core"): $bad"
  done
  for j in "${!module_lists[@]}"; do
    (( j > i )) || continue
    other=${module_lists[$j]}
    bad=$(LC_ALL=C comm -12 <(names "$file" | LC_ALL=C sort -u) <(names "$other" | LC_ALL=C sort -u))
    [[ -z $bad ]] || fail "$(basename "$file") overlaps $(basename "$other"): $bad"
  done
done
assert_not_contains "$("$PROJECT_ROOT/bin/tom-pkg-defaults" x86)" "steam" "module packages do not leak into defaults"
assert_not_contains "$("$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64)" "steam" "module packages do not leak into defaults"
pass "optional module package lists are documented, disjoint and outside defaults"

# Core/platform lists are separate from each other and from hardware candidates.
for i in "${!core_lists[@]}"; do
  file=${core_lists[$i]}
  bad=$(LC_ALL=C comm -12 <(names "$file" | LC_ALL=C sort -u) <(printf '%s\n' "$all_candidates"))
  [[ -z $bad ]] || fail "$(basename "$file") overlaps hardware candidates: $bad"
  for j in "${!core_lists[@]}"; do
    (( j > i )) || continue
    other=${core_lists[$j]}
    bad=$(LC_ALL=C comm -12 <(names "$file" | LC_ALL=C sort -u) <(names "$other" | LC_ALL=C sort -u))
    [[ -z $bad ]] || fail "$(basename "$file") overlaps $(basename "$other"): $bad"
  done
done
pass "core/platform lists do not overlap each other or hardware candidate lists"

# The x86_64-only list is subtractive: every name in it is a base package
# skipped on aarch64 (packages that only have an x86_64 build).
skip_missing=$(LC_ALL=C comm -23 <(names "$X86ONLY" | LC_ALL=C sort -u) <(names "$BASE" | LC_ALL=C sort -u))
[[ -z $skip_missing ]] || fail "tom-x86_64-only.packages names packages missing from tom-base.packages: $skip_missing"
pass "the x86_64-only skip list only removes packages from the base list"

# Seeded template tools are defaults where available: template packages in base,
# architecture-specific ones only on the architectures that have them.
template_manifest="$PROJECT_ROOT/config/tom/template-packages.json"
assert_file "$template_manifest"
python3 - "$PROJECT_ROOT" "$template_manifest" <<'PY'
import json, subprocess, sys
from pathlib import Path
root = Path(sys.argv[1])
manifest = json.loads(Path(sys.argv[2]).read_text())
assert manifest["version"] == 1 and manifest["packages"]
for platform, arch in (("x86", "x86_64"), ("aarch64", "aarch64"), ("aarch64-apple", "aarch64")):
    defaults = set(subprocess.run([str(root / "bin/tom-pkg-defaults"), platform], text=True,
                                  check=True, stdout=subprocess.PIPE).stdout.split())
    for entry in manifest["packages"]:
        targets = entry.get("architectures") or ["x86_64", "aarch64"]
        if arch in targets:
            assert entry["package"] in defaults, (platform, entry["package"])
        else:
            assert entry["package"] not in defaults, (platform, entry["package"])
        for config in entry.get("configs", []):
            if config == ".config/btop/btop.conf":
                source = "config/user-defaults/btop.conf"
            elif config.startswith(".config/nvim/"):
                source = config.replace(".config/nvim/", "config/user-defaults/nvim/.config/nvim/", 1)
            elif config == ".config/starship.toml":
                source = "config/user-defaults/starship.toml"
            elif config.startswith(".config/superfile/"):
                source = config.replace(".config/", "config/user-defaults/", 1)
            elif config == ".tmux.conf":
                source = "config/user-defaults/tmux.conf"
            elif config == ".config/mise/config.toml":
                source = "config/user-defaults/mise/config.toml"
            else:
                raise AssertionError((entry["package"], config))
            assert (root / source).is_file(), (entry["package"], config, source)
print("ok - template manifest packages and seeded configs match platform defaults")
PY
pass "seeded template tools are installed by default where available"

# Browser, terminal and default tools policy: Firefox only, foot the only
# default terminal on every architecture, all default tools in base.
x86_defaults=$("$PROJECT_ROOT/bin/tom-pkg-defaults" x86)
arm_defaults=$("$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64)
for defaults in "$x86_defaults" "$arm_defaults"; do
  assert_contains "$defaults" "foot" "foot default terminal"
  assert_contains "$defaults" "firefox" "Firefox preinstalled browser"
  for package in starship btop superfile tmux fzf zoxide fastfetch lazygit eza neovim mise github-cli direnv shellcheck lazydocker docker docker-compose docker-buildx tailscale; do
    assert_contains "$defaults" "$package" "default tool $package"
  done
  for package in opencode herdr; do
    assert_not_contains "$defaults" "$package" "no AI/herdr agent installed by default: $package"
  done
done
assert_contains "$x86_defaults" "cloudflare-warp-bin" "x86_64 keeps Cloudflare WARP"
assert_not_contains "$arm_defaults" "cloudflare-warp-bin" "aarch64 skips x86-only Cloudflare WARP"
assert_eq "$(printf '%s\n' "$x86_defaults" | grep -vxF cloudflare-warp-bin)" "$arm_defaults" \
  "x86_64 and aarch64 defaults otherwise agree with foot as the only terminal"
for mux in screen zellij byobu; do
  assert_not_contains "$x86_defaults" "$mux" "tmux stays the only default multiplexer"
done
for package in ollama llama-cpp aider-chat gemini-cli; do
  assert_not_contains "$x86_defaults" "$package" "no AI agent installed by default: $package"
done
python3 - "$PROJECT_ROOT" <<'PY'
import importlib.util, sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import package_set
assert "cloudflare-warp-bin" in package_set.FALLBACKS
assert package_set.FALLBACKS["cloudflare-warp-bin"]
spec = importlib.util.spec_from_file_location(
    "package_closure", sys.argv[1] + "/testbed/lib/package-closure.py")
closure = importlib.util.module_from_spec(spec)
spec.loader.exec_module(closure)
assert "cloudflare-warp-bin" in closure.EXTERNAL_FALLBACKS
print("ok - x86-only Cloudflare WARP is an explicit fallback when the mirror lacks it")
PY
if grep -qE '^(firefox|fzf|zoxide|fastfetch|lazygit|eza|foot|docker|docker-compose|docker-buildx|mise|github-cli|lazydocker|tailscale)[[:space:]]' "$PROJECT_ROOT"/install/tom-modules*.packages; then
  fail "default apps/tools must not be duplicated in module carriers"
fi
pass "Firefox only, foot the only default terminal, CLI tools in base and no AI agents/herdr"

expected_for() {
  local platform=$1 lists=() list file value skip_names filtered
  if [[ $platform == x86 ]]; then
    lists=(base)
  elif [[ $platform == aarch64 ]]; then
    lists=(base aarch64)
  else
    lists=(base aarch64 "$platform")
  fi
  skip_names=""
  if [[ $platform != x86 ]]; then
    skip_names=$(names "$X86ONLY")
    [[ $platform == aarch64-apple ]] && skip_names=$(printf '%s\ntom-boot-secure\n' "$skip_names")
  fi
  filtered=""
  for list in "${lists[@]}"; do
    file="$PROJECT_ROOT/install/tom-$list.packages"
    [[ -f $file ]] || continue
    while IFS= read -r value; do
      [[ -n $value ]] || continue
      if [[ $platform != x86 ]] && grep -qxF -- "$value" <(printf '%s\n' "$skip_names"); then
        continue
      fi
      filtered="${filtered}${value}"$'\n'
    done < <(names "$file")
  done
  printf '%s' "$filtered" | awk 'length($0) && !seen[$0]++'
}

for platform in x86 aarch64 aarch64-apple aarch64-qualcomm aarch64-n1x aarch64-gb10; do
  actual=$("$PROJECT_ROOT/bin/tom-pkg-defaults" "$platform")
  expected=$(expected_for "$platform")
  assert_eq "$actual" "$expected" "tom-pkg-defaults $platform composition"
  dups=$(printf '%s\n' "$actual" | LC_ALL=C sort | uniq -d)
  [[ -z $dups ]] || fail "tom-pkg-defaults $platform has duplicate entries: $dups"
  assert_not_contains "$actual" "#" "tom-pkg-defaults $platform output"
  if [[ $platform == aarch64-apple ]]; then
    assert_not_contains "$actual" "tom-boot-secure" "Apple Silicon default packages"
  else
    assert_contains "$actual" "tom-boot-secure" "$platform default packages"
  fi
done
pass "tom-pkg-defaults composes base, aarch64 and platform lists for all six platforms"

# Legacy platform names compose the same sets.
for legacy in apple-silicon:aarch64-apple generic-aarch64:aarch64 generic:x86 qualcomm:aarch64-qualcomm; do
  old=${legacy%%:*}
  canonical=${legacy#*:}
  assert_eq "$("$PROJECT_ROOT/bin/tom-pkg-defaults" "$old")" \
    "$("$PROJECT_ROOT/bin/tom-pkg-defaults" "$canonical")" \
    "legacy platform alias $old"
done
pass "legacy platform names compose the same default sets"

assert_cmd_fails "unknown platform is refused" "$PROJECT_ROOT/bin/tom-pkg-defaults" riscv
assert_cmd_fails "too many arguments are refused" "$PROJECT_ROOT/bin/tom-pkg-defaults" x86 aarch64

# Detector failure (contradictory fixture) is refused instead of guessing.
mkdir -p "$TMP/contradiction/proc/device-tree" "$TMP/contradiction/sys" "$TMP/bin"
printf '%s\0' apple,j314s qcom,x1e80100 >"$TMP/contradiction/proc/device-tree/compatible"
cat >"$TMP/bin/uname" <<'SH'
#!/bin/bash
[[ ${1:-} == -m ]] && { echo aarch64; exit 0; }
exec /usr/bin/uname "$@"
SH
chmod +x "$TMP/bin/uname"
if out=$(TOM_PROC_ROOT="$TMP/contradiction/proc" TOM_SYS_ROOT="$TMP/contradiction/sys" \
  PATH="$TMP/bin:$PATH" "$PROJECT_ROOT/bin/tom-pkg-defaults" 2>&1); then
  fail "platform detector contradiction must fail tom-pkg-defaults"
fi
assert_contains "$out" "contradictory platform identity" "contradiction error"
pass "tom-pkg-defaults refuses an undetectable/contradictory platform"

# Image manifest platform is used when no platform argument is given.
image_root="$TMP/image-root"
mkdir -p "$image_root/var/lib/tom/image" "$TMP/bin"
printf 'format=1\nplatform=aarch64-apple\n' >"$image_root/var/lib/tom/image/target"
chmod 0755 "$image_root/var/lib/tom/image"
chmod 0644 "$image_root/var/lib/tom/image/target"
assert_eq "$(TOM_IMAGE_ROOT="$image_root" PATH="$TMP/bin:$PATH" "$PROJECT_ROOT/bin/tom-pkg-defaults")" \
  "$("$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64-apple)" \
  "image manifest platform selects aarch64-apple defaults"
# TOM_ROOT fixture alias also supplies the manifest root.
assert_eq "$(TOM_ROOT="$image_root" PATH="$TMP/bin:$PATH" "$PROJECT_ROOT/bin/tom-pkg-defaults")" \
  "$("$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64-apple)" \
  "TOM_ROOT fixture alias supplies the image manifest"
pass "tom-pkg-defaults supports image-target manifests"

# Synthetic x86_64-only skip list is subtracted from every aarch64 set only.
mkdir -p "$TMP/lists"
cp "$PROJECT_ROOT"/install/tom-*.packages "$TMP/lists/"
printf '# synthetic skip list\njq\n' >"$TMP/lists/tom-x86_64-only.packages"
x86_pkgs=$(TOM_PKG_LISTS_DIR="$TMP/lists" "$PROJECT_ROOT/bin/tom-pkg-defaults" x86)
arm_pkgs=$(TOM_PKG_LISTS_DIR="$TMP/lists" "$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64)
apple_pkgs=$(TOM_PKG_LISTS_DIR="$TMP/lists" "$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64-apple)
assert_contains "$x86_pkgs" "jq" "x86 keeps synthetic x86_64-only package"
assert_not_contains "$arm_pkgs" "jq" "aarch64 skips synthetic x86_64-only package"
assert_not_contains "$apple_pkgs" "jq" "aarch64-apple skips synthetic x86_64-only package"
assert_not_contains "$apple_pkgs" "tom-boot-secure" "aarch64-apple skips tom-boot-secure"
pass "synthetic x86_64-only skip list and Apple boot-secure skip behave"

# x86 default set equals base package names exactly.
assert_eq "$("$PROJECT_ROOT/bin/tom-pkg-defaults" x86)" "$(names "$BASE")" "x86 defaults equal base list"
pass "x86 defaults are exactly the documented base package list"

echo
echo "S0 package list checks passed."
