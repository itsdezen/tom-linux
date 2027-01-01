#!/bin/bash
# S0 (CLI) — metadata-driven tom router: routing, help, hidden commands, metadata.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

TOM="$PROJECT_ROOT/bin/tom"
version=$(tr -d '[:space:]' <"$PROJECT_ROOT/VERSION")

out=$("$TOM" version)
assert_eq "$out" "tom $version" "tom version output"
assert_eq "$("$TOM" --version)" "tom $version" "tom --version output"
assert_eq "$("$TOM" -V)" "tom $version" "tom -V output"

out=$("$TOM" help)
assert_contains "$out" "Usage:" "root help"
assert_contains "$out" "version" "root help lists version"
assert_contains "$out" "Print the Tom version" "root help includes metadata summary"
assert_contains "$out" "release" "root help lists release"

# Every shipped command carries complete metadata and resolves through help.
python3 - "$PROJECT_ROOT" <<'PYCLI'
import re, subprocess, sys
from pathlib import Path
root = Path(sys.argv[1])
for script in sorted((root / "bin").glob("tom*")):
    text = script.read_text()
    assert re.search(r"^# tom:summary=", text, re.M), f"missing summary: {script.name}"
    assert re.search(r"^# tom:args=", text, re.M), f"missing args metadata: {script.name}"
    if not re.search(r"^# tom:hidden=true$", text, re.M):
        assert re.search(r"^# tom:examples=", text, re.M), f"missing examples metadata: {script.name}"
    if script.name == "tom":
        continue
    route = script.name[len("tom-"):]
    words = route.split("-", 1)
    proc = subprocess.run([str(root / "bin/tom"), "help", *words], capture_output=True, text=True)
    assert proc.returncode == 0 and "Usage:" in proc.stdout, (script.name, proc.returncode, proc.stdout, proc.stderr)
print("ok - every bin/tom* script has summary/args (and visible examples) metadata and resolves through tom help")
PYCLI

# Public and hidden-only families are discoverable when asked, while hidden
# commands stay out of root help.
out=$("$TOM" help pkg)
assert_contains "$out" "pkg add" "hidden-only pkg family listed by tom help pkg"
assert_contains "$out" "pkg defaults" "hidden-only pkg family lists defaults"
out=$("$TOM" help repo)
assert_contains "$out" "repo build" "hidden-only repo family listed by tom help repo"
out=$("$TOM" help boot)
assert_contains "$out" "boot chain" "hidden-only boot family listed by tom help boot"
out=$("$TOM" help release)
assert_contains "$out" "tom release metadata" "release help includes examples"
out=$("$TOM" help catalog)
assert_contains "$out" "Open the Install Software window" "catalog top-level help"
assert_contains "$out" "catalog install" "catalog help also lists subcommands"
out=$("$TOM" help modules)
assert_contains "$out" "modules list" "modules help also lists subcommands"
out=$("$TOM" help welcome)
assert_contains "$out" "welcome record" "welcome help also lists subcommands"
out=$("$TOM" help help)
assert_contains "$out" "help-diagnostics" "help family lists its diagnostic command"
out=$("$TOM" help hw platform)
assert_contains "$out" "Usage:" "hw platform help resolves"
assert_contains "$out" "tom hw platform" "hw platform usage route"
out=$("$TOM" help-show --help)
assert_contains "$out" "Usage:" "help-show --help uses its route"
assert_contains "$out" "tom help-show" "help-show route is not mis-split as help show"

assert_cmd_fails "unknown top-level command fails" "$TOM" not-a-command

# Exercise routing against a synthetic command directory so the test proves the
# router is metadata-driven rather than hardcoding built-in commands.
mkdir -p "$TMP/bin"
cp "$TOM" "$PROJECT_ROOT/bin/tom-version" "$TMP/bin/"
chmod +x "$TMP/bin/tom" "$TMP/bin/tom-version"
printf '9.9.9-test\n' >"$TMP/VERSION"

cat >"$TMP/bin/tom-demo-greet" <<'EOF'
#!/bin/bash
# tom:summary=Greet a name
# tom:args=<name>...
# tom:examples=tom demo greet ada | tom demo greet "Ada Lovelace"
echo "hello $*"
EOF
cat >"$TMP/bin/tom-demo-secret" <<'EOF'
#!/bin/bash
# tom:summary=Hidden test command
# tom:hidden=true
echo "secret ok"
EOF
cat >"$TMP/bin/tom-ping" <<'EOF'
#!/bin/bash
# tom:summary=Ping a top-level command
echo "pong"
EOF
cat >"$TMP/bin/tom-solo-secret" <<'EOF'
#!/bin/bash
# tom:summary=Solo hidden command
# tom:hidden=true
echo "solo ok"
EOF
cat >"$TMP/bin/tom-demo-ignored" <<'EOF'
#!/bin/bash
# tom:summary=Must not be routed because it is not executable
echo "ignored"
EOF
chmod +x "$TMP/bin/tom-demo-greet" "$TMP/bin/tom-demo-secret" "$TMP/bin/tom-ping" "$TMP/bin/tom-solo-secret"

assert_eq "$("$TMP/bin/tom" version)" "tom 9.9.9-test" "temp router version"

out=$("$TMP/bin/tom" help)
assert_contains "$out" "demo greet" "temp root help lists group route"
assert_contains "$out" "Greet a name" "temp root help reads metadata summary"
assert_contains "$out" "ping" "temp root help lists top-level route"
assert_not_contains "$out" "demo secret" "temp root help hides hidden route"
assert_not_contains "$out" "demo ignored" "temp root help ignores non-executable route"

out=$("$TMP/bin/tom" demo)
assert_contains "$out" "tom demo <command>" "temp group help usage"
assert_contains "$out" "demo greet" "temp group help lists command"
assert_not_contains "$out" "demo secret" "temp group help hides hidden command"

out=$("$TMP/bin/tom" help solo)
assert_contains "$out" "solo secret" "hidden-only group help lists its command"
assert_contains "$out" "Solo hidden command" "hidden-only group help includes metadata summary"
out=$("$TMP/bin/tom" help)
assert_not_contains "$out" "solo secret" "root help still hides hidden-only group"
assert_not_contains "$out" "secret" "root help hides hidden commands"

assert_eq "$("$TMP/bin/tom" demo greet Ada Lovelace)" "hello Ada Lovelace" "routes group verb with args"
assert_eq "$("$TMP/bin/tom" ping)" "pong" "routes top-level command"
assert_eq "$("$TMP/bin/tom" demo secret)" "secret ok" "hidden command remains routable"

out=$("$TMP/bin/tom" help demo greet)
assert_contains "$out" "tom demo greet <name>..." "help command prints usage from metadata"
assert_contains "$out" "tom demo greet \"Ada Lovelace\"" "help command prints examples from metadata"

out=$("$TMP/bin/tom" demo greet --help)
assert_contains "$out" "Usage:" "route --help prints usage"
assert_not_contains "$out" "hello" "route --help does not execute command"

assert_cmd_fails "non-executable command is not routed" "$TMP/bin/tom" demo ignored
assert_cmd_fails "unknown route fails cleanly" "$TMP/bin/tom" demo nope
assert_cmd_fails "unknown verb in existing group fails" "$TMP/bin/tom" demo not-a-verb

echo
echo "CLI router checks passed."
