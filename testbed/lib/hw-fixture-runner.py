#!/usr/bin/env python3
"""Fixture runner for Tom hardware predicates and platform detection.

Builds temporary fixture worlds from testbed/fixtures/hardware/*.json and runs
the real bin/tom-hw-* commands against them with fixture root environment
variables. Hermetic: only temp directories are written; no network, no host
paths are read by the commands under test.
"""

import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / "bin"
FIXTURES = ROOT / "testbed" / "fixtures" / "hardware"
REAL_STAT = shutil.which("stat") or "/usr/bin/stat"


def slug(name):
    return re.sub(r"[^A-Za-z0-9_.-]+", "-", name).strip("-")


def write_executable(path, body):
    if not body.startswith("#!"):
        body = "#!/bin/bash\n" + body
    path.write_text(body)
    path.chmod(0o755)


def write_value(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(value, list):
        path.write_bytes(b"".join(token.encode() + b"\0" for token in value))
    else:
        path.write_text(value)


def write_pci(world, entries):
    for entry in entries:
        bdf = entry.get("bdf", "0000:01:00.0")
        device_dir = world / "sys" / "bus" / "pci" / "devices" / bdf
        device_dir.mkdir(parents=True, exist_ok=True)
        for key in ("vendor", "device", "class", "boot_vga"):
            if key in entry:
                (device_dir / key).write_text(entry[key] + "\n")
        driver = entry.get("driver")
        if driver:
            os.symlink(f"../../../pci/drivers/{driver}", device_dir / "driver")


def write_acpi(world, entries):
    for entry in entries:
        if isinstance(entry, dict):
            name = entry["name"]
            status = entry.get("status")
        else:
            name, status = entry, None
        device_dir = world / "sys" / "bus" / "acpi" / "devices" / name
        device_dir.mkdir(parents=True, exist_ok=True)
        if status is not None:
            (device_dir / "status").write_text(str(status) + "\n")


def build_world(root, case):
    arch = case.get("arch", "aarch64")
    root.mkdir(parents=True, exist_ok=True)
    (root / "bin").mkdir()
    (root / "proc").mkdir()
    (root / "sys").mkdir()
    (root / "image").mkdir()
    (root / "host").mkdir()
    (root / "run" / "udev" / "data").mkdir(parents=True)
    (root / "dev").mkdir()
    (root / "home").mkdir()
    (root / "usr" / "share" / "vulkan" / "icd.d").mkdir(parents=True)
    (root / "usr" / "share" / "tom" / "platform").mkdir(parents=True)

    write_executable(
        root / "bin" / "uname",
        f"#!/bin/bash\n"
        f"if [[ ${{1:-}} == -m ]]; then printf '%s\\n' {arch}; exit 0; fi\n"
        f"exec /usr/bin/uname \"$@\"\n",
    )

    if "proc_compatible" in case:
        write_value(root / "proc" / "device-tree" / "compatible", case["proc_compatible"])
    if "sys_compatible" in case:
        write_value(root / "sys" / "firmware" / "devicetree" / "base" / "compatible", case["sys_compatible"])
    if case.get("uefi"):
        (root / "sys" / "firmware" / "efi").mkdir(parents=True, exist_ok=True)
    write_pci(root, case.get("pci", []))
    write_acpi(root, case.get("acpi", []))

    for rel in case.get("dirs", []):
        (root / rel).mkdir(parents=True, exist_ok=True)
    for rel, value in case.get("files", {}).items():
        if isinstance(value, str):
            value = value.replace("{root}", str(root))
        elif isinstance(value, list):
            value = [token.replace("{root}", str(root)) for token in value]
        write_value(root / rel, value)
    for rel, target in case.get("symlinks", {}).items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(target, str):
            target = target.replace("{root}", str(root))
        os.symlink(target, path)
    for rel, hexdata in case.get("binary_files", {}).items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(bytes.fromhex(hexdata))
    for rel, content in case.get("executables", {}).items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        write_executable(path, content)
    for cmd, spec in case.get("stub_outputs", {}).items():
        status = spec.get("status", 0)
        stdout = spec.get("stdout", "")
        write_executable(
            root / "bin" / cmd,
            f"#!/bin/bash\nprintf '%s' {shlex.quote(stdout)}\nexit {status}\n",
        )
    for cmd, body in case.get("stub_scripts", {}).items():
        write_executable(root / "bin" / cmd, body)


def base_env(root):
    return {
        "PATH": f"{root}/bin:{BIN}:/usr/bin:/bin",
        "HOME": str(root / "home"),
        "LC_ALL": "C",
        "TOM_PROC_ROOT": str(root / "proc"),
        "TOM_SYS_ROOT": str(root / "sys"),
        "TOM_IMAGE_ROOT": str(root / "image"),
        "TOM_UDEV_DATA_PATH": str(root / "run" / "udev" / "data"),
        "TOM_DEV_PATH": str(root / "dev"),
        "TOM_VULKAN_ICD_DIR": str(root / "usr" / "share" / "vulkan" / "icd.d"),
        "TOM_PLATFORM_DIR": str(root / "usr" / "share" / "tom" / "platform"),
    }


def apply_env(env, case, root):
    for key in case.get("env_unset", []):
        env.pop(key, None)
    for key, value in case.get("env", {}).items():
        env[key] = str(value).replace("{root}", str(root))


def setup_image_world(root, case):
    image_dir = root / "image" / "var" / "lib" / "tom" / "image"
    image_dir.mkdir(parents=True, exist_ok=True)
    image_dir.chmod(int(case.get("image_dir_bits", "0755"), 8))
    if case.get("systemd_run"):
        (root / "image" / "run" / "systemd" / "system").mkdir(parents=True, exist_ok=True)

    pid1 = case.get("pid1", "none")
    if pid1 != "none":
        proc1 = root / "proc" / "1"
        proc1.mkdir(parents=True, exist_ok=True)
        (proc1 / "comm").write_text(case.get("pid1_comm", "systemd") + "\n")
        if pid1 == "chroot":
            os.symlink("../../host", proc1 / "root")
        elif pid1 == "own":
            os.symlink("../../image", proc1 / "root")
        elif pid1 == "hidden":
            pass
        else:
            raise ValueError(f"unknown pid1 mode: {pid1}")

    manifest = case.get("manifest")
    if manifest is not None:
        target = image_dir / "target"
        mode = case.get("manifest_mode", "file")
        if mode == "file":
            target.write_text(manifest)
            target.chmod(int(case.get("manifest_mode_bits", "0644"), 8))
        elif mode == "symlink":
            real = image_dir / "real-target"
            real.write_text(manifest)
            real.chmod(0o644)
            os.symlink("real-target", target)
        elif mode == "dangling":
            os.symlink("missing", target)
        elif mode == "directory":
            target.mkdir()
        else:
            raise ValueError(f"unknown manifest mode: {mode}")
        if case.get("manifest_retired"):
            target.rename(image_dir / "target.booted")

    override = case.get("manifest_stat_override")
    if override:
        write_executable(
            root / "bin" / "stat",
            f"#!/bin/bash\n"
            f"for arg in \"$@\"; do\n"
            f"  if [[ $arg == */var/lib/tom/image/target ]]; then printf '%s\\n' {shlex.quote(override)}; exit 0; fi\n"
            f"done\n"
            f"exec {REAL_STAT} \"$@\"\n",
        )


def run_command(argv, env):
    return subprocess.run(argv, env=env, text=True, capture_output=True)


def check_platform_cases():
    data = json.loads((FIXTURES / "platform-cases.json").read_text())
    failures = []
    counts = {}
    with tempfile.TemporaryDirectory(prefix="tom-hw-platform-") as tmp:
        tmp_path = Path(tmp)
        for index, case in enumerate(data["platform_cases"]):
            root = tmp_path / slug(case["name"])
            build_world(root, case)
            env = base_env(root)
            apply_env(env, case, root)
            proc = run_command([str(BIN / "tom-hw-platform")], env)
            expected = case.get("expected")
            error = case.get("error")
            if expected is not None:
                counts["platform"] = counts.get("platform", 0) + 1
                if proc.returncode != 0 or proc.stdout.strip() != expected:
                    failures.append(
                        f"platform case {case['name']}: expected {expected!r}, "
                        f"got status={proc.returncode} stdout={proc.stdout!r} stderr={proc.stderr!r}"
                    )
            else:
                counts["contradiction"] = counts.get("contradiction", 0) + 1
                if proc.returncode == 0 or error not in proc.stderr:
                    failures.append(
                        f"platform case {case['name']}: expected failure containing {error!r}, "
                        f"got status={proc.returncode} stdout={proc.stdout!r} stderr={proc.stderr!r}"
                    )

        for case in data["image_manifest_cases"]:
            root = tmp_path / ("image-" + slug(case["name"]))
            build_world(root, case)
            setup_image_world(root, case)
            env = base_env(root)
            apply_env(env, case, root)
            proc = run_command([str(BIN / "tom-hw-platform")], env)
            expected = case.get("expected")
            error = case.get("error")
            if expected is not None:
                counts["image"] = counts.get("image", 0) + 1
                if proc.returncode != 0 or proc.stdout.strip() != expected:
                    failures.append(
                        f"image-manifest case {case['name']}: expected {expected!r}, "
                        f"got status={proc.returncode} stdout={proc.stdout!r} stderr={proc.stderr!r}"
                    )
            else:
                counts["image_error"] = counts.get("image_error", 0) + 1
                if proc.returncode == 0 or error not in proc.stderr:
                    failures.append(
                        f"image-manifest case {case['name']}: expected failure containing {error!r}, "
                        f"got status={proc.returncode} stdout={proc.stdout!r} stderr={proc.stderr!r}"
                    )

    if failures:
        for failure in failures:
            print("not ok - " + failure, file=sys.stderr)
        return 1
    print(
        f"ok - platform detector: {counts.get('platform', 0)} platform cases, "
        f"{counts.get('contradiction', 0)} contradiction cases, "
        f"{counts.get('image', 0)} image-manifest cases, "
        f"{counts.get('image_error', 0)} rejected manifest cases"
    )
    print(f"ok - platform fixture matrix total: {sum(counts.values())} cases")
    return 0


def check_predicate_cases():
    data = json.loads((FIXTURES / "predicate-cases.json").read_text())
    failures = []
    total = 0
    with tempfile.TemporaryDirectory(prefix="tom-hw-predicates-") as tmp:
        tmp_path = Path(tmp)
        for index, case in enumerate(data["cases"]):
            total += 1
            root = tmp_path / f"{index:03d}-{slug(case['name'])}"
            build_world(root, case)
            env = base_env(root)
            apply_env(env, case, root)
            cmd = case["cmd"]
            argv = [str(BIN / cmd[0]), *cmd[1:]]
            proc = run_command(argv, env)
            expected_status = case.get("expected_status", 0)
            problems = []
            if proc.returncode != expected_status:
                problems.append(f"status expected {expected_status}, got {proc.returncode}")
            if "expected_stdout" in case and proc.stdout != case["expected_stdout"]:
                problems.append(f"stdout expected {case['expected_stdout']!r}, got {proc.stdout!r}")
            if "stdout_contains" in case and case["stdout_contains"] not in proc.stdout:
                problems.append(f"stdout missing {case['stdout_contains']!r}: {proc.stdout!r}")
            if "stderr_contains" in case and case["stderr_contains"] not in proc.stderr:
                problems.append(f"stderr missing {case['stderr_contains']!r}: {proc.stderr!r}")
            for rel in case.get("expected_absent", []):
                path = root / rel
                if path.exists() or path.is_symlink():
                    problems.append(f"unexpected file {rel}")
            for rel in case.get("expected_present", []):
                path = root / rel
                if not (path.exists() or path.is_symlink()):
                    problems.append(f"missing file {rel}")
            for rel, wanted in case.get("expected_file_contents", {}).items():
                path = root / rel
                if not path.is_file():
                    problems.append(f"missing file {rel}")
                elif path.read_text() != wanted.replace("{root}", str(root)):
                    problems.append(f"file {rel} expected {wanted!r}, got {path.read_text()!r}")
            if problems:
                failures.append(
                    f"predicate case {case['name']} ({' '.join(cmd)}): "
                    + "; ".join(problems)
                    + f"; stderr={proc.stderr!r}"
                )

    if failures:
        for failure in failures:
            print("not ok - " + failure, file=sys.stderr)
        return 1
    print(f"ok - hardware predicate fixture matrix: {total} cases")
    return 0



def check_leaf_cases():
    data = json.loads((FIXTURES / "leaf-cases.json").read_text())
    failures = []
    total = 0
    with tempfile.TemporaryDirectory(prefix="tom-hw-leaves-") as tmp:
        tmp_path = Path(tmp)
        for index, case in enumerate(data["cases"]):
            total += 1
            root = tmp_path / f"{index:03d}-{slug(case['name'])}"
            build_world(root, case)
            (root / "target").mkdir(parents=True, exist_ok=True)
            for rel in (
                "etc/modprobe.d", "etc/mkinitcpio.conf.d", "etc/udev/rules.d",
                "etc/modules-load.d", "etc/systemd/system", "etc/systemd/sleep.conf.d",
                "etc/systemd/system.conf.d", "etc/systemd/network", "etc/kernel",
                "etc/limine-entry-tool.d", "etc/boot/hooks/pre.d", "etc/bluetooth",
                "etc/conf.d", "etc/initcpio/install", "etc/initcpio/hooks",
                "etc/libinput", "etc/v4l2-relayd.d",
                "usr/lib/systemd/system-sleep", "usr/lib/modules",
                "var/lib/tom/provisioning", "boot/dtbs", "run/udev/rules.d",
                "run/systemd/sleep.conf.d",
            ):
                (root / "target" / rel).mkdir(parents=True, exist_ok=True)
            write_executable(
                root / "bin" / "tom-pkg-add",
                '#!/bin/bash\nprintf \'%s\\n\' "$*" >>"$TOM_TEST_PKG_LOG"\n',
            )
            write_executable(
                root / "bin" / "tom-pkg-present",
                '#!/bin/bash\nfor pkg in $TOM_TEST_PRESENT; do [[ $pkg == "$1" ]] && exit 0; done\nexit 1\n',
            )
            env = base_env(root)
            env.update(
                {
                    "TOM_TARGET_ROOT": str(root / "target"),
                    "TOM_SERVICE_QUEUE_FILE": str(root / "service-queue.log"),
                    "TOM_TEST_PKG_LOG": str(root / "pkg-calls.log"),
                    "TOM_TEST_PRESENT": " ".join(case.get("pkg_present", [])),
                }
            )
            apply_env(env, case, root)
            leaf = ROOT / "install" / "hardware" / case["leaf"]
            proc = run_command(["bash", str(leaf)], env)
            problems = []
            expected_status = case.get("expected_status", 0)
            if proc.returncode != expected_status:
                problems.append(f"status expected {expected_status}, got {proc.returncode}")
            if "expected_stdout_contains" in case and case["expected_stdout_contains"] not in proc.stdout:
                problems.append(f"stdout missing {case['expected_stdout_contains']!r}: {proc.stdout!r}")

            pkg_log = root / "pkg-calls.log"
            actual_pkgs = pkg_log.read_text().splitlines() if pkg_log.exists() else []
            expected_pkgs = case.get("expected_pkg_calls", [])
            if actual_pkgs != expected_pkgs:
                problems.append(f"package calls expected {expected_pkgs!r}, got {actual_pkgs!r}")

            svc_log = root / "service-queue.log"
            actual_services = svc_log.read_text().splitlines() if svc_log.exists() else []
            expected_services = case.get("expected_services", [])
            if actual_services != expected_services:
                problems.append(f"service queue expected {expected_services!r}, got {actual_services!r}")

            for rel, wanted in case.get("expected_file_contents", {}).items():
                path = root / rel
                if not path.is_file():
                    problems.append(f"missing file {rel}")
                elif path.read_text() != wanted.replace("{root}", str(root)):
                    problems.append(f"file {rel} expected {wanted!r}, got {path.read_text()!r}")
            for rel, wanted in case.get("expected_file_contains", {}).items():
                path = root / rel
                if not path.is_file():
                    problems.append(f"missing file {rel}")
                elif wanted not in path.read_text():
                    problems.append(f"file {rel} missing {wanted!r}: {path.read_text()!r}")
            for rel in case.get("expected_absent", []):
                if (root / rel).exists():
                    problems.append(f"unexpected file {rel}")

            if problems:
                failures.append(
                    f"leaf case {case['name']} ({case['leaf']}): "
                    + "; ".join(problems)
                    + f"; stderr={proc.stderr!r}"
                )

    if failures:
        for failure in failures:
            print("not ok - " + failure, file=sys.stderr)
        return 1
    print(f"ok - hardware leaves dry-run matrix: {total} cases")
    return 0



def read_package_list(root, filename):
    path = root / "install" / filename
    if not path.is_file():
        raise ValueError(f"missing package list install/{filename}")
    names = []
    seen = set()
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        for token in line.split():
            if token in seen:
                raise ValueError(f"install/{filename}: duplicate package {token}")
            seen.add(token)
            names.append(token)
    return names


def compose_defaults(root, row):
    skip = set(row.get("skip_packages") or [])
    for filename in row.get("skip_lists") or []:
        skip |= set(read_package_list(root, filename))
    names = []
    for filename in row["default_lists"]:
        for name in read_package_list(root, filename):
            if name not in skip and name not in names:
                names.append(name)
    return names


PLATFORM_LISTS = {
    "aarch64-apple": "tom-aarch64-apple.packages",
    "aarch64-qualcomm": "tom-aarch64-qualcomm.packages",
    "aarch64-n1x": "tom-aarch64-n1x.packages",
    "aarch64-gb10": "tom-aarch64-gb10.packages",
}


def universe_for(root, platform):
    names = set(read_package_list(root, "tom-base.packages"))
    if platform != "x86":
        names |= set(read_package_list(root, "tom-aarch64.packages"))
        names -= set(read_package_list(root, "tom-x86_64-only.packages"))
    if platform in PLATFORM_LISTS:
        names |= set(read_package_list(root, PLATFORM_LISTS[platform]))
    names |= set(read_package_list(root, "tom-hardware-candidates.packages"))
    if platform != "x86":
        names |= set(read_package_list(root, "tom-hardware-candidates-aarch64.packages"))
    else:
        names |= set(read_package_list(root, "tom-hardware-candidates-x86_64.packages"))
    return names


def check_matrix_cases():
    data = json.loads((FIXTURES / "matrix-cases.json").read_text())
    platform_cases = {}
    platform_data = json.loads((FIXTURES / "platform-cases.json").read_text())
    for case in platform_data["platform_cases"]:
        platform_cases[case["name"]] = case
    for case in platform_data["image_manifest_cases"]:
        platform_cases[case["name"]] = case
    leaf_cases = json.loads((FIXTURES / "leaf-cases.json").read_text())["cases"]
    leaf_by_name = {}
    for case in leaf_cases:
        if case["name"] in leaf_by_name:
            raise ValueError(f"duplicate leaf fixture case name: {case['name']}")
        leaf_by_name[case["name"]] = case
    failures = []

    rows_by_platform = {}
    referenced_platform_cases = set()
    referenced_leaf_cases = set()
    for row in data["platform_rows"]:
        platform = row["platform"]
        rows_by_platform[platform] = row
        for name in row["platform_cases"]:
            referenced_platform_cases.add(name)
            case = platform_cases.get(name)
            if case is None:
                failures.append(f"matrix platform row {row['id']}: unknown platform case {name!r}")
            elif case.get("expected") != platform:
                failures.append(
                    f"matrix platform row {row['id']}: platform case {name!r} expects "
                    f"{case.get('expected')!r}, not {platform!r}"
                )
        try:
            expected_defaults = compose_defaults(ROOT, row)
        except ValueError as exc:
            failures.append(f"matrix platform row {row['id']}: {exc}")
            expected_defaults = []
        proc = subprocess.run(
            [str(BIN / "tom-pkg-defaults"), platform],
            text=True, capture_output=True,
        )
        actual_defaults = [line for line in proc.stdout.splitlines() if line]
        if proc.returncode != 0:
            failures.append(
                f"matrix platform row {row['id']}: tom-pkg-defaults failed: {proc.stderr.strip()}"
            )
        elif actual_defaults != expected_defaults:
            failures.append(
                f"matrix platform row {row['id']}: tom-pkg-defaults differs from matrix lists"
            )
        if row.get("meta_recipe"):
            recipe_path = ROOT / "packages" / row["meta_recipe"] / "recipe.json"
            if not recipe_path.is_file():
                failures.append(
                    f"matrix platform row {row['id']}: missing meta recipe packages/{row['meta_recipe']}/recipe.json"
                )
            else:
                try:
                    recipe = json.loads(recipe_path.read_text())
                    arches = recipe.get("arch") or []
                    if row["arch"] not in arches and "any" not in arches:
                        failures.append(
                            f"matrix platform row {row['id']}: recipe {row['meta_recipe']} arch {arches} "
                            f"does not cover {row['arch']}"
                        )
                    depends = [re.split(r"[<>=]", v, maxsplit=1)[0] for v in recipe.get("depends") or []]
                    if set(depends) != set(actual_defaults) or len(depends) != len(set(depends)):
                        failures.append(
                            f"matrix platform row {row['id']}: recipe {row['meta_recipe']} depends "
                            "do not match the documented platform defaults"
                        )
                    if row["meta_recipe"] in actual_defaults:
                        failures.append(
                            f"matrix platform row {row['id']}: meta package must not be in defaults"
                        )
                except (OSError, json.JSONDecodeError) as exc:
                    failures.append(
                        f"matrix platform row {row['id']}: cannot parse meta recipe: {exc}"
                    )
        for filename in row.get("candidate_lists") or []:
            try:
                candidates = read_package_list(ROOT, filename)
            except ValueError as exc:
                failures.append(f"matrix platform row {row['id']}: {exc}")
                continue
            overlap = set(candidates) & set(actual_defaults)
            if overlap:
                failures.append(
                    f"matrix platform row {row['id']}: candidates overlap defaults: "
                    + " ".join(sorted(overlap))
                )
        universe = universe_for(ROOT, platform)
        for name in row["leaf_cases"]:
            if name not in leaf_by_name:
                failures.append(f"matrix platform row {row['id']}: unknown leaf case {name!r}")
                continue
            referenced_leaf_cases.add(name)
            calls = leaf_by_name[name].get("expected_pkg_calls") or []
            for call in calls:
                for package in str(call).split():
                    if package not in universe:
                        failures.append(
                            f"matrix platform row {row['id']}: leaf case {name!r} selects "
                            f"{package!r}, absent from the {platform} universe"
                        )
        candidate_lists = row.get("candidate_lists") or []
        for required in ("tom-hardware-candidates.packages",):
            if platform != "x86" and "tom-hardware-candidates-aarch64.packages" not in candidate_lists:
                failures.append(
                    f"matrix platform row {row['id']}: missing aarch64 candidate carrier"
                )
            if platform == "x86" and "tom-hardware-candidates-x86_64.packages" not in candidate_lists:
                failures.append(
                    f"matrix platform row {row['id']}: missing x86_64 candidate carrier"
                )
            if platform != "x86" and "tom-hardware-candidates-x86_64.packages" in candidate_lists:
                failures.append(
                    f"matrix platform row {row['id']}: aarch64 platform must not carry x86_64 candidates"
                )
            if required not in candidate_lists:
                failures.append(f"matrix platform row {row['id']}: missing candidate carrier {required}")

    selection_ids = set()
    meta_recipes = set()
    kdf_meta_recipes = set()
    install_map = (ROOT / "packages" / "install-files.sh").read_text()
    for row in data["package_selection_rows"]:
        row_id = row["id"]
        if row_id in selection_ids or row_id in rows_by_platform:
            failures.append(f"matrix selection row: duplicate id {row_id}")
        selection_ids.add(row_id)
        platforms = row.get("platforms") or []
        for platform in platforms:
            if platform not in rows_by_platform:
                failures.append(f"matrix selection row {row_id}: unknown platform {platform}")
        if row.get("platform_defaults"):
            if set(platforms) != set(rows_by_platform):
                failures.append(f"matrix selection row {row_id}: must cover all six platforms")
            continue
        if row.get("candidate_carrier"):
            general = set(read_package_list(ROOT, "tom-hardware-candidates.packages"))
            x86_cand = set(read_package_list(ROOT, "tom-hardware-candidates-x86_64.packages"))
            arm = set(read_package_list(ROOT, "tom-hardware-candidates-aarch64.packages"))
            candidates = {"tom-hardware-candidates.packages": general,
                          "tom-hardware-candidates-x86_64.packages": x86_cand,
                          "tom-hardware-candidates-aarch64.packages": arm}
            names = list(candidates)
            for i, left in enumerate(names):
                for right in names[i + 1:]:
                    if candidates[left] & candidates[right]:
                        failures.append(f"matrix candidate carrier: {left} and {right} overlap")
            for package in row.get("expected_packages") or []:
                if package not in (general | x86_cand | arm):
                    failures.append(
                        f"matrix candidate carrier: expected package {package!r} is in no candidate list"
                    )
            for platform, prow in rows_by_platform.items():
                defaults = set(compose_defaults(ROOT, prow))
                if (general | x86_cand | arm) & defaults:
                    failures.append(
                        f"matrix candidate carrier: candidates overlap {platform} defaults"
                    )
                universe = universe_for(ROOT, platform)
                if platform == "x86":
                    if x86_cand - universe:
                        failures.append("matrix candidate carrier: x86 universe misses x86_64 candidates")
                    if arm & universe:
                        failures.append("matrix candidate carrier: aarch64 candidates leaked into x86 universe")
                else:
                    if arm - universe:
                        failures.append(f"matrix candidate carrier: {platform} universe misses aarch64 candidates")
                    if x86_cand & universe:
                        failures.append(f"matrix candidate carrier: x86_64 candidates leaked into {platform} universe")
            continue
        if row.get("kdf_meta_profiles"):
            recipes = list(row.get("recipes") or [])
            discovered = sorted(
                p.name for p in (ROOT / "packages").iterdir()
                if p.is_dir() and len(p.name.split("-")) >= 2
                and p.name.split("-")[1] in ("kernel", "drivers", "firmware")
            )
            if sorted(recipes) != discovered:
                failures.append(
                    "matrix kernel/driver/firmware meta: recipes do not match packages/* " +
                    f"(declared {sorted(recipes)}; found {discovered})"
                )
            expected_by_category = {cat: set() for cat in ("kernel", "drivers", "firmware")}
            for name in recipes:
                kdf_meta_recipes.add(name)
                category = name.split("-")[1] if len(name.split("-")) > 1 else ""
                if category not in expected_by_category:
                    failures.append(f"matrix kernel/driver/firmware meta: unexpected category {name!r}")
                    continue
                expected_by_category[category].add(name)
                if not (ROOT / "packages" / name / "recipe.json").is_file():
                    failures.append(f"matrix kernel/driver/firmware meta: missing recipe {name!r}")
                    continue
                if not (ROOT / "packages" / name / "PKGBUILD").is_file():
                    failures.append(f"matrix kernel/driver/firmware meta: missing PKGBUILD {name!r}")
                if f"  {name})" not in install_map:
                    failures.append(
                        f"matrix kernel/driver/firmware meta: install-files.sh has no case for {name!r}"
                    )
                if name.endswith("-aarch64-apple"):
                    platform = "aarch64-apple"
                elif name.endswith("-aarch64"):
                    platform = "aarch64"
                elif name.endswith("-x86"):
                    platform = "x86"
                else:
                    failures.append(
                        f"matrix kernel/driver/firmware meta: recipe {name!r} has no known platform suffix"
                    )
                    continue
                if platform not in platforms:
                    failures.append(
                        f"matrix kernel/driver/firmware meta: recipe {name!r} platform {platform!r} not declared"
                    )
                try:
                    recipe = json.loads((ROOT / "packages" / name / "recipe.json").read_text())
                except (OSError, json.JSONDecodeError) as exc:
                    failures.append(
                        f"matrix kernel/driver/firmware meta: cannot parse recipe {name!r}: {exc}"
                    )
                    continue
                expected_arch = "x86_64" if platform == "x86" else "aarch64"
                arches = recipe.get("arch") or []
                if arches != [expected_arch]:
                    failures.append(
                        f"matrix kernel/driver/firmware meta: {name!r} arch {arches} "
                        f"must be ['{expected_arch}']"
                    )
                if recipe.get("license") != ["MIT"]:
                    failures.append(f"matrix kernel/driver/firmware meta: {name!r} must be MIT only")
                if recipe.get("provides") != [f"{name}-profile"] or recipe.get("conflicts") != [f"{name}-git"]:
                    failures.append(
                        f"matrix kernel/driver/firmware meta: {name!r} provides/conflicts pattern mismatch"
                    )
                depends = [re.split(r"[<>=]", v, maxsplit=1)[0] for v in recipe.get("depends") or []]
                if not depends or len(depends) != len(set(depends)):
                    failures.append(f"matrix kernel/driver/firmware meta: {name!r} has invalid depends")
                universe = universe_for(ROOT, platform)
                for dep in depends:
                    if dep not in universe:
                        failures.append(
                            f"matrix kernel/driver/firmware meta: {name!r} dependency {dep!r} "
                            f"is not in the {platform} offline universe"
                        )
                for prow in rows_by_platform.values():
                    if name in compose_defaults(ROOT, prow):
                        failures.append(
                            f"matrix kernel/driver/firmware meta: {name!r} must not be in {prow['id']} defaults"
                        )
            for suffix in ("x86", "aarch64", "aarch64-apple"):
                for category in ("kernel", "drivers", "firmware"):
                    if not any(name.endswith(f"-{suffix}") and name.startswith(f"tom-{category}-")
                               for name in recipes):
                        failures.append(
                            f"matrix kernel/driver/firmware meta: missing {category}/{suffix} parity recipe"
                        )
            continue
        if row.get("meta_profiles"):
            for name in row.get("recipes") or []:
                meta_recipes.add(name)
                if not (ROOT / "packages" / name / "recipe.json").is_file():
                    failures.append(f"matrix meta profile: missing recipe {name!r}")
                if not (ROOT / "packages" / name / "PKGBUILD").is_file():
                    failures.append(f"matrix meta profile: missing PKGBUILD {name!r}")
                install = ROOT / "packages" / "install-files.sh"
                if f"  {name})" not in install.read_text():
                    failures.append(f"matrix meta profile: install-files.sh has no case for {name!r}")
                for platform, prow in rows_by_platform.items():
                    if name in compose_defaults(ROOT, prow):
                        failures.append(f"matrix meta profile: {name!r} must not be in {platform} defaults")
                try:
                    recipe = json.loads((ROOT / "packages" / name / "recipe.json").read_text())
                except (OSError, json.JSONDecodeError) as exc:
                    failures.append(f"matrix meta profile: cannot parse recipe {name!r}: {exc}")
                    continue
                matched_platform = [
                    p for p, prow in rows_by_platform.items() if prow.get("meta_recipe") == name
                ]
                if not matched_platform:
                    failures.append(f"matrix meta profile: recipe {name!r} is not assigned to a platform row")
                elif len(matched_platform) == 1:
                    prow = rows_by_platform[matched_platform[0]]
                    depends = [re.split(r"[<>=]", v, maxsplit=1)[0] for v in recipe.get("depends") or []]
                    if set(depends) != set(compose_defaults(ROOT, prow)):
                        failures.append(
                            f"matrix meta profile: {name!r} depends do not match {matched_platform[0]} defaults"
                        )
            for prow in rows_by_platform.values():
                if prow.get("meta_recipe") and prow["meta_recipe"] not in meta_recipes:
                    failures.append(
                        f"matrix meta profile: platform row {prow['id']} recipe "
                        f"{prow['meta_recipe']!r} not listed in meta profile row"
                    )
            continue
        refs = row.get("leaf_cases") or []
        expected_packages = []
        for name in refs:
            if name not in leaf_by_name:
                failures.append(f"matrix selection row {row_id}: unknown leaf case {name!r}")
                continue
            referenced_leaf_cases.add(name)
            for call in leaf_by_name[name].get("expected_pkg_calls") or []:
                for package in str(call).split():
                    if package not in expected_packages:
                        expected_packages.append(package)
        if "expected_packages" in row and set(expected_packages) != set(row["expected_packages"]):
            failures.append(
                f"matrix selection row {row_id}: expected_packages do not match referenced leaf cases "
                f"(declared {sorted(row['expected_packages'])}; cases {sorted(expected_packages)})"
            )
        for platform in platforms:
            try:
                universe = universe_for(ROOT, platform)
            except ValueError as exc:
                failures.append(f"matrix selection row {row_id}: {exc}")
                continue
            for package in expected_packages:
                if package not in universe:
                    failures.append(
                        f"matrix selection row {row_id}: package {package!r} is not in the "
                        f"{platform} offline universe"
                    )

    closure = subprocess.run(
        [sys.executable, str(ROOT / "testbed" / "lib" / "package-closure.py"), str(ROOT)],
        text=True, capture_output=True,
    )
    if closure.returncode != 0:
        failures.append("T7 closure failed while checking the T6 matrix: " + closure.stderr.strip())

    if failures:
        for failure in failures:
            print("not ok - " + failure, file=sys.stderr)
        return 1
    print(
        f"ok - T6 hardware matrix: {len(rows_by_platform)} platform rows, "
        f"{len(selection_ids)} package-selection rows, "
        f"{len(referenced_platform_cases)} platform cases, "
        f"{len(referenced_leaf_cases)} referenced leaf cases, "
        f"{len(leaf_by_name)} total leaf cases, {len(meta_recipes)} meta recipes, "
        f"{len(kdf_meta_recipes)} kernel/driver/firmware meta recipes"
    )
    return 0

def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("platform", "predicates", "leaves", "matrix"):
        print("usage: hw-fixture-runner.py platform|predicates|leaves|matrix", file=sys.stderr)
        return 2
    if sys.argv[1] == "platform":
        return check_platform_cases()
    if sys.argv[1] == "predicates":
        return check_predicate_cases()
    if sys.argv[1] == "matrix":
        return check_matrix_cases()
    return check_leaf_cases()


if __name__ == "__main__":
    sys.exit(main())
