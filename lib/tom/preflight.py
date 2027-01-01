#!/usr/bin/env python3
"""Shared read-only preflight integration for installer and ISO build tools.

This module deliberately reuses ``bin/tom-hw-preflight --json`` instead of
duplicating host probes. The host checks (tooling/container route, QEMU and
accelerator, disk, cached preview ISO, signing) stay owned by
``lib/tom/hw-preflight.sh``; this layer combines that schema-1 report with
flow-specific input validation, actionable hints and deterministic exit codes:

  0  host and inputs ready
  1  a host prerequisite or input validation check failed
  2  usage/internal error (missing preflight tool, missing jq, malformed report)

Everything here is read-only: the host command is invoked with inherited
environment/PATH (so fixture worlds and ``TOM_PREFLIGHT_*`` overrides work) and
no files are written.
"""

import json
import os
import subprocess
import sys
from pathlib import Path


class PreflightError(Exception):
    """Usage/internal failure that maps to exit code 2."""


def repo_root():
    return Path(__file__).resolve().parents[2]


def run_host_preflight(min_free_gb=None):
    """Run bin/tom-hw-preflight --json and return its parsed schema-1 report."""
    command = repo_root() / "bin/tom-hw-preflight"
    if not command.is_file() or not os.access(command, os.X_OK):
        raise PreflightError(
            f"host preflight tool not available: {command} "
            "(install the tom-hw package or run from the Tom tree)"
        )
    argv = [str(command), "--json"]
    if min_free_gb is not None:
        argv.extend(["--min-free-gb", str(min_free_gb)])
    try:
        proc = subprocess.run(
            argv, capture_output=True, text=True, check=False
        )
    except OSError as exc:
        raise PreflightError(f"cannot run host preflight: {exc}")
    if proc.returncode == 2:
        message = (proc.stderr or proc.stdout).strip() or "usage/internal error"
        raise PreflightError(f"host preflight error: {message}")
    if proc.returncode not in (0, 1):
        message = (proc.stderr or proc.stdout).strip()
        raise PreflightError(
            f"host preflight failed with exit {proc.returncode}: {message}"
        )
    try:
        report = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        raise PreflightError(f"host preflight returned invalid JSON: {exc}")
    if (
        not isinstance(report, dict)
        or report.get("schema") != 1
        or not isinstance(report.get("ready"), bool)
        or not isinstance(report.get("checks"), dict)
        or not isinstance(report.get("blocking"), list)
        or not isinstance(report.get("warnings"), list)
        or not isinstance(report.get("hints"), list)
    ):
        raise PreflightError("host preflight returned an unexpected report structure")
    return report


def unique(items):
    seen = set()
    result = []
    for item in items:
        if item not in seen:
            seen.add(item)
            result.append(item)
    return result


def make_report(kind, host, errors=(), warnings=(), hints=(), details=None):
    """Build the integration preflight report around the host report."""
    errors = list(errors)
    input_warnings = list(warnings)
    input_hints = list(hints)
    details = details or {}
    host_ready = host.get("ready") is True
    inputs_ready = not errors
    blocking = []
    if not host_ready:
        blocking.append("host")
    if not inputs_ready:
        blocking.append("inputs")
    merged_warnings = unique(list(host.get("warnings") or []) + input_warnings)
    merged_hints = unique(list(host.get("hints") or []) + input_hints)
    return {
        "schema": 1,
        "kind": kind,
        "ready": host_ready and inputs_ready,
        "checks": {
            "host": "ok" if host_ready else "fail",
            "inputs": "ok" if inputs_ready else "fail",
        },
        "blocking": blocking,
        "warnings": merged_warnings,
        "hints": merged_hints,
        "inputs": {
            "ready": inputs_ready,
            "errors": errors,
            "warnings": input_warnings,
            "hints": input_hints,
            "details": details,
        },
        "host": host,
    }


def _format_value(value):
    if isinstance(value, bool):
        return "yes" if value else "no"
    if value is None:
        return "none"
    if isinstance(value, list):
        return ",".join(str(item) for item in value) or "none"
    if isinstance(value, dict):
        return json.dumps(value, sort_keys=True, separators=(",", ":"))
    return str(value)


def render_report(report, title):
    """Render the deterministic human-readable preflight report."""
    host = report.get("host") or {}
    inputs = report.get("inputs") or {}
    lines = [f"Tom {title} preflight"]
    host_state = "READY" if host.get("ready") else "NOT READY"
    host_suffix = []
    if host.get("blocking"):
        host_suffix.append(f"blocking: {', '.join(host['blocking'])}")
    if host.get("warnings"):
        host_suffix.append(f"warnings: {', '.join(host['warnings'])}")
    if host_suffix:
        host_state += " (" + "; ".join(host_suffix) + ")"
    lines.append(f"host: {host_state}")
    checks = host.get("checks") or {}
    lines.append(
        "host checks: " + " ".join(f"{key}={value}" for key, value in checks.items())
    )
    lines.append(f"inputs: {'OK' if inputs.get('ready') else 'FAIL'}")
    details = inputs.get("details") or {}
    if details:
        summary = " ".join(
            f"{key}={_format_value(details[key])}" for key in sorted(details)
        )
        lines.append(f"input summary: {summary}")
    for error in inputs.get("errors") or []:
        lines.append(f"input error: {error}")
    for warning in inputs.get("warnings") or []:
        lines.append(f"input warning: {warning}")
    result = "READY" if report.get("ready") else "NOT READY"
    result_suffix = []
    if report.get("blocking"):
        result_suffix.append(f"blocking: {', '.join(report['blocking'])}")
    if report.get("warnings"):
        result_suffix.append(f"warnings: {', '.join(report['warnings'])}")
    if result_suffix:
        result += " (" + "; ".join(result_suffix) + ")"
    lines.append(f"result: {result}")
    hints = report.get("hints") or []
    if hints:
        lines.append("hints:")
        for hint in hints:
            lines.append(f"  - {hint}")
    return "\n".join(lines)


def print_report(report, title, json_mode=False):
    if json_mode:
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        print(render_report(report, title))


def run_flow_preflight(
    kind,
    title,
    input_collector,
    json_mode=False,
    min_free_gb=None,
    err_prefix="tom",
):
    """Run host+input preflight, print the report and return 0/1/2.

    ``input_collector()`` returns ``(errors, hints, details)`` and must only
    perform read-only validation.
    """
    try:
        host = run_host_preflight(min_free_gb)
    except PreflightError as exc:
        print(f"{err_prefix}: {exc}", file=sys.stderr)
        return 2
    try:
        errors, hints, details = input_collector()
    except Exception as exc:  # input collectors should catch their own errors
        print(f"{err_prefix}: preflight input check failed: {exc}", file=sys.stderr)
        return 2
    report = make_report(
        kind, host, errors=errors, hints=hints, details=details
    )
    print_report(report, title, json_mode=json_mode)
    return 0 if report["ready"] else 1
