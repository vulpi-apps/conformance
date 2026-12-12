#!/usr/bin/env python3
"""Automated compliance checker for vulpi-apps repository standards.

Adapted from vlang-science/.github/tools/check_repo_standards.py for the
vulpi-apps ecosystem (vulpi-core, npm-sdk, examples, benchmarks, conformance,
website, portal, dot-github).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


PINNED_V_SHA = "60dc7622e6bc12996707172281b0e2dc8ee8445a"
ALLOWED_V_SHAS = (PINNED_V_SHA,)
SHA_ACTION_RE = re.compile(
    r"uses:\s*([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/.+)?)@([0-9a-f]{40})\b"
)
ANY_ACTION_RE = re.compile(
    r"uses:\s*([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/.+)?)@([^\s#]+)"
)
VMOD_FIELD_RE = re.compile(
    r"^\s*(name|description|version|license|repo_url)\s*:\s*'([^']*)'", re.M
)
VMOD_DEPS_RE = re.compile(r"dependencies\s*:\s*\[([^\]]*)\]", re.S)

VULPI_KNOWN_TOP_LEVEL_DIRS = {
    ".github",
    "assets",
    "bin",
    "bundler",
    "capabilities",
    "cmd",
    "docs",
    "examples",
    "ipc",
    "platform",
    "plugins",
    "runtime",
    "tools",
    "updater",
    "webview",
    "window",
}

RESERVED_CAPABILITY_PLUGIN_SLUGS = {
    "tray",
    "menu",
    "menus",
    "dialog",
    "dialogs",
    "clipboard",
    "notification",
    "notifications",
    "shortcut",
    "shortcuts",
    "global_shortcut",
    "global-shortcut",
    "shell",
    "sidecar",
    "sql",
    "sqlite",
    "secure_storage",
    "secure-storage",
    "keychain",
    "deep_link",
    "deep-link",
    "autostart",
    "single_instance",
    "single-instance",
    "window_state",
    "window-state",
    "dnd",
    "drag_and_drop",
    "drag-and-drop",
}


@dataclass
class CheckResult:
    id: str
    category: str
    status: str  # PASS, FAIL, WARN, SKIP
    detail: str
    severity: str = "mandatory"


@dataclass
class RepoReport:
    repo_name: str
    repo_path: str
    repo_type: str
    checks: list[CheckResult] = field(default_factory=list)
    summary: dict[str, int] = field(default_factory=dict)

    def add(
        self,
        check_id: str,
        category: str,
        passed: bool,
        detail: str,
        *,
        severity: str = "mandatory",
        skip: bool = False,
    ) -> None:
        if skip:
            status = "SKIP"
        elif passed:
            status = "PASS"
        elif severity == "recommended":
            status = "WARN"
        else:
            status = "FAIL"
        self.checks.append(CheckResult(check_id, category, status, detail, severity))

    def finalize(self) -> None:
        counts = {"PASS": 0, "FAIL": 0, "WARN": 0, "SKIP": 0}
        for c in self.checks:
            counts[c.status] = counts.get(c.status, 0) + 1
        self.summary = counts


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def parse_vmod(vmod_text: str) -> dict[str, Any]:
    data: dict[str, Any] = {}
    for key, val in VMOD_FIELD_RE.findall(vmod_text):
        data[key] = val
    deps_match = VMOD_DEPS_RE.search(vmod_text)
    deps: list[str] = []
    if deps_match:
        deps = re.findall(r"'([^']+)'", deps_match.group(1))
    data["dependencies"] = deps
    return data


def infer_repo_type(name: str, path: Path) -> str:
    if name == ".github" or (path / "profile" / "README.md").exists():
        return "dot-github"
    if name == "vulpi" and (path / "v.mod").exists():
        return "vulpi-core"
    if name == "js" or (path / "package.json").exists() and (
        (path / "packages").exists() or (path / "src" / "index.ts").exists()
    ):
        return "npm-sdk"
    if name == "conformance" or (path / "competitive-matrix.json").exists():
        return "conformance"
    if name == "benchmarks" or (path / "bench.py").exists():
        return "benchmarks"
    if name == "examples":
        return "examples"
    if name == "vulpi-apps.github.io":
        return "portal"
    if name == "website" or (path / "astro.config.mjs").exists() or (path / "index.html").exists():
        return "website"
    return "vulpi-core"


def check_workflows_common(report: RepoReport, root: Path) -> None:
    wf_dir = root / ".github" / "workflows"
    all_wfs = (
        list(wf_dir.glob("*.yml")) + list(wf_dir.glob("*.yaml"))
        if wf_dir.exists()
        else []
    )
    has_systemd_in_ci = any("systemd-run" in read_text(w) for w in all_wfs)
    report.add(
        "8.0-no-systemd-in-ci",
        "CI Workflows",
        not has_systemd_in_ci,
        "No systemd-run inside .github/workflows/",
    )

    unpinned_actions: list[str] = []
    for w in all_wfs:
        for action, ref in ANY_ACTION_RE.findall(read_text(w)):
            if not re.fullmatch(r"[0-9a-f]{40}", ref):
                unpinned_actions.append(f"{w.name}:{action}@{ref}")
    report.add(
        "8.0-pinned-actions",
        "CI Workflows",
        len(unpinned_actions) == 0,
        f"Unpinned actions: {unpinned_actions}"
        if unpinned_actions
        else "All workflow actions pinned by 40-char SHA",
        severity="recommended" if len(all_wfs) == 0 else "mandatory",
    )


def check_common_docs(report: RepoReport, root: Path, *, require_license: bool = True) -> None:
    readme = root / "README.md"
    report.add("2.1-readme", "Docs", readme.exists() and readme.stat().st_size > 20, f"README.md exists={readme.exists()}")
    if require_license:
        lic = root / "LICENSE"
        report.add(
            "1.3-license",
            "Manifest",
            lic.exists() and "MIT" in read_text(lic),
            "LICENSE exists with MIT terms" if lic.exists() else "Missing LICENSE",
        )


def check_vulpi_core(report: RepoReport, root: Path) -> None:
    vmod_path = root / "v.mod"
    if vmod_path.exists():
        vmod = parse_vmod(read_text(vmod_path))
        report.add(
            "1.1-vmod-name",
            "Manifest",
            vmod.get("name") == "vulpi",
            f"v.mod name='{vmod.get('name', '')}' (expected 'vulpi')",
        )
        report.add(
            "1.1-vmod-license",
            "Manifest",
            vmod.get("license") == "MIT",
            f"v.mod license='{vmod.get('license', '')}'",
        )
        report.add(
            "1.1-vmod-version",
            "Manifest",
            bool(vmod.get("version")) and bool(vmod.get("description")),
            f"v.mod version='{vmod.get('version', '')}'",
        )
    else:
        report.add("1.1-vmod-exists", "Manifest", False, "Missing root v.mod")

    check_common_docs(report, root)

    for cid, rel in [
        ("2.2-agents", "AGENTS.md"),
        ("2.3-status", "STATUS.md"),
        ("2.4-blockers", "BLOCKERS.md"),
    ]:
        p = root / rel
        report.add(cid, "Governance Docs", p.exists() and p.stat().st_size > 20, f"{rel} exists={p.exists()}")

    actual_dirs = {
        p.name
        for p in root.iterdir()
        if p.is_dir() and p.name not in (".git", "build", "dist", "node_modules", "__pycache__", "target")
    }
    unregistered = sorted(d for d in actual_dirs if d not in VULPI_KNOWN_TOP_LEVEL_DIRS)
    report.add(
        "1.2-known-top-dirs",
        "Layout",
        len(unregistered) == 0,
        f"Unregistered top-level dirs: {unregistered}"
        if unregistered
        else "All top-level dirs match knownTopLevelDirs",
    )

    # Check non-interference with @medvednikov's 14 reserved capabilities
    plugins_dir = root / "plugins"
    reserved_plugin_dirs: list[str] = []
    if plugins_dir.exists():
        for child in plugins_dir.iterdir():
            if child.is_dir() and child.name.lower() in RESERVED_CAPABILITY_PLUGIN_SLUGS:
                reserved_plugin_dirs.append(child.name)
    report.add(
        "3.0-reserved-capability-boundary",
        "Ownership Boundary",
        len(reserved_plugin_dirs) == 0,
        f"Forbidden reserved capability plugin dirs found: {reserved_plugin_dirs}"
        if reserved_plugin_dirs
        else "Zero competing reserved capability plugins under plugins/",
    )

    bin_test = root / "bin" / "test"
    bin_ok = bin_test.exists() and os.access(bin_test, os.X_OK)
    report.add("5.1-bin-test", "Tooling", bin_ok, f"bin/test executable={bin_ok}")

    check_workflows_common(report, root)


def check_npm_sdk(report: RepoReport, root: Path) -> None:
    check_common_docs(report, root)
    pkg_json = root / "package.json"
    pkg_ok = False
    forbidden_pkgs: list[str] = []
    if pkg_json.exists():
        try:
            pkg = json.loads(read_text(pkg_json))
            pkg_ok = isinstance(pkg, dict) and bool(pkg.get("name"))
        except json.JSONDecodeError:
            pkg_ok = False
    packages_dir = root / "packages"
    if packages_dir.exists():
        for p in packages_dir.iterdir():
            if p.is_dir() and p.name.startswith("plugin-"):
                slug = p.name[len("plugin-"):].lower()
                if slug in RESERVED_CAPABILITY_PLUGIN_SLUGS:
                    forbidden_pkgs.append(p.name)
    report.add("1.1-package-json", "Manifest", pkg_ok, f"package.json valid={pkg_ok}")
    report.add(
        "3.0-reserved-npm-boundary",
        "Ownership Boundary",
        len(forbidden_pkgs) == 0,
        f"Forbidden reserved npm packages: {forbidden_pkgs}"
        if forbidden_pkgs
        else "No reserved capability npm plugin packages",
    )
    check_workflows_common(report, root)


def check_dot_github(report: RepoReport, root: Path) -> None:
    for cid, rel in [
        ("ORG-profile-readme", "profile/README.md"),
        ("ORG-takeover-audit", "TAKEOVER_AUDIT.md"),
        ("ORG-engineering-standards", "ENGINEERING_STANDARDS.md"),
        ("ORG-ownership-matrix", "OWNERSHIP_MATRIX.md"),
        ("ORG-contributing", "CONTRIBUTING.md"),
        ("ORG-security", "SECURITY.md"),
        ("ORG-coc", "CODE_OF_CONDUCT.md"),
        ("ORG-governance", "GOVERNANCE.md"),
        ("ORG-danger-core", "danger/danger-core.mjs"),
        ("ORG-dangerfile", "danger/dangerfile.js"),
        ("ORG-danger-test", "danger/dangerfile.test.mjs"),
        ("ORG-megalinter", ".mega-linter.yml"),
        ("ORG-editorconfig", ".editorconfig"),
    ]:
        p = root / rel
        report.add(cid, "Org Health", p.exists(), f"{rel} exists={p.exists()}")
    check_workflows_common(report, root)


def check_conformance(report: RepoReport, root: Path) -> None:
    check_common_docs(report, root)
    for cid, rel in [
        ("CONF-check-py", "check.py"),
        ("CONF-standards-py", "check_repo_standards.py"),
        ("CONF-matrix-schema", "competitive-matrix.schema.json"),
        ("CONF-matrix-json", "competitive-matrix.json"),
        ("CONF-tests", "test_conformance.py"),
    ]:
        p = root / rel
        report.add(cid, "Conformance", p.exists(), f"{rel} exists={p.exists()}")
    check_workflows_common(report, root)


def check_generic_repo(report: RepoReport, root: Path) -> None:
    check_common_docs(report, root, require_license=(report.repo_type != "portal"))
    if report.repo_type == "benchmarks":
        report.add("BENCH-py", "Benchmarks", (root / "bench.py").exists(), "bench.py exists")
    if report.repo_type == "website":
        has_site = (root / "index.html").exists() or (root / "astro.config.mjs").exists()
        report.add("WEB-entry", "Website", has_site, f"Website entrypoint present={has_site}")
    if report.repo_type == "portal":
        has_wf = (root / ".github" / "workflows").exists()
        report.add("PORTAL-wf", "Portal", has_wf, f"Pages workflow dir exists={has_wf}")
    check_workflows_common(report, root)


def audit_repo(
    path: Path, repo_name: str | None = None, repo_type: str | None = None
) -> RepoReport:
    root = path.resolve()
    name = repo_name or root.name
    rtype = repo_type or infer_repo_type(name, root)
    report = RepoReport(repo_name=name, repo_path=str(root), repo_type=rtype)

    if rtype == "vulpi-core":
        check_vulpi_core(report, root)
    elif rtype == "npm-sdk":
        check_npm_sdk(report, root)
    elif rtype == "dot-github":
        check_dot_github(report, root)
    elif rtype == "conformance":
        check_conformance(report, root)
    else:
        check_generic_repo(report, root)

    report.finalize()
    return report


def discover_local_repos(base_dir: Path | None = None) -> list[tuple[Path, str]]:
    root = base_dir or (
        Path.home() / ".ai-workspace" / "repos" / "github.com" / "vulpi-apps"
    )
    names = [
        "vulpi",
        "js",
        "examples",
        "benchmarks",
        "conformance",
        "website",
        "vulpi-apps.github.io",
        ".github",
    ]
    return [(root / n, n) for n in names if (root / n).exists()]


def format_text(reports: list[RepoReport]) -> str:
    lines: list[str] = []
    for rep in reports:
        s = rep.summary
        lines.append(
            f"=== {rep.repo_name} ({rep.repo_type}) [{rep.repo_path}] "
            f"PASS={s['PASS']} FAIL={s['FAIL']} WARN={s['WARN']} ==="
        )
        for c in rep.checks:
            if c.status in ("FAIL", "WARN"):
                lines.append(f"  [{c.status}] {c.id} ({c.category}): {c.detail}")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", action="append", default=[], help="Path to repo root")
    parser.add_argument("--repo-name", help="Override repo name")
    parser.add_argument(
        "--repo-type",
        choices=[
            "vulpi-core",
            "npm-sdk",
            "examples",
            "benchmarks",
            "conformance",
            "website",
            "portal",
            "dot-github",
        ],
    )
    parser.add_argument(
        "--all-local", action="store_true", help="Audit all local vulpi-apps clones"
    )
    parser.add_argument("--base-dir", help="Base directory for --all-local discovery")
    parser.add_argument("--format", choices=["text", "json"], default="text")
    parser.add_argument("--strict", action="store_true", help="Exit 1 on any FAIL")
    args = parser.parse_args()

    targets: list[tuple[Path, str | None]] = []
    if args.all_local:
        targets.extend(
            discover_local_repos(Path(args.base_dir) if args.base_dir else None)
        )
    for r in args.repo:
        targets.append((Path(r), args.repo_name))
    if not targets:
        targets.append((Path("."), args.repo_name))

    reports = [audit_repo(path, rname, args.repo_type) for path, rname in targets]

    if args.format == "json":
        print(json.dumps([asdict(r) for r in reports], indent=2))
    else:
        print(format_text(reports))

    if args.strict and any(r.summary["FAIL"] > 0 for r in reports):
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
