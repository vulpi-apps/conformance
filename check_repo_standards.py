#!/usr/bin/env python3
"""Automated compliance checker for vulpi-apps repository standards.

Adapted from vlang-science/.github/tools/check_repo_standards.py for the
vulpi-apps ecosystem (vulpi-core, npm-sdk, examples, benchmarks, conformance,
website, portal, dot-github, github-action, homebrew-tap, aur-package).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


PINNED_V_SHA = "4446856e74ef128041009d756a0edbf8967a7130"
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
    ".clusterfuzzlite",
    ".github",
    "assets",
    "bin",
    "bundler",
    "capabilities",
    "cmd",
    "docs",
    "examples",
    "fuzz",
    "ipc",
    "platform",
    "plugins",
    "runtime",
    "schemas",
    "skills",
    "tools",
    "updater",
    "webview",
    "window",
}

BENCHMARKS_KNOWN_TOP_LEVEL_DIRS = {
    ".github",
    "apps",
    "binary-ipc-bench",
    "e2e-ipc-bench",
    "ipc-bench",
    "results",
    "scripts",
    "tests",
}

EXAMPLES_KNOWN_TOP_LEVEL_DIRS = {
    ".github",
    "ai-app-playground",
    "desktop-notes-studio",
    "ipc-echo",
    "markdown-editor",
    "minimal",
    "mobile-probe",
    "mobile-showcase",
    "multimedia-studio",
    "multi-window",
    "notes",
    "plugin-bridge",
    "streaming-workbench",
}

# @medvednikov's merged V capability modules under vulpi/plugins/
MERGED_MEDVEDNIKOV_V_PLUGINS = {
    "sidecar",
    "sql",
}

# Authorized Track C thin TypeScript IPC adapter packages in vulpi-apps/js/packages/
AUTHORIZED_TRACK_C_NPM_ADAPTERS = {
    "plugin-menu",
    "plugin-dialog",
    "plugin-notification",
    "plugin-sidecar",
}

RESERVED_CAPABILITY_PLUGIN_SLUGS = {
    "tray",
    "system-tray",
    "system_tray",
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
    "global_shortcuts",
    "global-shortcuts",
    "shell",
    "sidecar",
    "sidecars",
    "sql",
    "sqlite",
    "secure_storage",
    "secure-storage",
    "keychain",
    "deep_link",
    "deep-link",
    "deep_links",
    "deep-links",
    "autostart",
    "single_instance",
    "single-instance",
    "window_state",
    "window-state",
    "window_bounds",
    "window-bounds",
    "dnd",
    "drag_and_drop",
    "drag-and-drop",
    "file_drop",
    "file-drop",
}

NATIVE_CODE_EXTENSIONS = {
    ".v",
    ".c",
    ".cpp",
    ".cc",
    ".cxx",
    ".h",
    ".hpp",
    ".m",
    ".mm",
    ".rs",
    ".go",
    ".o",
    ".a",
    ".so",
    ".dylib",
    ".dll",
    ".exe",
}

CANONICAL_SCHEMA_IDS = {
    "vulpi.config.schema.json": (
        "https://vulpi-apps.github.io/schemas/v1/vulpi.config.schema.json",
        "schemas/vulpi.config.schema.json",
    ),
    "capabilities.schema.json": (
        "https://vulpi-apps.github.io/schemas/v1/capabilities.schema.json",
        "schemas/capabilities.schema.json",
    ),
    "updater.schema.json": (
        "https://vulpi-apps.github.io/schemas/v1/updater.schema.json",
        "schemas/updater.schema.json",
    ),
    "resource-manifest.schema.json": (
        "https://vulpi-apps.github.io/schemas/v1/resource-manifest.schema.json",
        "schemas/resource-manifest.schema.json",
    ),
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
    if name == "action" or (path / "action.yml").exists():
        return "github-action"
    if name == "homebrew-tap" or (path / "Formula").is_dir():
        return "homebrew-tap"
    if name == "aur-package" or (
        (path / "vulpi" / "PKGBUILD").exists()
        and (path / "vulpi-bin" / "PKGBUILD").exists()
    ):
        return "aur-package"
    if name == "js" or (
        (path / "package.json").exists()
        and ((path / "packages").exists() or (path / "src" / "index.ts").exists())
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
    if (
        name == "website"
        or (path / "astro.config.mjs").exists()
        or (path / "index.html").exists()
    ):
        return "website"
    return "vulpi-core"


def find_vulpi_schemas_dir(root: Path, explicit_dir: Path | None = None) -> Path | None:
    candidates: list[Path] = []
    if explicit_dir is not None:
        candidates.append(explicit_dir)
    env_dir = os.environ.get("VULPI_SCHEMAS_DIR")
    if env_dir:
        candidates.append(Path(env_dir))
    candidates.extend(
        [
            root / "schemas" / "v1",
            root.parent / "vulpi" / "schemas" / "v1",
            Path.home()
            / ".ai-workspace"
            / "repos"
            / "github.com"
            / "vulpi-apps"
            / "vulpi"
            / "schemas"
            / "v1",
            Path.home() / ".vmodules" / "vulpi" / "schemas" / "v1",
        ]
    )
    for cand in candidates:
        if (cand / "vulpi.config.schema.json").exists() and (
            cand / "capabilities.schema.json"
        ).exists():
            return cand
    return None


def _stdlib_validate_object(instance: Any, schema: dict[str, Any]) -> list[str]:
    if not isinstance(instance, dict):
        return [f"expected JSON object at root, got {type(instance).__name__}"]
    errors: list[str] = []
    props = schema.get("properties", {})
    if schema.get("additionalProperties") is False:
        unknown = sorted(k for k in instance if k not in props)
        if unknown:
            errors.append(f"unexpected additional properties: {unknown}")
    for key in schema.get("required", []):
        if key not in instance:
            errors.append(f"missing required property '{key}'")
    return errors


def validate_json_against_schema(
    instance: Any, schema: dict[str, Any]
) -> list[str]:
    """Validate `instance` against Draft 2020-12 `schema` (uses jsonschema when installed)."""
    try:
        import jsonschema  # type: ignore

        validator = jsonschema.Draft202012Validator(schema)
        return [
            f"{'.'.join(str(p) for p in err.absolute_path) or '$'}: {err.message}"
            for err in sorted(validator.iter_errors(instance), key=lambda e: str(e.path))
        ]
    except ImportError:
        return _stdlib_validate_object(instance, schema)


def verify_thin_track_c_adapter(pkg_dir: Path) -> tuple[bool, str]:
    """Verify an authorized Track C npm package is strictly a thin TypeScript IPC adapter."""
    pkg_json_path = pkg_dir / "package.json"
    if not pkg_json_path.exists():
        return False, "missing package.json"
    try:
        pkg = json.loads(read_text(pkg_json_path))
    except json.JSONDecodeError as exc:
        return False, f"invalid package.json: {exc}"
    if not isinstance(pkg, dict):
        return False, "package.json must be a JSON object"

    deps = pkg.get("dependencies")
    if not isinstance(deps, dict) or set(deps.keys()) != {"@vulpi-apps/api"}:
        return (
            False,
            f"dependencies must contain only '@vulpi-apps/api' (got {list(deps.keys()) if isinstance(deps, dict) else deps!r})",
        )

    for extra_dep_key in ("optionalDependencies", "peerDependencies"):
        extra = pkg.get(extra_dep_key)
        if isinstance(extra, dict) and len(extra) > 0:
            return False, f"unexpected {extra_dep_key}: {list(extra.keys())}"

    scripts = pkg.get("scripts")
    if isinstance(scripts, dict):
        for sname in ("preinstall", "install", "postinstall"):
            if sname in scripts:
                return False, f"forbidden lifecycle script '{sname}'"
        for sname, scmd in scripts.items():
            if any(tok in str(scmd) for tok in ("node-gyp", "cmake", "cargo", "gcc", "clang")):
                return False, f"native build command in script '{sname}'"

    desc = str(pkg.get("description", ""))
    readme_path = pkg_dir / "README.md"
    readme_txt = read_text(readme_path) if readme_path.exists() else ""
    if "@medvednikov" not in desc.lower() and "@medvednikov" not in readme_txt.lower():
        return False, "missing explicit '@medvednikov' co-attribution in package.json or README.md"

    has_ts_src = False
    for path in pkg_dir.rglob("*"):
        if any(part in ("node_modules", "dist", ".git") for part in path.parts):
            continue
        if path.is_file():
            if path.name == "binding.gyp" or path.suffix.lower() in NATIVE_CODE_EXTENSIONS:
                return False, f"forbidden native file '{path.relative_to(pkg_dir)}'"
            if "src" in path.parts and path.suffix == ".ts":
                has_ts_src = True

    if not has_ts_src:
        return False, "missing TypeScript adapter sources under src/*.ts"

    return True, "verified thin TypeScript IPC adapter delegated to @vulpi-apps/api + @medvednikov"


def check_json_schemas(
    report: RepoReport, root: Path, schemas_dir: Path | None = None
) -> None:
    resolved_dir = find_vulpi_schemas_dir(root, schemas_dir)

    if report.repo_type == "vulpi-core":
        v1_dir = root / "schemas" / "v1"
        expected_schemas = (
            "vulpi.config.schema.json",
            "capabilities.schema.json",
            "updater.schema.json",
            "resource-manifest.schema.json",
        )
        schema_errors: list[str] = []
        for sname in expected_schemas:
            spath = v1_dir / sname
            if not spath.exists():
                schema_errors.append(f"missing schemas/v1/{sname}")
                continue
            try:
                sobj = json.loads(read_text(spath))
            except json.JSONDecodeError as exc:
                schema_errors.append(f"{sname}: invalid JSON ({exc})")
                continue
            if "2020-12" not in str(sobj.get("$schema", "")):
                schema_errors.append(f"{sname}: missing Draft 2020-12 $schema")
            try:
                import jsonschema  # type: ignore

                jsonschema.Draft202012Validator.check_schema(sobj)
            except ImportError:
                pass
            except Exception as exc:
                schema_errors.append(f"{sname}: invalid schema ({exc})")
            for idx, ex in enumerate(sobj.get("examples", [])):
                for err in validate_json_against_schema(ex, sobj):
                    schema_errors.append(f"{sname} example[{idx}]: {err}")
        report.add(
            "4.0-json-schemas-defs",
            "JSON Schemas",
            len(schema_errors) == 0,
            "All 4 Draft 2020-12 v1 schemas and inline examples valid"
            if not schema_errors
            else "; ".join(schema_errors),
        )

    config_files: list[tuple[Path, str]] = []
    for p in sorted(root.rglob("*.json")):
        if any(
            part in (".git", "node_modules", "dist", "target", ".astro", "__pycache__")
            for part in p.parts
        ):
            continue
        rel_parts = p.relative_to(root).parts
        # Competitor fixtures (e.g. benchmarks/apps/tauri/capabilities/default.json) use Tauri v2 schemas, not Vulpi.
        if "src-tauri" in rel_parts or (
            report.repo_type == "benchmarks" and "tauri" in rel_parts
        ):
            continue
        if p.name == "vulpi.config.json":
            config_files.append((p, "vulpi.config.schema.json"))
        elif p.name == "vulpi.capabilities.json" or (
            p.parent.name == "capabilities" and p.suffix == ".json"
        ):
            config_files.append((p, "capabilities.schema.json"))

    if not config_files:
        return

    if resolved_dir is None:
        report.add(
            "4.0-json-schemas-valid",
            "JSON Schemas",
            False,
            f"Found {len(config_files)} config/capabilities manifests but could not locate vulpi/schemas/v1/",
        )
        return

    loaded_schemas = {
        sname: json.loads(read_text(resolved_dir / sname))
        for sname in ("vulpi.config.schema.json", "capabilities.schema.json")
    }

    violations: list[str] = []
    missing_schema_uri: list[str] = []
    for fpath, sname in config_files:
        rel = str(fpath.relative_to(root))
        try:
            data = json.loads(read_text(fpath))
        except json.JSONDecodeError as exc:
            violations.append(f"{rel}: invalid JSON ({exc})")
            continue

        errs = validate_json_against_schema(data, loaded_schemas[sname])
        for err in errs:
            violations.append(f"{rel}: {err}")

        if isinstance(data, dict):
            if "$schema" not in data:
                missing_schema_uri.append(rel)
            elif data["$schema"] not in CANONICAL_SCHEMA_IDS[sname]:
                violations.append(
                    f"{rel}: unexpected $schema={data['$schema']!r} (expected one of {CANONICAL_SCHEMA_IDS[sname]})"
                )

    report.add(
        "4.0-json-schemas-valid",
        "JSON Schemas",
        len(violations) == 0,
        f"Validated {len(config_files)} manifests against Draft 2020-12 schemas with 0 violations"
        if not violations
        else "; ".join(violations),
    )
    report.add(
        "4.0-json-schemas-header",
        "JSON Schemas",
        len(missing_schema_uri) == 0,
        f"All {len(config_files)} manifests declare canonical $schema"
        if not missing_schema_uri
        else f"Manifests missing optional $schema URI: {missing_schema_uri}",
        severity="recommended",
    )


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


def check_common_docs(
    report: RepoReport, root: Path, *, require_license: bool = True
) -> None:
    readme = root / "README.md"
    report.add(
        "2.1-readme",
        "Docs",
        readme.exists() and readme.stat().st_size > 20,
        f"README.md exists={readme.exists()}",
    )
    if require_license:
        lic = root / "LICENSE"
        report.add(
            "1.3-license",
            "Manifest",
            lic.exists() and "MIT" in read_text(lic),
            "LICENSE exists with MIT terms" if lic.exists() else "Missing LICENSE",
        )


def check_vulpi_core(
    report: RepoReport, root: Path, schemas_dir: Path | None = None
) -> None:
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
        report.add(
            cid,
            "Governance Docs",
            p.exists() and p.stat().st_size > 20,
            f"{rel} exists={p.exists()}",
        )

    actual_dirs = {
        p.name
        for p in root.iterdir()
        if p.is_dir()
        and p.name
        not in (".git", "build", "dist", "node_modules", "__pycache__", "target")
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

    plugins_dir = root / "plugins"
    competing_plugin_dirs: list[str] = []
    merged_reserved_dirs: list[str] = []
    if plugins_dir.exists():
        for child in sorted(plugins_dir.iterdir()):
            if not child.is_dir():
                continue
            lname = child.name.lower()
            if lname in MERGED_MEDVEDNIKOV_V_PLUGINS:
                merged_reserved_dirs.append(child.name)
            elif lname in RESERVED_CAPABILITY_PLUGIN_SLUGS:
                competing_plugin_dirs.append(child.name)
    report.add(
        "3.0-reserved-capability-boundary",
        "Ownership Boundary",
        len(competing_plugin_dirs) == 0,
        f"Unauthorized competing reserved plugin dirs found: {competing_plugin_dirs}"
        if competing_plugin_dirs
        else f"Zero unauthorized reserved capability plugin dirs (merged @medvednikov V modules: {merged_reserved_dirs})",
    )

    bin_test = root / "bin" / "test"
    bin_ok = bin_test.exists() and os.access(bin_test, os.X_OK)
    report.add("5.1-bin-test", "Tooling", bin_ok, f"bin/test executable={bin_ok}")

    check_json_schemas(report, root, schemas_dir)
    check_workflows_common(report, root)


def check_npm_sdk(
    report: RepoReport, root: Path, schemas_dir: Path | None = None
) -> None:
    check_common_docs(report, root)
    pkg_json = root / "package.json"
    pkg_ok = False
    if pkg_json.exists():
        try:
            pkg = json.loads(read_text(pkg_json))
            pkg_ok = isinstance(pkg, dict) and bool(pkg.get("name"))
        except json.JSONDecodeError:
            pkg_ok = False

    forbidden_pkgs: list[str] = []
    verified_track_c: list[str] = []
    invalid_track_c: list[str] = []

    packages_dir = root / "packages"
    if packages_dir.exists():
        for p in sorted(packages_dir.iterdir()):
            if not p.is_dir():
                continue
            if p.name in AUTHORIZED_TRACK_C_NPM_ADAPTERS:
                ok, reason = verify_thin_track_c_adapter(p)
                if ok:
                    verified_track_c.append(p.name)
                else:
                    invalid_track_c.append(f"{p.name}: {reason}")
            elif p.name.startswith("plugin-"):
                slug = p.name[len("plugin-") :].lower()
                if slug in RESERVED_CAPABILITY_PLUGIN_SLUGS:
                    forbidden_pkgs.append(p.name)

    report.add("1.1-package-json", "Manifest", pkg_ok, f"package.json valid={pkg_ok}")
    boundary_ok = len(forbidden_pkgs) == 0 and len(invalid_track_c) == 0
    if not boundary_ok:
        details: list[str] = []
        if forbidden_pkgs:
            details.append(f"unauthorized reserved npm packages: {forbidden_pkgs}")
        if invalid_track_c:
            details.append(f"invalid Track C adapters: {invalid_track_c}")
        boundary_detail = "; ".join(details)
    else:
        boundary_detail = (
            f"No unauthorized reserved npm packages; verified thin Track C adapters: {verified_track_c}"
            if verified_track_c
            else "No reserved capability npm plugin packages"
        )
    report.add(
        "3.0-reserved-npm-boundary",
        "Ownership Boundary",
        boundary_ok,
        boundary_detail,
    )
    check_json_schemas(report, root, schemas_dir)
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


def check_generic_repo(
    report: RepoReport, root: Path, schemas_dir: Path | None = None
) -> None:
    check_common_docs(report, root, require_license=(report.repo_type != "portal"))
    if report.repo_type == "benchmarks":
        report.add("BENCH-py", "Benchmarks", (root / "bench.py").exists(), "bench.py exists")
        actual_dirs = {
            p.name
            for p in root.iterdir()
            if p.is_dir()
            and p.name
            not in (".git", "build", "dist", "node_modules", "__pycache__", "target")
        }
        unregistered = sorted(
            d for d in actual_dirs if d not in BENCHMARKS_KNOWN_TOP_LEVEL_DIRS
        )
        report.add(
            "1.2-known-top-dirs",
            "Layout",
            len(unregistered) == 0,
            f"Unregistered top-level dirs: {unregistered}"
            if unregistered
            else "All top-level dirs match benchmarks knownTopLevelDirs",
        )
    elif report.repo_type == "examples":
        actual_dirs = {
            p.name
            for p in root.iterdir()
            if p.is_dir()
            and p.name
            not in (".git", "build", "dist", "node_modules", "__pycache__", "target")
        }
        unregistered = sorted(
            d for d in actual_dirs if d not in EXAMPLES_KNOWN_TOP_LEVEL_DIRS
        )
        report.add(
            "1.2-known-top-dirs",
            "Layout",
            len(unregistered) == 0,
            f"Unregistered top-level dirs: {unregistered}"
            if unregistered
            else "All top-level dirs match examples knownTopLevelDirs",
        )
    elif report.repo_type == "website":
        has_site = (root / "index.html").exists() or (root / "astro.config.mjs").exists()
        report.add("WEB-entry", "Website", has_site, f"Website entrypoint present={has_site}")
    elif report.repo_type == "portal":
        has_wf = (root / ".github" / "workflows").exists()
        report.add("PORTAL-wf", "Portal", has_wf, f"Pages workflow dir exists={has_wf}")
    elif report.repo_type == "github-action":
        report.add("ACT-yml", "Action", (root / "action.yml").exists(), "action.yml exists")
        report.add("ACT-pkg", "Action", (root / "package.json").exists(), "package.json exists")
    elif report.repo_type == "homebrew-tap":
        formulas = list((root / "Formula").glob("*.rb")) if (root / "Formula").is_dir() else []
        report.add("BREW-formula", "Homebrew", len(formulas) >= 1, f"Formula/*.rb count={len(formulas)}")
    elif report.repo_type == "aur-package":
        for pkg in ("vulpi", "vulpi-bin"):
            has_pkg = (root / pkg / "PKGBUILD").exists() and (root / pkg / ".SRCINFO").exists()
            report.add(f"AUR-{pkg}", "AUR", has_pkg, f"{pkg}/PKGBUILD + .SRCINFO present={has_pkg}")

    check_json_schemas(report, root, schemas_dir)
    check_workflows_common(report, root)


def audit_repo(
    path: Path,
    repo_name: str | None = None,
    repo_type: str | None = None,
    *,
    schemas_dir: Path | None = None,
) -> RepoReport:
    root = path.resolve()
    name = repo_name or root.name
    rtype = repo_type or infer_repo_type(name, root)
    report = RepoReport(repo_name=name, repo_path=str(root), repo_type=rtype)

    if rtype == "vulpi-core":
        check_vulpi_core(report, root, schemas_dir)
    elif rtype == "npm-sdk":
        check_npm_sdk(report, root, schemas_dir)
    elif rtype == "dot-github":
        check_dot_github(report, root)
    elif rtype == "conformance":
        check_conformance(report, root)
    else:
        check_generic_repo(report, root, schemas_dir)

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
        "action",
        "homebrew-tap",
        "aur-package",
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
            "github-action",
            "homebrew-tap",
            "aur-package",
        ],
    )
    parser.add_argument("--schemas-dir", help="Path to vulpi/schemas/v1 directory")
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

    sdir = Path(args.schemas_dir) if args.schemas_dir else None
    reports = [
        audit_repo(path, rname, args.repo_type, schemas_dir=sdir)
        for path, rname in targets
    ]

    if args.format == "json":
        print(json.dumps([asdict(r) for r in reports], indent=2))
    else:
        print(format_text(reports))

    if args.strict and any(r.summary["FAIL"] > 0 for r in reports):
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
