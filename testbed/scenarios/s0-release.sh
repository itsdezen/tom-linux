#!/bin/bash
# S0 (release) — deterministic offline release assembly: metadata, env
# propagation, path-agnostic SHA256SUMS, Conventional Commits changelog,
# release notes template, signing seam with a gpg stub, assemble/gh-metadata,
# and reproducible fixture rebuilds. Hermetic: temp outputs, fixture inputs,
# no network and no real gpg/key material.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

RELEASE="$PROJECT_ROOT/bin/tom-release"
for f in bin/tom-release lib/tom/release.py docs/development.md \
  install/release/release-notes.md.tmpl install/release/github-release-workflow.yml; do
  assert_file "$PROJECT_ROOT/$f"
done
[[ -x $RELEASE ]] || fail "bin/tom-release must be executable"
python3 -m py_compile "$PROJECT_ROOT/lib/tom/release.py"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning "$RELEASE"
fi
out=$("$PROJECT_ROOT/bin/tom" help release)
assert_contains "$out" "Assemble deterministic offline releases" "release router help"
out=$("$RELEASE" --help)
assert_contains "$out" "gh-metadata" "release help subcommands"
pass "release tool, templates and docs are present and router-routed"

if grep -Eq '(^|[^A-Za-z_])(socket|urllib|http\.client|requests|ftplib)([^A-Za-z_]|$)' \
  "$PROJECT_ROOT/lib/tom/release.py"; then
  fail "release tool must not reference network code"
fi
if grep -RIl -E 'BEGIN [A-Z ]*PRIVATE KEY' \
  "$PROJECT_ROOT/install/release" "$PROJECT_ROOT/docs/development.md" \
  "$PROJECT_ROOT/lib/tom/release.py" "$PROJECT_ROOT/bin/tom-release" >"$TMP/keys" 2>/dev/null; then
  cat "$TMP/keys" >&2
  fail "release tooling and docs must not contain private key material"
fi
workflow=$(cat "$PROJECT_ROOT/install/release/github-release-workflow.yml")
assert_contains "$workflow" "tom-release assemble" "release workflow template assemble step"
assert_contains "$workflow" "tom-release verify-checksums" "release workflow template verify step"
assert_contains "$workflow" "gh release create" "release workflow template publish step"
assert_contains "$workflow" "TOM_SIGNING_KEY" "release workflow template signing secret name"
assert_contains "$workflow" 'test "$GITHUB_REF_NAME" = "v$(cat VERSION)"' "the workflow checks the tag"
assert_contains "$workflow" "exit 1" "the workflow stops until it has build steps"
if grep -Eq 'ghp_[A-Za-z0-9]+|github_pat_[A-Za-z0-9_]+' "$PROJECT_ROOT/install/release/github-release-workflow.yml"; then
  fail "release workflow template must not embed tokens"
fi
pass "release tooling is offline and release templates contain no keys or tokens"

# --- fixture inputs ----------------------------------------------------------
cat >"$TMP/tools.json" <<'JSON'
{
  "bash": "5.2.26",
  "git": "2.43.0",
  "python3": "3.12.4",
  "xorriso": "1.5.6"
}
JSON
cat >"$TMP/commits.json" <<'JSON'
{
  "commits": [
    {"hash": "1111111111111111111111111111111111111111", "subject": "feat(api): add endpoint", "body": ""},
    {"hash": "2222222222222222222222222222222222222222", "subject": "feat(cli)!: rename flag", "body": ""},
    {"hash": "3333333333333333333333333333333333333333", "subject": "fix(cli): handle empty input", "body": ""},
    {"hash": "4444444444444444444444444444444444444444", "subject": "fix(net): retry once", "body": ""},
    {"hash": "5555555555555555555555555555555555555555", "subject": "docs: document release flow", "body": "BREAKING CHANGE: old release docs moved\n"},
    {"hash": "6666666666666666666666666666666666666666", "subject": "perf(core): cache hashes", "body": ""},
    {"hash": "7777777777777777777777777777777777777777", "subject": "refactor: split helpers", "body": ""},
    {"hash": "8888888888888888888888888888888888888888", "subject": "test: cover changelog", "body": ""},
    {"hash": "9999999999999999999999999999999999999999", "subject": "build: pin zstd", "body": ""},
    {"hash": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "subject": "ci: add release lane", "body": ""},
    {"hash": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "subject": "chore: tidy scripts", "body": ""},
    {"hash": "cccccccccccccccccccccccccccccccccccccccc", "subject": "non conventional commit message", "body": ""}
  ]
}
JSON
mkdir -p "$TMP/art/mirror/x86_64"
printf 'iso-fixture-bytes\n' >"$TMP/art/tom.iso"
printf '{"format":1}\n' >"$TMP/art/mirror/mirror.json"
printf 'db-fixture\n' >"$TMP/art/mirror/x86_64/tom.db"
ln -s tom.db "$TMP/art/mirror/x86_64/tom.db.link"
COMMIT="0123456789abcdef0123456789abcdef01234567"
EPOCH=1700000000

# --- metadata ----------------------------------------------------------------
meta_file="$TMP/metadata.json"
out=$(env -u SOURCE_DATE_EPOCH -u TOM_RELEASE_COMMIT "$RELEASE" metadata \
  --commit "$COMMIT" --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" \
  --out "$meta_file")
assert_contains "$out" "wrote release metadata 0.1.0-dev (v0.1.0-dev)" "metadata summary"
python3 - "$meta_file" "$COMMIT" "$EPOCH" <<'PY'
import json, sys
meta = json.load(open(sys.argv[1]))
commit, epoch = sys.argv[2], int(sys.argv[3])
assert meta["format"] == 1 and meta["kind"] == "tom-release-metadata"
assert meta["version"] == "0.1.0-dev" and meta["tag"] == "v0.1.0-dev"
assert meta["name"] == "Tom 0.1.0-dev"
assert meta["commit"] == commit
assert meta["source_date_epoch"] == epoch == 1700000000
assert meta["build_date"] == "2023-11-14T22:13:20Z"
assert meta["prerelease"] is True and meta["draft"] is False
assert meta["tools_source"] == "fixture"
assert meta["tools"] == {
    "bash": {"available": True, "version": "5.2.26"},
    "git": {"available": True, "version": "2.43.0"},
    "python3": {"available": True, "version": "3.12.4"},
    "xorriso": {"available": True, "version": "1.5.6"},
}
print("ok - release metadata has deterministic version, commit, epoch, date and tool fixture")
PY
first=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/tools.json")
second=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/tools.json")
assert_eq "$first" "$second" "metadata output deterministic"
[[ $(jq -r .tag <<<"$first") == "v0.1.0-dev" ]] || fail "metadata default tag"
out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" --tag v0.1.0-dev-rc1)
[[ $(jq -r .tag <<<"$out") == "v0.1.0-dev-rc1" ]] || fail "metadata explicit tag"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/does-not-exist.json" 2>&1); then
  fail "missing tools fixture must fail"
fi
assert_contains "$out" "tools fixture not found" "missing tools fixture error"
printf 'not-json\n' >"$TMP/bad-tools.json"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/bad-tools.json" 2>&1); then
  fail "malformed tools fixture must fail"
fi
assert_contains "$out" "cannot parse tools fixture" "malformed tools fixture error"
printf '{"bash": 5}\n' >"$TMP/bad-tools2.json"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/bad-tools2.json" 2>&1); then
  fail "non-string tool version fixture must fail"
fi
assert_contains "$out" "invalid tools fixture version" "invalid tools fixture error"
probed=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" --source-date-epoch "$EPOCH")
[[ $(jq -r .tools_source <<<"$probed") == "probed" ]] || fail "probed tools source"
[[ $(jq -r '.tools.python3.available' <<<"$probed") == "true" ]] || fail "probed python3 availability"
if out=$(env -u SOURCE_DATE_EPOCH -u TOM_RELEASE_COMMIT "$RELEASE" metadata \
  --commit "$COMMIT" --tools "$TMP/tools.json" 2>&1); then
  fail "missing SOURCE_DATE_EPOCH must fail"
fi
assert_contains "$out" "missing SOURCE_DATE_EPOCH" "missing epoch error"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch nope --tools "$TMP/tools.json" 2>&1); then
  fail "non-numeric SOURCE_DATE_EPOCH must fail"
fi
assert_contains "$out" "invalid SOURCE_DATE_EPOCH: nope" "invalid epoch error"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" metadata --commit "$COMMIT" \
  --source-date-epoch -1 --tools "$TMP/tools.json" 2>&1); then
  fail "negative SOURCE_DATE_EPOCH must fail"
fi
assert_contains "$out" "must be non-negative" "negative epoch error"
mkdir -p "$TMP/emptyroot" "$TMP/badversion"
printf 'not-a-version\n' >"$TMP/badversion/VERSION"
if out=$(env -u SOURCE_DATE_EPOCH -u TOM_RELEASE_COMMIT "$RELEASE" metadata \
  --root "$TMP/emptyroot" --commit "$COMMIT" --source-date-epoch "$EPOCH" 2>&1); then
  fail "missing VERSION must fail"
fi
assert_contains "$out" "VERSION file not found" "missing VERSION error"
if out=$(env -u SOURCE_DATE_EPOCH -u TOM_RELEASE_COMMIT "$RELEASE" metadata \
  --root "$TMP/badversion" --commit "$COMMIT" --source-date-epoch "$EPOCH" 2>&1); then
  fail "invalid VERSION must fail"
fi
assert_contains "$out" "invalid VERSION" "invalid VERSION error"
pass "metadata rejects missing epochs, malformed fixtures and missing/invalid VERSION"

# --- deterministic environment propagation -----------------------------------
env_out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" env --source-date-epoch "$EPOCH")
expected_env=$(printf 'umask 022\nexport SOURCE_DATE_EPOCH=1700000000\nexport TOM_RELEASE_EPOCH=1700000000\nexport TZ=UTC\nexport LC_ALL=C\nexport LANG=C\nexport PYTHONHASHSEED=0')
assert_eq "$env_out" "$expected_env" "release env exports"
eval_out=$(env -u SOURCE_DATE_EPOCH bash -c 'eval "$("$1" env --source-date-epoch 1700000000)"; printf "%s|%s|%s|%s|%s|%s" "$SOURCE_DATE_EPOCH" "$TZ" "$LC_ALL" "$LANG" "$PYTHONHASHSEED" "$TOM_RELEASE_EPOCH"' _ "$RELEASE")
assert_eq "$eval_out" "1700000000|UTC|C|C|0|1700000000" "evaluated release env"
exec_out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  sh -c 'printf "%s|%s|%s|%s|%s|%s" "$SOURCE_DATE_EPOCH" "$TZ" "$LC_ALL" "$LANG" "$PYTHONHASHSEED" "$TOM_RELEASE_EPOCH"')
assert_eq "$exec_out" "1700000000|UTC|C|C|0|1700000000" "release exec environment"
overridden=$(SOURCE_DATE_EPOCH=99 TZ=Asia/Tokyo "$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  sh -c 'printf "%s|%s" "$SOURCE_DATE_EPOCH" "$TZ"')
assert_eq "$overridden" "1700000000|UTC" "release exec overrides inherited timestamps"
code=0
"$RELEASE" exec --source-date-epoch "$EPOCH" -- sh -c 'exit 7' >/dev/null 2>&1 || code=$?
assert_eq "$code" 7 "exec propagates the child exit code"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" exec --root "$TMP/emptyroot" -- true 2>&1); then
  fail "exec without epoch or git history must fail"
fi
assert_contains "$out" "missing SOURCE_DATE_EPOCH" "exec missing epoch error"
if out=$("$RELEASE" exec --source-date-epoch "$EPOCH" -- no-such-tom-release-command 2>&1); then
  fail "exec missing command must fail"
fi
assert_contains "$out" "command not found" "exec missing command error"
pass "release env and exec propagate deterministic environment and failures"

# --- checksums ---------------------------------------------------------------
sum_out=$("$RELEASE" checksums "$TMP/art/tom.iso" "$TMP/art/mirror")
python3 - "$TMP/art" "$sum_out" <<'PY'
import hashlib, re, sys
from pathlib import Path
root = Path(sys.argv[1])
lines = sys.argv[2].splitlines()
names = []
for line in lines:
    m = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
    assert m, line
    digest, name = m.groups()
    assert not name.startswith("/") and "/Users/" not in name and "/var/" not in name, name
    assert name in {
        "tom.iso",
        "mirror/mirror.json",
        "mirror/x86_64/tom.db",
    }, name
    assert hashlib.sha256((root / name).read_bytes()).hexdigest() == digest, name
    names.append(name)
assert names == sorted(names), names
assert names == ["mirror/mirror.json", "mirror/x86_64/tom.db", "tom.iso"], names
print("ok - checksums are sorted, path-agnostic SHA-256 entries and skip symlinks")
PY
pass "checksums command writes deterministic path-agnostic SHA256SUMS"
sum_out2=$("$RELEASE" checksums "$TMP/art/tom.iso" "$TMP/art/mirror")
assert_eq "$sum_out" "$sum_out2" "checksum output is deterministic"
out=$("$RELEASE" checksums --output "$TMP/art/SHA256SUMS" "$TMP/art/tom.iso" "$TMP/art/mirror")
assert_contains "$out" "wrote 3 checksums" "checksums output summary"
cmp -s "$TMP/art/SHA256SUMS" <(printf '%s\n' "$sum_out") || fail "checksum file differs from stdout"
mkdir -p "$TMP/sumtest/mirror"
cp "$TMP/art/mirror/mirror.json" "$TMP/sumtest/mirror/mirror.json"
out=$("$RELEASE" checksums --output "$TMP/sumtest/mirror/SHA256SUMS" "$TMP/sumtest/mirror")
assert_contains "$out" "wrote 1 checksums" "checksums excludes its own output file"
out=$("$RELEASE" verify-checksums --base-dir "$TMP/sumtest" "$TMP/sumtest/mirror/SHA256SUMS")
assert_contains "$out" "ok - verified 1 checksums" "verify-checksums success"
mkdir -p "$TMP/sumtest2/mirror"
cp "$TMP/art/mirror/mirror.json" "$TMP/sumtest2/mirror/mirror.json"
"$RELEASE" checksums --output "$TMP/sumtest2/SHA256SUMS" "$TMP/sumtest2/mirror" >/dev/null
printf 'tamper\n' >>"$TMP/sumtest2/mirror/mirror.json"
if out=$("$RELEASE" verify-checksums --base-dir "$TMP/sumtest2" "$TMP/sumtest2/SHA256SUMS" 2>&1); then
  fail "tampered checksummed file must fail verification"
fi
assert_contains "$out" "checksum mismatch: mirror/mirror.json" "tamper error"
rm "$TMP/sumtest2/mirror/mirror.json"
if out=$("$RELEASE" verify-checksums --base-dir "$TMP/sumtest2" "$TMP/sumtest2/SHA256SUMS" 2>&1); then
  fail "missing checksummed file must fail verification"
fi
assert_contains "$out" "missing or non-regular file: mirror/mirror.json" "missing file error"
printf '%064d  ../escape\n' 0 >>"$TMP/sumtest2/SHA256SUMS"
if out=$("$RELEASE" verify-checksums --base-dir "$TMP/sumtest2" "$TMP/sumtest2/SHA256SUMS" 2>&1); then
  fail "unsafe checksum path must fail verification"
fi
assert_contains "$out" "unsafe checksum entry name" "unsafe checksum path error"
mkdir -p "$TMP/dup/a" "$TMP/dup/b" "$TMP/emptydir"
printf 'a\n' >"$TMP/dup/a/same.iso"
printf 'b\n' >"$TMP/dup/b/same.iso"
if out=$("$RELEASE" checksums "$TMP/dup/a/same.iso" "$TMP/dup/b/same.iso" 2>&1); then
  fail "duplicate artifact basenames must fail checksums"
fi
assert_contains "$out" "duplicate checksum entry: same.iso" "duplicate checksum entry error"
if out=$("$RELEASE" checksums "$TMP/missing.iso" 2>&1); then
  fail "missing checksum input must fail"
fi
assert_contains "$out" "artifact not found" "missing checksum input error"
if out=$("$RELEASE" checksums "$TMP/emptydir" 2>&1); then
  fail "empty directory must fail checksums"
fi
assert_contains "$out" "no regular files found to checksum" "empty checksum directory error"
ln -s "$TMP/art/tom.iso" "$TMP/tom-link.iso"
if out=$("$RELEASE" checksums "$TMP/tom-link.iso" 2>&1); then
  fail "symlink input artifact must fail checksums"
fi
assert_contains "$out" "artifact must not be a symlink" "symlink artifact error"
pass "checksums handle directories, exclude output, reject duplicates/symlinks and verify tampering"

# --- changelog ---------------------------------------------------------------
changelog=$("$RELEASE" changelog --commits "$TMP/commits.json" --version 0.1.0-dev \
  --source-date-epoch "$EPOCH")
assert_contains "$changelog" "# Changelog" "changelog title"
assert_contains "$changelog" "## 0.1.0-dev - 2023-11-14" "changelog version heading"
python3 - "$changelog" <<'PY'
import sys
text = sys.argv[1]
order = [
    "### Breaking Changes",
    "### Features",
    "### Bug Fixes",
    "### Performance",
    "### Refactoring",
    "### Documentation",
    "### Tests",
    "### Build",
    "### CI",
    "### Styles",
    "### Chores",
    "### Reverts",
    "### Other Changes",
]
positions = [text.index(h) for h in order if h in text]
assert positions == sorted(positions), positions
features = text.split("### Features")[1].split("### ")[0]
assert "- **api:** add endpoint (1111111)" in features
assert "- **cli:** rename flag (2222222)" in features
assert features.index("**api:**") < features.index("**cli:**"), features
breaking = text.split("### Breaking Changes")[1].split("### ")[0]
assert "rename flag (2222222)" in breaking
assert "old release docs moved (5555555)" in breaking
assert "**cli:** rename flag" in breaking
fixes = text.split("### Bug Fixes")[1].split("### ")[0]
assert fixes.index("**cli:**") < fixes.index("**net:**"), fixes
assert "- non conventional commit message (ccccccc)" in text
print("ok - changelog groups categories in fixed order with scopes and breaking changes")
PY
assert_eq "$changelog" "$("$RELEASE" changelog --commits "$TMP/commits.json" \
  --version 0.1.0-dev --source-date-epoch "$EPOCH")" "changelog deterministic"
empty_log="$TMP/empty-commits.json"
printf '{"commits": []}\n' >"$empty_log"
empty_cl=$("$RELEASE" changelog --commits "$empty_log")
assert_contains "$empty_cl" "## Unreleased" "unreleased changelog heading"
assert_contains "$empty_cl" "_No changes._" "empty changelog note"
printf '{"commits": {}}\n' >"$TMP/bad-commits.json"
if out=$("$RELEASE" changelog --commits "$TMP/bad-commits.json" 2>&1); then
  fail "malformed commits fixture must fail"
fi
assert_contains "$out" "commits array" "malformed commits fixture error"
printf '{"commits":[{"hash":"nothex","subject":"feat: x"}]}\n' >"$TMP/bad-commits2.json"
if out=$("$RELEASE" changelog --commits "$TMP/bad-commits2.json" 2>&1); then
  fail "invalid commit hash must fail"
fi
assert_contains "$out" "invalid commit fixture hash" "invalid commit hash error"
if out=$("$RELEASE" changelog --commits "$TMP/commits.json" --range HEAD 2>&1); then
  fail "--commits and --range together must fail"
fi
assert_contains "$out" "mutually exclusive" "commits/range exclusivity error"
if command -v git >/dev/null 2>&1; then
  mkdir -p "$TMP/gitrepo"
  git -C "$TMP/gitrepo" init -q
  git -C "$TMP/gitrepo" config user.email tom@example.invalid
  git -C "$TMP/gitrepo" config user.name Tom
  printf 'one\n' >"$TMP/gitrepo/file"
  git -C "$TMP/gitrepo" add file
  GIT_AUTHOR_DATE="2023-11-14T00:00:00Z" GIT_COMMITTER_DATE="2023-11-14T00:00:00Z" \
    git -C "$TMP/gitrepo" commit -q -m "feat(core): first feature"
  printf 'two\n' >>"$TMP/gitrepo/file"
  git -C "$TMP/gitrepo" add file
  GIT_AUTHOR_DATE="2023-11-14T00:01:00Z" GIT_COMMITTER_DATE="2023-11-14T00:01:00Z" \
    git -C "$TMP/gitrepo" commit -q -m "fix(core): second fix"
  git_cl=$("$RELEASE" changelog --root "$TMP/gitrepo" --range HEAD)
  assert_contains "$git_cl" "- **core:** first feature" "git changelog feature"
  assert_contains "$git_cl" "- **core:** second fix" "git changelog fix"
fi
pass "changelog handles fixtures, local git ranges, breaking changes and malformed inputs"

# --- notes template ----------------------------------------------------------
changelog_file="$TMP/CHANGELOG.md"
printf '%s\n' "$changelog" >"$changelog_file"
notes=$("$RELEASE" notes --metadata "$meta_file" --changelog "$changelog_file" \
  --checksums "$TMP/art/SHA256SUMS")
assert_contains "$notes" "# Tom 0.1.0-dev (v0.1.0-dev)" "notes heading"
assert_contains "$notes" 'Build date: `2023-11-14T22:13:20Z`' "notes build date"
assert_contains "$notes" "### Features" "notes changelog sections"
assert_contains "$notes" 'tom.iso` - sha256' "notes artifact checksum"
assert_contains "$notes" "SHA256SUMS.sig" "notes signing instructions"
cat >"$TMP/custom.tmpl" <<'EOF'
{{version}}|{{tag}}|{{short_commit}}|{{prerelease}}|{{source_date_epoch}}
{{summary}}
{{changelog}}
{{artifacts}}
EOF
custom=$("$RELEASE" notes --metadata "$meta_file" --changelog "$changelog_file" \
  --checksums "$TMP/art/SHA256SUMS" --template "$TMP/custom.tmpl")
assert_contains "$custom" "0.1.0-dev|v0.1.0-dev|0123456|true|1700000000" "custom template fields"
printf '{{bogus}}\n' >"$TMP/bad.tmpl"
if out=$("$RELEASE" notes --metadata "$meta_file" --template "$TMP/bad.tmpl" 2>&1); then
  fail "unknown template placeholder must fail"
fi
assert_contains "$out" "unknown release-notes template placeholder: {{bogus}}" "unknown placeholder error"
printf '{{bad-key}}\n' >"$TMP/bad2.tmpl"
if out=$("$RELEASE" notes --metadata "$meta_file" --template "$TMP/bad2.tmpl" 2>&1); then
  fail "malformed template placeholder must fail"
fi
assert_contains "$out" "malformed release-notes template placeholder" "malformed placeholder error"
if out=$("$RELEASE" notes --metadata "$TMP/missing.json" 2>&1); then
  fail "missing metadata must fail notes"
fi
assert_contains "$out" "metadata file not found" "missing metadata error"
printf '{}\n' >"$TMP/badmeta.json"
if out=$("$RELEASE" notes --metadata "$TMP/badmeta.json" 2>&1); then
  fail "invalid metadata must fail notes"
fi
assert_contains "$out" "not a format 1 Tom release metadata" "invalid metadata error"
pass "release notes render the shipped template, artifacts and validate placeholders"

# --- signing seam (stub gpg only) --------------------------------------------
mkdir -p "$TMP/bin"
GPG_LOG="$TMP/gpg.log"
: >"$GPG_LOG"
cat >"$TMP/bin/gpg" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$GPG_LOG"
out=""
prev=""
for arg in "\$@"; do
  if [[ \$prev == "--output" ]]; then out=\$arg; fi
  prev=\$arg
done
if [[ -n \${TOM_TEST_GPG_FAIL:-} ]]; then
  printf 'fixture gpg failure\n' >&2
  exit 2
fi
if [[ -n \${TOM_TEST_GPG_NOSIG:-} ]]; then
  exit 0
fi
if [[ -n \$out ]]; then
  printf -- '-----BEGIN PGP SIGNATURE-----\nfixture\n-----END PGP SIGNATURE-----\n' >"\$out"
fi
SH
chmod +x "$TMP/bin/gpg"
printf 'payload\n' >"$TMP/sign.iso"
out=$(PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" \
  "$RELEASE" sign --key TESTKEY "$TMP/sign.iso" "$TMP/art/tom.iso")
assert_contains "$out" "signed" "sign summary"
assert_file "$TMP/sign.iso.sig"
assert_file "$TMP/art/tom.iso.sig"
assert_contains "$(cat "$GPG_LOG")" "--batch --yes --local-user TESTKEY --detach-sign --output $TMP/sign.iso.sig $TMP/sign.iso" "gpg stub args"
: >"$GPG_LOG"
PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" \
  "$RELEASE" sign --key TESTKEY --armor "$TMP/sign.iso" >/dev/null
assert_contains "$(cat "$GPG_LOG")" "--detach-sign --armor --output" "gpg armor flag"
if out=$(env -u TOM_RELEASE_SIGN_KEY PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" \
  "$RELEASE" sign "$TMP/sign.iso" 2>&1); then
  fail "signing without a key must fail"
fi
assert_contains "$out" "signing requires a key" "missing signing key error"
if out=$(TOM_GPG="$TMP/no-gpg" "$RELEASE" sign --key TESTKEY "$TMP/sign.iso" 2>&1); then
  fail "missing gpg must fail signing"
fi
assert_contains "$out" "gpg not found for signing (tried $TMP/no-gpg)" "missing gpg error"
if out=$(PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" \
  "$RELEASE" sign --key TESTKEY "$TMP/no-such-file" 2>&1); then
  fail "missing input file must fail signing"
fi
assert_contains "$out" "cannot sign missing file" "missing signing input error"
if out=$(PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" TOM_TEST_GPG_FAIL=1 \
  "$RELEASE" sign --key TESTKEY "$TMP/sign.iso" 2>&1); then
  fail "gpg failure must fail signing"
fi
assert_contains "$out" "gpg failed to sign sign.iso: fixture gpg failure" "gpg failure error"
[[ ! -e $TMP/sign.iso.sig ]] || fail "failed signing must not leave a signature"
if out=$(PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" TOM_TEST_GPG_NOSIG=1 \
  "$RELEASE" sign --key TESTKEY "$TMP/sign.iso" 2>&1); then
  fail "missing signature output must fail signing"
fi
assert_contains "$out" "gpg did not create signature for sign.iso" "missing signature output error"
pass "signing seam calls gpg with detached output and reports key/gpg/failure errors"

# --- assemble and GitHub metadata --------------------------------------------
out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/out1" \
  --artifact "$TMP/art/tom.iso" --artifact "$TMP/art/mirror" \
  --commit "$COMMIT" --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" \
  --commits "$TMP/commits.json")
assert_contains "$out" "assembled release 0.1.0-dev (v0.1.0-dev)" "assemble summary"
for f in metadata.json CHANGELOG.md RELEASE-NOTES.md SHA256SUMS tom.iso \
  mirror/mirror.json mirror/x86_64/tom.db; do
  assert_file "$TMP/out1/$f"
done
python3 - "$TMP/out1" "$TMP/metadata.json" <<'PY'
import hashlib, json, re, sys
from pathlib import Path
out = Path(sys.argv[1])
assert (out / "metadata.json").read_text() == Path(sys.argv[2]).read_text()
lines = (out / "SHA256SUMS").read_text().splitlines()
names = []
for line in lines:
    m = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
    assert m, line
    digest, name = m.groups()
    assert not name.startswith("/") and ".." not in Path(name).parts, name
    assert hashlib.sha256((out / name).read_bytes()).hexdigest() == digest, name
    names.append(name)
assert names == sorted(names)
expected = {
    "CHANGELOG.md",
    "RELEASE-NOTES.md",
    "metadata.json",
    "mirror/mirror.json",
    "mirror/x86_64/tom.db",
    "tom.iso",
}
assert set(names) == expected, (names, expected)
notes = (out / "RELEASE-NOTES.md").read_text()
assert "### Breaking Changes" in notes and "### Features" in notes
assert "tom.iso` - sha256" in notes and "`mirror/` - directory tree" in notes
print("ok - assembled release contains metadata, changelog, notes, artifacts and path-agnostic SHA256SUMS")
PY
out=$("$RELEASE" verify-checksums "$TMP/out1/SHA256SUMS")
assert_contains "$out" "ok - verified 6 checksums" "assembled checksums verify"
env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/out2" \
  --artifact "$TMP/art/tom.iso" --artifact "$TMP/art/mirror" \
  --commit "$COMMIT" --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" \
  --commits "$TMP/commits.json" >/dev/null
diff -r "$TMP/out1" "$TMP/out2" >/dev/null || fail "two fixture release assembles must be identical"
python3 - "$TMP/out1" "$EPOCH" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
epoch = int(sys.argv[2])
for path in [root, *root.rglob("*")]:
    if path.is_symlink():
        continue
    assert int(path.stat().st_mtime) == epoch, (path, path.stat().st_mtime)
print("ok - assembled release mtimes are normalized to SOURCE_DATE_EPOCH")
PY
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/out1" \
  --artifact "$TMP/art/tom.iso" --commit "$COMMIT" --source-date-epoch "$EPOCH" \
  --tools "$TMP/tools.json" --commits "$TMP/commits.json" 2>&1); then
  fail "assemble must refuse a non-empty output without --force"
fi
assert_contains "$out" "refusing to overwrite non-empty release directory" "non-empty release refusal"
env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/out1" --force \
  --artifact "$TMP/art/tom.iso" --commit "$COMMIT" --source-date-epoch "$EPOCH" \
  --tools "$TMP/tools.json" --commits "$TMP/commits.json" >/dev/null
[[ -f $TMP/out1/CHANGELOG.md ]] || fail "--force replace must produce a complete release"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/bad-out" \
  --commit "$COMMIT" --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" \
  --commits "$TMP/commits.json" 2>&1); then
  fail "assemble without artifacts must fail"
fi
assert_contains "$out" "provide at least one --artifact" "missing artifacts error"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/bad-out" \
  --artifact "$TMP/no.iso" --commit "$COMMIT" --source-date-epoch "$EPOCH" \
  --tools "$TMP/tools.json" --commits "$TMP/commits.json" 2>&1); then
  fail "assemble with missing artifact must fail"
fi
assert_contains "$out" "artifact not found" "missing assemble artifact error"
printf 'x\n' >"$TMP/metadata.json.artifact"
mkdir -p "$TMP/reserved"
printf 'x\n' >"$TMP/reserved/metadata.json"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/bad-out" \
  --artifact "$TMP/reserved/metadata.json" --commit "$COMMIT" \
  --source-date-epoch "$EPOCH" --tools "$TMP/tools.json" --commits "$TMP/commits.json" 2>&1); then
  fail "reserved artifact name must fail"
fi
assert_contains "$out" "collides with generated release file" "reserved artifact name error"
: >"$GPG_LOG"
PATH="$TMP/bin:$PATH" TOM_GPG="$TMP/bin/gpg" \
  env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --out "$TMP/signed-out" --force \
  --artifact "$TMP/art/tom.iso" --commit "$COMMIT" --source-date-epoch "$EPOCH" \
  --tools "$TMP/tools.json" --commits "$TMP/commits.json" \
  --sign-key TESTKEY >"$TMP/signed.log"
assert_contains "$(cat "$TMP/signed.log")" "signed" "signed assemble summary"
assert_file "$TMP/signed-out/SHA256SUMS.sig"
assert_contains "$(cat "$GPG_LOG")" "--local-user TESTKEY --detach-sign --output" "signed assemble gpg args"
assert_contains "$(cat "$GPG_LOG")" "SHA256SUMS.sig" "signed assemble signs SHA256SUMS"
"$RELEASE" verify-checksums "$TMP/signed-out/SHA256SUMS" >/dev/null
pass "assemble replaces safely, rejects bad artifacts and signs SHA256SUMS via stub gpg"

gh=$(env -u SOURCE_DATE_EPOCH "$RELEASE" gh-metadata --release-dir "$TMP/out2")
python3 - "$gh" "$TMP/out2" <<'PY'
import hashlib, json, sys
from pathlib import Path
data = json.loads(sys.argv[1])
out = Path(sys.argv[2])
assert data["format"] == 1 and data["kind"] == "tom-github-release"
assert data["tag_name"] == "v0.1.0-dev"
assert data["name"] == "Tom 0.1.0-dev"
assert data["target_commitish"] == "0123456789abcdef0123456789abcdef01234567"
assert data["draft"] is False and data["prerelease"] is True
assert data["body"] == (out / "RELEASE-NOTES.md").read_text()
names = [asset["name"] for asset in data["assets"]]
assert names == sorted(names)
assert "tom.iso" in names and "SHA256SUMS" in names and "metadata.json" in names, names
assert "RELEASE-NOTES.md" not in names
for asset in data["assets"]:
    path = out / asset["name"]
    assert hashlib.sha256(path.read_bytes()).hexdigest() == asset["sha256"]
    assert path.stat().st_size == asset["size"]
print("ok - GitHub release metadata has tag, body, asset hashes and prerelease flag")
PY
gh2=$(env -u SOURCE_DATE_EPOCH "$RELEASE" gh-metadata --release-dir "$TMP/out2")
assert_eq "$gh" "$gh2" "GitHub release metadata deterministic"
out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" gh-metadata --release-dir "$TMP/out2" \
  --out "$TMP/github-release.json")
assert_contains "$out" "wrote GitHub release metadata for v0.1.0-dev" "gh-metadata --out summary"
cmp -s "$TMP/github-release.json" <(printf '%s\n' "$gh") || fail "gh-metadata --out differs from stdout"
cp -R "$TMP/out2" "$TMP/tampered"
printf 'tamper\n' >>"$TMP/tampered/tom.iso"
if out=$(env -u SOURCE_DATE_EPOCH "$RELEASE" gh-metadata --release-dir "$TMP/tampered" 2>&1); then
  fail "gh-metadata must reject a tampered release directory"
fi
assert_contains "$out" "checksum verification failed" "tampered release gh-metadata error"
if out=$("$RELEASE" gh-metadata --release-dir "$TMP/no-release" 2>&1); then
  fail "missing release directory must fail gh-metadata"
fi
assert_contains "$out" "release directory not found" "missing release directory error"
pass "gh-metadata emits deterministic offline GitHub release JSON and verifies checksums"

# GitHub takes no file of 2 GiB: a real ISO has to be split.
mkdir -p "$TMP/big"
printf '%0250d' 7 >"$TMP/big/tom.iso"
(cd "$TMP/big" && python3 -c 'import hashlib; print(hashlib.sha256(open("tom.iso", "rb").read()).hexdigest() + "  tom.iso")' >tom.iso.sha256)
assemble_big() {
  env -u SOURCE_DATE_EPOCH "$RELEASE" assemble --root "${ASSEMBLE_ROOT:-$PROJECT_ROOT}" \
    --out "$TMP/split" --force --artifact "$TMP/big/tom.iso" \
    --artifact "$TMP/big/tom.iso.sha256" --commit "$COMMIT" --source-date-epoch "$EPOCH" \
    --tools "$TMP/tools.json" --commits "$TMP/commits.json" "$@" 2>&1
}
keyroot="$TMP/keyring-root"
mkdir -p "$keyroot/packages/tom-keyring" "$keyroot/install/release"
cp "$PROJECT_ROOT/VERSION" "$keyroot/VERSION"
cp "$PROJECT_ROOT/install/release/release-notes.md.tmpl" "$keyroot/install/release/"
python3 - "$keyroot/packages/tom-keyring/tom.gpg" <<'PYKEY'
import sys
uid = b"Tom Development <replace-before-release@example.invalid>"
open(sys.argv[1], "wb").write(bytes([0xC0 | 13, len(uid)]) + uid)
PYKEY
assemble_big --split-size 100 >/dev/null
assert_contains "$(ASSEMBLE_ROOT="$keyroot" assemble_big --split-size 100)" "holds the development key" "a prerelease with the development key is allowed, but says so"
assemble_big --split-size 100 >/dev/null
assert_eq "$(cd "$TMP/split" && printf '%s ' tom.iso*)" "tom.iso.part01 tom.iso.part02 tom.iso.part03 tom.iso.sha256 " "the parts replace the file"
cat "$TMP/split"/tom.iso.part* | cmp - "$TMP/big/tom.iso" || fail "the parts must join to the file"
cmp "$TMP/split/tom.iso.sha256" "$TMP/big/tom.iso.sha256" || fail "the sum of the whole file stays"
assert_contains "$("$RELEASE" verify-checksums "$TMP/split/SHA256SUMS")" "verified 7 checksums" "the parts have checksums"
assert_contains "$(cat "$TMP/split/RELEASE-NOTES.md")" 'cat tom.iso.part* > tom.iso && sha256sum -c tom.iso.sha256' "the notes say how to join them"
assert_contains "$("$RELEASE" gh-metadata --release-dir "$TMP/split" | jq -r '.assets[].name')" "tom.iso.part03" "the parts are uploaded"
assemble_big --split-size 1K >/dev/null
assert_file "$TMP/split/tom.iso"
if out=$(assemble_big --split-size 1T); then fail "an unknown unit must fail"; fi
assert_contains "$out" "invalid size: 1T" "invalid size"
printf '%064d  tom.iso\n' 0 >"$TMP/big/tom.iso.sha256"
if out=$(assemble_big --split-size 100); then fail "a wrong sum must fail"; fi
assert_contains "$out" "tom.iso.sha256 does not match tom.iso" "a wrong sum beside the file"
python3 - "$PROJECT_ROOT" "$TMP/split" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import argparse, release
args = argparse.Namespace(release_dir=sys.argv[2], out=None)
for limit, text in (("GITHUB_ASSET_LIMIT", "2 GiB or more"), ("GITHUB_BODY_LIMIT", "shorter --range")):
    kept = getattr(release, limit)
    setattr(release, limit, 20)
    try:
        release.cmd_gh_metadata(args)
        sys.exit(f"{limit} is not checked")
    except release.ReleaseError as exc:
        assert text in str(exc), exc
    setattr(release, limit, kept)
PY
pass "large artifacts are split, and what GitHub would refuse is refused before the upload"

# --- reproducible fixture builders through release env -----------------------
tom_fixture_write_spec "$TMP/spec.json"
unset SOURCE_DATE_EPOCH
"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo-a/repo" --name tom >/dev/null
"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-repo-build" --fixture "$TMP/spec.json" \
  --repo-dir "$TMP/repo-b/repo" --name tom >/dev/null
repo_sums_a=$("$RELEASE" checksums "$TMP/repo-a/repo")
repo_sums_b=$("$RELEASE" checksums "$TMP/repo-b/repo")
assert_eq "$repo_sums_a" "$repo_sums_b" "repository fixture builds identical via release exec"

"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" \
  --output "$TMP/mirror" --platform aarch64 >/dev/null
if [[ $(jq -r .source_date_epoch "$TMP/mirror/mirror.json") != "$EPOCH" ]]; then
  fail "mirror build through release exec must receive SOURCE_DATE_EPOCH"
fi
"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/root-a/root" --fixture \
  --mirror "$TMP/mirror" --platform aarch64 --user alice >/dev/null
"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/root-b/root" --fixture \
  --mirror "$TMP/mirror" --platform aarch64 --user alice >/dev/null
root_sums_a=$("$RELEASE" checksums "$TMP/root-a/root")
root_sums_b=$("$RELEASE" checksums "$TMP/root-b/root")
assert_eq "$root_sums_a" "$root_sums_b" "root fixture builds identical via release exec"
python3 - "$TMP/root-a/root" "$EPOCH" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
epoch = int(sys.argv[2])
manifest = root / "etc/tom/image-build.json"
assert manifest.is_file()
assert int(manifest.stat().st_mtime) == epoch, manifest.stat().st_mtime
print("ok - root fixture build receives SOURCE_DATE_EPOCH through release exec")
PY
unset SOURCE_DATE_EPOCH
"$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/root-flag/root" --fixture \
  --mirror "$TMP/mirror" --platform aarch64 --user alice \
  --source-date-epoch "$EPOCH" >/dev/null
root_sums_flag=$("$RELEASE" checksums "$TMP/root-flag/root")
assert_eq "$root_sums_a" "$root_sums_flag" "root --source-date-epoch flag matches env build"

"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root-a/root" \
  --mirror "$TMP/mirror" --output "$TMP/iso-a/out" --fixture >/dev/null
"$RELEASE" exec --source-date-epoch "$EPOCH" -- \
  "$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root-b/root" \
  --mirror "$TMP/mirror" --output "$TMP/iso-b/out" --fixture >/dev/null
iso_sums_a=$("$RELEASE" checksums "$TMP/iso-a/out/iso")
iso_sums_b=$("$RELEASE" checksums "$TMP/iso-b/out/iso")
assert_eq "$iso_sums_a" "$iso_sums_b" "ISO fixture builds identical via release exec"
"$PROJECT_ROOT/bin/tom-iso-build" --verify "$TMP/iso-a/out" >/dev/null
pass "repo, root and ISO fixture builds are deterministic via release env and --source-date-epoch"

printf '\nS0 release checks passed.\n'
