#!/usr/bin/env python3
"""Ecosystem conformance checks for vulpi-apps (stdlib-compatible, optional jsonschema)."""

from __future__ import annotations

import argparse
import base64
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

import check_repo_standards

ORG = "vulpi-apps"
EXPECTED = {
    "vulpi": ["README.md", "LICENSE", "STATUS.md", "v.mod", "bin/test", ".github/workflows/ci.yml"],
    "js": ["README.md", "LICENSE", "package.json"],
    "examples": ["README.md", "LICENSE"],
    "benchmarks": ["README.md", "LICENSE", "bench.py"],
    "website": ["README.md", "LICENSE"],
    ".github": ["CODE_OF_CONDUCT.md", "SECURITY.md", "CONTRIBUTING.md"],
}

RESERVED_CAPABILITY_IDS = (
    "native-system-tray",
    "native-menus",
    "native-dialogs",
    "native-clipboard",
    "native-notifications",
    "native-global-shortcuts",
    "native-shell-sidecars",
    "native-sql-sqlite",
    "native-secure-storage",
    "native-deep-links",
    "native-autostart",
    "native-single-instance",
    "native-window-state",
    "native-drag-and-drop",
)

SEMVER_RE = re.compile(r"([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)")
VMOD_VERSION_RE = re.compile(r"^\s*version\s*:\s*'([^']+)'", re.M)
VERSION_CONST_RE = re.compile(
    r"(?:pub\s+)?const\s+(?:vulpi_)?version\s*=\s*'([^']+)'", re.M
)
LEGACY_CLI_VERSION_RE = re.compile(r"'version:\s*([0-9]+\.[0-9]+\.[0-9]+)\\n'")
FEATURE_ID_RE = re.compile(r"^[a-z][a-z0-9-]*$")


def get(path: str) -> Any:
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "vulpi-conformance"}
    token = os.environ.get("GITHUB_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request("https://api.github.com" + path, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def get_text(repo: str, path: str) -> str:
    data = get(f"/repos/{ORG}/{repo}/contents/{path}")
    return base64.b64decode(data["content"]).decode("utf-8", "replace")


def try_get_text(repo: str, path: str) -> str | None:
    try:
        return get_text(repo, path)
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return None
        raise


def extract_vulpi_version(
    *,
    vmod_text: str | None = None,
    version_v_text: str | None = None,
    cli_text: str | None = None,
) -> tuple[str | None, list[str]]:
    """Resolve canonical Vulpi version from v.mod, version.v, or cli.v and detect drift."""
    sources: dict[str, str] = {}

    if vmod_text:
        m = VMOD_VERSION_RE.search(vmod_text)
        if m:
            sources["v.mod"] = m.group(1)

    if version_v_text:
        m = VERSION_CONST_RE.search(version_v_text)
        if m:
            sources["cmd/vulpi/version.v"] = m.group(1)

    if cli_text:
        m_const = VERSION_CONST_RE.search(cli_text)
        m_legacy = LEGACY_CLI_VERSION_RE.search(cli_text)
        if m_const:
            sources["cmd/vulpi/cli.v"] = m_const.group(1)
        elif m_legacy:
            sources["cmd/vulpi/cli.v"] = m_legacy.group(1)

    if not sources:
        return None, ["vulpi: no version found in v.mod, cmd/vulpi/version.v, or cmd/vulpi/cli.v"]

    unique = set(sources.values())
    if len(unique) > 1:
        details = ", ".join(f"{k}={v}" for k, v in sorted(sources.items()))
        return None, [f"vulpi: mismatched version constants ({details})"]

    version = next(iter(unique))
    return version, []


def validate_website_release_links(
    tag: str,
    *,
    website_files: dict[str, str],
    pages_files: dict[str, str] | None = None,
) -> list[str]:
    """Validate release link consistency across legacy static HTML or Astro website sources."""
    failures: list[str] = []

    if "index.html" in website_files:
        site = website_files["index.html"]
        if f"releases/tag/{tag}" not in site:
            failures.append(f"website: index.html does not link latest release {tag}")
        elif f">{tag}</a>" not in site:
            failures.append(f"website: release link text is not {tag}")
    else:
        astro_candidates = [
            content
            for path, content in website_files.items()
            if path.endswith((".astro", ".json", ".ts", ".mjs", ".md"))
        ]
        if not astro_candidates:
            failures.append("website: neither index.html nor Astro source files found")
        elif not any(tag in content for content in astro_candidates):
            failures.append(f"website: Astro sources do not reference latest release {tag}")

    if pages_files and "index.html" in pages_files:
        root_site = pages_files["index.html"]
        if "releases/tag/" in root_site and f"releases/tag/{tag}" not in root_site:
            failures.append(f"vulpi-apps.github.io: index.html release link does not match {tag}")

    return failures


def validate_competitive_matrix(
    matrix_path: Path | None = None, schema_path: Path | None = None
) -> list[str]:
    """Validate competitive-matrix.json against schema rules and @medvednikov boundaries."""
    here = Path(__file__).resolve().parent
    m_path = matrix_path or (here / "competitive-matrix.json")
    s_path = schema_path or (here / "competitive-matrix.schema.json")
    failures: list[str] = []

    if not s_path.exists():
        return [f"conformance: missing {s_path.name}"]
    if not m_path.exists():
        return [f"conformance: missing {m_path.name}"]

    try:
        schema = json.loads(s_path.read_text(encoding="utf-8"))
        matrix = json.loads(m_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        return [f"conformance: invalid JSON: {exc}"]

    # Optional jsonschema check when installed
    try:
        import jsonschema  # type: ignore

        jsonschema.validate(instance=matrix, schema=schema)
    except ImportError:
        pass
    except Exception as exc:
        failures.append(f"conformance: jsonschema validation failed: {exc}")

    # Built-in stdlib structural & semantic checks (runs unconditionally even without jsonschema)
    required_top = set(schema.get("required", []))
    missing_top = sorted(k for k in required_top if k not in matrix)
    if missing_top:
        failures.append(f"conformance: matrix missing top-level keys: {missing_top}")
        return failures

    if matrix.get("schema_version") != "1.0.0":
        failures.append(f"conformance: invalid schema_version={matrix.get('schema_version')!r}")

    maturity_keys = set(matrix.get("maturity_scale", {}).keys())
    if maturity_keys != {str(i) for i in range(1, 11)}:
        failures.append("conformance: maturity_scale must contain exact keys '1'..'10'")

    baselines = matrix.get("competitor_baselines", {})
    expected_competitors = {
        "tauri",
        "electron",
        "wails",
        "neutralinojs",
        "electrobun",
        "capacitor",
        "react_native",
        "flutter",
    }
    if set(baselines.keys()) != expected_competitors:
        failures.append(
            f"conformance: competitor_baselines keys mismatch: {sorted(baselines.keys())}"
        )

    feat_def = schema.get("$defs", {}).get("feature_entry", {})
    req_feat = set(feat_def.get("required", []))
    props = feat_def.get("properties", {})
    valid_categories = set(props.get("category", {}).get("enum", []))
    valid_statuses = set(props.get("vulpi_status", {}).get("enum", []))
    valid_priorities = set(props.get("priority", {}).get("enum", []))
    valid_repos = set(props.get("owning_repo", {}).get("enum", []))
    valid_boundaries = set(props.get("owner_boundary", {}).get("enum", []))
    valid_platforms = set(props.get("platform_applicability", {}).get("items", {}).get("enum", []))
    valid_comp_statuses = set(
        schema.get("$defs", {})
        .get("competitor_support_item", {})
        .get("properties", {})
        .get("status", {})
        .get("enum", [])
    )

    features = matrix.get("features")
    if not isinstance(features, list) or len(features) == 0:
        failures.append("conformance: features must be a non-empty list")
        return failures

    seen_ids: set[str] = set()
    by_id: dict[str, dict[str, Any]] = {}
    for idx, feat in enumerate(features):
        if not isinstance(feat, dict):
            failures.append(f"conformance: feature[{idx}] is not an object")
            continue
        missing = sorted(k for k in req_feat if k not in feat)
        if missing:
            failures.append(f"conformance: feature[{idx}] missing keys: {missing}")
            continue
        fid = feat["id"]
        if not isinstance(fid, str) or not FEATURE_ID_RE.match(fid):
            failures.append(f"conformance: invalid feature id {fid!r}")
            continue
        if fid in seen_ids:
            failures.append(f"conformance: duplicate feature id {fid!r}")
        seen_ids.add(fid)
        by_id[fid] = feat

        if feat["category"] not in valid_categories:
            failures.append(f"conformance: {fid} invalid category {feat['category']!r}")
        if feat["vulpi_status"] not in valid_statuses:
            failures.append(f"conformance: {fid} invalid vulpi_status {feat['vulpi_status']!r}")
        if feat["priority"] not in valid_priorities:
            failures.append(f"conformance: {fid} invalid priority {feat['priority']!r}")
        if feat["owning_repo"] not in valid_repos:
            failures.append(f"conformance: {fid} invalid owning_repo {feat['owning_repo']!r}")
        if feat["owner_boundary"] not in valid_boundaries:
            failures.append(f"conformance: {fid} invalid owner_boundary {feat['owner_boundary']!r}")
        ml = feat["maturity_level"]
        if not isinstance(ml, int) or isinstance(ml, bool) or not (1 <= ml <= 10):
            failures.append(f"conformance: {fid} invalid maturity_level {ml!r}")

        plats = feat["platform_applicability"]
        if not isinstance(plats, list) or not plats or len(set(plats)) != len(plats) or any(p not in valid_platforms for p in plats):
            failures.append(f"conformance: {fid} invalid platform_applicability {plats!r}")

        cs = feat["competitor_support"]
        if not isinstance(cs, dict) or set(cs.keys()) != expected_competitors:
            failures.append(f"conformance: {fid} missing competitors in competitor_support")
        else:
            for comp, item in cs.items():
                if not isinstance(item, dict) or item.get("status") not in valid_comp_statuses or not item.get("mechanism"):
                    failures.append(f"conformance: {fid} invalid competitor_support.{comp}")

    # Enforce @medvednikov's 14 reserved capabilities boundary
    for cap_id in RESERVED_CAPABILITY_IDS:
        entry = by_id.get(cap_id)
        if entry is None:
            failures.append(f"conformance: missing reserved capability entry {cap_id!r}")
            continue
        if entry.get("owner_boundary") != "medvednikov_reserved":
            failures.append(
                f"conformance: reserved capability {cap_id!r} must have owner_boundary='medvednikov_reserved' (got {entry.get('owner_boundary')!r})"
            )

    return failures


def check_release_consistency(failures: list[str], repos: set[str]) -> None:
    """Latest release tag, vulpi single-source version, and website links must agree."""
    releases = get(f"/repos/{ORG}/vulpi/releases?per_page=1")
    if not releases:
        failures.append("vulpi: no releases found")
        return
    tag = releases[0]["tag_name"]

    vmod_text = try_get_text("vulpi", "v.mod")
    version_v_text = try_get_text("vulpi", "cmd/vulpi/version.v")
    cli_text = try_get_text("vulpi", "cmd/vulpi/cli.v")

    version, v_errors = extract_vulpi_version(
        vmod_text=vmod_text,
        version_v_text=version_v_text,
        cli_text=cli_text,
    )
    failures.extend(v_errors)
    if version and f"v{version}" != tag:
        failures.append(f"vulpi: version {version} != latest release {tag}")

    website_files: dict[str, str] = {}
    for candidate in ("index.html", "src/data/releases.json", "src/pages/index.astro", "astro.config.mjs"):
        txt = try_get_text("website", candidate)
        if txt is not None:
            website_files[candidate] = txt

    pages_files: dict[str, str] = {}
    if "vulpi-apps.github.io" in repos:
        root_html = try_get_text("vulpi-apps.github.io", "index.html")
        if root_html is not None:
            pages_files["index.html"] = root_html

    failures.extend(
        validate_website_release_links(
            tag, website_files=website_files, pages_files=pages_files
        )
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--matrix-only",
        action="store_true",
        help="Validate competitive-matrix.json offline without GitHub API calls",
    )
    parser.add_argument(
        "--standards-local",
        action="store_true",
        help="Also run check_repo_standards.py across local vulpi-apps clones",
    )
    parser.add_argument("--base-dir", help="Local vulpi-apps clones base dir")
    parser.add_argument("--strict", action="store_true", help="Fail on standards errors")
    args = parser.parse_args(argv)

    failures: list[str] = []
    failures.extend(validate_competitive_matrix())

    if not args.matrix_only:
        repos = {r["name"] for r in get(f"/orgs/{ORG}/repos?per_page=100")}
        for name, files in EXPECTED.items():
            if name not in repos:
                failures.append(f"{name}: repository missing")
                continue
            for f in files:
                try:
                    get(f"/repos/{ORG}/{name}/contents/{f}")
                except Exception:
                    failures.append(f"{name}: missing {f}")
        if {"vulpi", "website"} <= repos:
            try:
                check_release_consistency(failures, repos)
            except Exception as exc:
                failures.append(f"release consistency check errored: {exc}")

    standards_summary = None
    if args.standards_local:
        targets = check_repo_standards.discover_local_repos(
            Path(args.base_dir) if args.base_dir else None
        )
        reports = [check_repo_standards.audit_repo(p, n) for p, n in targets]
        standards_summary = {r.repo_name: r.summary for r in reports}
        if args.strict:
            for r in reports:
                for c in r.checks:
                    if c.status == "FAIL":
                        failures.append(f"{r.repo_name}: standards FAIL {c.id}: {c.detail}")

    out: dict[str, Any] = {
        "org": ORG,
        "matrix_checked": True,
        "checked": [] if args.matrix_only else list(EXPECTED),
        "failures": failures,
    }
    if standards_summary is not None:
        out["standards"] = standards_summary

    print(json.dumps(out, indent=2))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
