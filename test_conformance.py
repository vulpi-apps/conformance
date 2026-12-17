#!/usr/bin/env python3
"""Unit tests for vulpi-apps conformance matrix, version consistency, Track C boundary, and JSON Schemas."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

import check
import check_repo_standards

VULPI_SCHEMAS_DIR = (
    Path(__file__).resolve().parent.parent / "vulpi" / "schemas" / "v1"
)


def _create_minimal_npm_repo(root: Path) -> None:
    root.mkdir(parents=True, exist_ok=True)
    (root / "package.json").write_text(
        json.dumps({"name": "@vulpi-apps/monorepo", "private": True}),
        encoding="utf-8",
    )
    (root / "README.md").write_text(
        "# Vulpi JS\nMonorepo README description.\n", encoding="utf-8"
    )
    (root / "LICENSE").write_text("MIT License\n", encoding="utf-8")


def _create_thin_track_c_pkg(
    pkg_dir: Path,
    *,
    name: str,
    deps: dict[str, str] | None = None,
    co_attributed: bool = True,
    extra_file: tuple[str, str] | None = None,
    scripts: dict[str, str] | None = None,
) -> None:
    (pkg_dir / "src").mkdir(parents=True, exist_ok=True)
    desc = (
        f"Thin TypeScript IPC client (delegates to @medvednikov's V module)"
        if co_attributed
        else "Standalone TypeScript plugin"
    )
    pkg_obj: dict[str, object] = {
        "name": f"@vulpi-apps/{name}",
        "version": "0.14.2",
        "description": desc,
        "dependencies": deps if deps is not None else {"@vulpi-apps/api": "0.14.2"},
    }
    if scripts is not None:
        pkg_obj["scripts"] = scripts
    (pkg_dir / "package.json").write_text(json.dumps(pkg_obj), encoding="utf-8")
    (pkg_dir / "README.md").write_text(
        f"# @vulpi-apps/{name}\n"
        + ("Co-attributed to @medvednikov.\n" if co_attributed else "No attribution.\n"),
        encoding="utf-8",
    )
    (pkg_dir / "src" / "index.ts").write_text(
        "import { invoke } from '@vulpi-apps/api';\nexport const ping = () => invoke('ok');\n",
        encoding="utf-8",
    )
    if extra_file is not None:
        rel, content = extra_file
        target = pkg_dir / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")


class ConformanceTests(unittest.TestCase):
    def test_competitive_matrix_valid_and_has_14_reserved(self) -> None:
        failures = check.validate_competitive_matrix()
        self.assertEqual(failures, [])

        matrix = json.loads(
            (Path(__file__).resolve().parent / "competitive-matrix.json").read_text(
                encoding="utf-8"
            )
        )
        reserved = [
            f["id"]
            for f in matrix["features"]
            if f["owner_boundary"] == "medvednikov_reserved"
        ]
        self.assertEqual(len(reserved), 14)
        self.assertEqual(set(reserved), set(check.RESERVED_CAPABILITY_IDS))
        self.assertEqual(
            set(matrix["competitor_baselines"].keys()),
            {
                "tauri",
                "electron",
                "wails",
                "neutralinojs",
                "electrobun",
                "capacitor",
                "react_native",
                "flutter",
            },
        )
        feat_ids = {f["id"] for f in matrix["features"]}
        for expected_id in (
            "mobile-safe-area-status-bar",
            "mobile-runtime-permissions",
            "plugin-mobile-haptics",
            "plugin-mobile-geolocation",
            "plugin-mobile-keyboard",
            "plugin-mobile-camera",
            "webview-capture-snapshot",
            "bundler-resource-dirs",
            "runtime-crash-hook",
            "examples-mobile-showcase",
            "bundler-mobile-android-ios",
            "benchmarks-mobile-android-ios",
        ):
            self.assertIn(expected_id, feat_ids)
        by_id = {f["id"]: f for f in matrix["features"]}
        for shipped_id in (
            "plugin-mobile-geolocation",
            "plugin-mobile-keyboard",
            "plugin-mobile-camera",
            "webview-capture-snapshot",
            "bundler-resource-dirs",
            "runtime-crash-hook",
            "examples-mobile-showcase",
        ):
            self.assertEqual(by_id[shipped_id]["vulpi_status"], "implemented")

    def test_matrix_rejects_duplicate_ids_and_reassigned_reserved_boundary(self) -> None:
        base_dir = Path(__file__).resolve().parent
        schema_path = base_dir / "competitive-matrix.schema.json"
        matrix = json.loads((base_dir / "competitive-matrix.json").read_text(encoding="utf-8"))

        dup_matrix = json.loads(json.dumps(matrix))
        dup_matrix["features"].append(dict(dup_matrix["features"][0]))

        bad_owner = json.loads(json.dumps(matrix))
        for feat in bad_owner["features"]:
            if feat["id"] == "native-system-tray":
                feat["owner_boundary"] = "core_team"

        with tempfile.TemporaryDirectory() as tmp:
            p_dup = Path(tmp) / "dup.json"
            p_dup.write_text(json.dumps(dup_matrix), encoding="utf-8")
            dup_failures = check.validate_competitive_matrix(p_dup, schema_path)
            self.assertTrue(any("duplicate feature id" in f for f in dup_failures))

            p_owner = Path(tmp) / "owner.json"
            p_owner.write_text(json.dumps(bad_owner), encoding="utf-8")
            owner_failures = check.validate_competitive_matrix(p_owner, schema_path)
            self.assertTrue(any("medvednikov_reserved" in f for f in owner_failures))

    def test_matrix_rejects_missing_mobile_competitor(self) -> None:
        base_dir = Path(__file__).resolve().parent
        schema_path = base_dir / "competitive-matrix.schema.json"
        matrix = json.loads((base_dir / "competitive-matrix.json").read_text(encoding="utf-8"))

        missing_base = json.loads(json.dumps(matrix))
        del missing_base["competitor_baselines"]["capacitor"]

        missing_support = json.loads(json.dumps(matrix))
        del missing_support["features"][0]["competitor_support"]["flutter"]

        with tempfile.TemporaryDirectory() as tmp:
            p_base = Path(tmp) / "missing_base.json"
            p_base.write_text(json.dumps(missing_base), encoding="utf-8")
            base_failures = check.validate_competitive_matrix(p_base, schema_path)
            self.assertTrue(any("competitor_baselines" in f or "capacitor" in f for f in base_failures))

            p_sup = Path(tmp) / "missing_sup.json"
            p_sup.write_text(json.dumps(missing_support), encoding="utf-8")
            sup_failures = check.validate_competitive_matrix(p_sup, schema_path)
            self.assertTrue(any("competitor_support" in f or "flutter" in f for f in sup_failures))

    def test_extract_vulpi_version_supports_vmod_version_v_and_legacy_cli(self) -> None:
        ver, errs = check.extract_vulpi_version(
            vmod_text="Module {\n\tname: 'vulpi'\n\tversion: '0.15.0'\n}\n",
            cli_text="pub fn info_text() string { return 'version: 0.15.0\\n' }\n",
        )
        self.assertEqual(errs, [])
        self.assertEqual(ver, "0.15.0")

        ver2, errs2 = check.extract_vulpi_version(
            vmod_text="Module {\n\tname: 'vulpi'\n\tversion: '0.15.0'\n}\n",
            version_v_text="module main\npub const vulpi_version = '0.15.0'\n",
            cli_text="pub fn info_text() string { return 'version: ${vulpi_version}\\n' }\n",
        )
        self.assertEqual(errs2, [])
        self.assertEqual(ver2, "0.15.0")

        ver3, errs3 = check.extract_vulpi_version(
            vmod_text="Module {\n\tversion: '0.14.0'\n}\n",
            version_v_text="pub const version = '0.15.0'\n",
        )
        self.assertIsNone(ver3)
        self.assertTrue(any("mismatched version constants" in e for e in errs3))

    def test_validate_website_release_links_legacy_and_astro(self) -> None:
        errs_ok = check.validate_website_release_links(
            "v0.15.0",
            website_files={
                "index.html": '<a href="https://github.com/vulpi-apps/vulpi/releases/tag/v0.15.0">v0.15.0</a>'
            },
        )
        self.assertEqual(errs_ok, [])

        errs_astro = check.validate_website_release_links(
            "v0.15.0",
            website_files={"src/data/releases.json": '{"latestTag": "v0.15.0"}'},
            pages_files={
                "index.html": '<meta http-equiv="refresh" content="0;url=https://vulpi-apps.github.io/">'
            },
        )
        self.assertEqual(errs_astro, [])

        errs_bad = check.validate_website_release_links(
            "v0.15.0",
            website_files={
                "index.html": '<a href="https://github.com/vulpi-apps/vulpi/releases/tag/v0.13.0">v0.13.0</a>'
            },
        )
        self.assertTrue(any("does not link latest release v0.15.0" in e for e in errs_bad))

    def test_repo_standards_allows_merged_sidecar_sql_and_rejects_competing_vulpi_plugin(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "vulpi"
            (root / "plugins" / "sidecar").mkdir(parents=True)
            (root / "plugins" / "sql").mkdir(parents=True)
            (root / "schemas" / "v1").mkdir(parents=True)
            (root / "fuzz").mkdir(parents=True)
            (root / "skills").mkdir(parents=True)
            (root / ".clusterfuzzlite").mkdir(parents=True)
            (root / "bin").mkdir(parents=True)
            (root / "bin" / "test").write_text("#!/bin/sh\n", encoding="utf-8")
            (root / "bin" / "test").chmod(0o755)
            (root / "v.mod").write_text(
                "Module {\n\tname: 'vulpi'\n\tversion: '0.15.0'\n\tdescription: 'Vulpi'\n\tlicense: 'MIT'\n}\n",
                encoding="utf-8",
            )
            (root / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            (root / "README.md").write_text("# Vulpi\nLong enough description.\n", encoding="utf-8")

            rep_ok = check_repo_standards.audit_repo(
                root, repo_name="vulpi", repo_type="vulpi-core"
            )
            b_ok = next(
                c for c in rep_ok.checks if c.id == "3.0-reserved-capability-boundary"
            )
            self.assertEqual(b_ok.status, "PASS")
            dirs_ok = next(c for c in rep_ok.checks if c.id == "1.2-known-top-dirs")
            self.assertEqual(dirs_ok.status, "PASS")

            (root / "plugins" / "tray").mkdir(parents=True)
            rep_bad = check_repo_standards.audit_repo(
                root, repo_name="vulpi", repo_type="vulpi-core"
            )
            b_bad = next(
                c for c in rep_bad.checks if c.id == "3.0-reserved-capability-boundary"
            )
            self.assertEqual(b_bad.status, "FAIL")

    def test_track_c_thin_adapter_boundary_accepts_thin_and_rejects_non_thin_or_unauthorized(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            js_ok = Path(tmp) / "js-ok"
            _create_minimal_npm_repo(js_ok)
            for name in ("plugin-menu", "plugin-dialog", "plugin-notification", "plugin-sidecar"):
                _create_thin_track_c_pkg(js_ok / "packages" / name, name=name)

            rep_ok = check_repo_standards.audit_repo(
                js_ok, repo_name="js", repo_type="npm-sdk"
            )
            c_ok = next(c for c in rep_ok.checks if c.id == "3.0-reserved-npm-boundary")
            self.assertEqual(c_ok.status, "PASS", c_ok.detail)

            # Reject unauthorized competing slug (e.g., plugin-tray, plugin-sql)
            for bad_slug in ("plugin-tray", "plugin-sql", "plugin-autostart", "plugin-shortcuts"):
                js_unauth = Path(tmp) / f"js-{bad_slug}"
                _create_minimal_npm_repo(js_unauth)
                _create_thin_track_c_pkg(
                    js_unauth / "packages" / bad_slug, name=bad_slug
                )
                rep = check_repo_standards.audit_repo(
                    js_unauth, repo_name="js", repo_type="npm-sdk"
                )
                chk = next(c for c in rep.checks if c.id == "3.0-reserved-npm-boundary")
                self.assertEqual(chk.status, "FAIL", f"Expected FAIL for {bad_slug}")

            # Reject authorized Track C slug when non-thin (extra deps, missing co-attribution, native code, or postinstall)
            for label, kwargs in [
                ("extra-dep", {"deps": {"@vulpi-apps/api": "0.14.2", "node-ffi-napi": "1.0.0"}}),
                ("no-attr", {"co_attributed": False}),
                ("native-v", {"extra_file": ("src/native.v", "module tray\n")}),
                ("postinstall", {"scripts": {"postinstall": "node install.js"}}),
            ]:
                js_bad = Path(tmp) / f"js-{label}"
                _create_minimal_npm_repo(js_bad)
                _create_thin_track_c_pkg(
                    js_bad / "packages" / "plugin-menu", name="plugin-menu", **kwargs
                )
                rep = check_repo_standards.audit_repo(
                    js_bad, repo_name="js", repo_type="npm-sdk"
                )
                chk = next(c for c in rep.checks if c.id == "3.0-reserved-npm-boundary")
                self.assertEqual(chk.status, "FAIL", f"Expected FAIL for {label}")

    def test_json_schema_conformance_validates_configs_and_capabilities(self) -> None:
        if not VULPI_SCHEMAS_DIR.exists():
            self.skipTest("local vulpi/schemas/v1 not present")

        with tempfile.TemporaryDirectory() as tmp:
            good_repo = Path(tmp) / "examples-good"
            (good_repo / "minimal" / "capabilities").mkdir(parents=True)
            (good_repo / "README.md").write_text("# Examples\nSample apps.\n", encoding="utf-8")
            (good_repo / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            (good_repo / "minimal" / "vulpi.config.json").write_text(
                json.dumps(
                    {
                        "$schema": "https://vulpi-apps.github.io/schemas/v1/vulpi.config.schema.json",
                        "id": "dev.vulpi.sample",
                        "name": "sample",
                        "version": "0.15.0",
                        "entry": "main.v",
                    }
                ),
                encoding="utf-8",
            )
            (good_repo / "minimal" / "capabilities" / "default.json").write_text(
                json.dumps(
                    {
                        "$schema": "https://vulpi-apps.github.io/schemas/v1/capabilities.schema.json",
                        "app_id": "dev.vulpi.sample",
                        "allow": [{"window": "main", "command": "os.info"}],
                    }
                ),
                encoding="utf-8",
            )
            rep_good = check_repo_standards.audit_repo(
                good_repo,
                repo_name="examples",
                repo_type="examples",
                schemas_dir=VULPI_SCHEMAS_DIR,
            )
            self.assertEqual(rep_good.summary["FAIL"], 0, rep_good.checks)
            self.assertEqual(rep_good.summary["WARN"], 0, rep_good.checks)

            # Invalid property & wrong $schema must FAIL
            bad_repo = Path(tmp) / "examples-bad"
            (bad_repo / "minimal" / "capabilities").mkdir(parents=True)
            (bad_repo / "README.md").write_text("# Examples\nSample apps.\n", encoding="utf-8")
            (bad_repo / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            (bad_repo / "minimal" / "vulpi.config.json").write_text(
                json.dumps(
                    {
                        "$schema": "https://example.com/wrong.schema.json",
                        "id": "dev.vulpi.bad",
                        "unknownField": True,
                    }
                ),
                encoding="utf-8",
            )
            (bad_repo / "minimal" / "capabilities" / "default.json").write_text(
                json.dumps(
                    {
                        "allow": [{"window": "main", "command": "fs.read", "effect": "invalid_effect"}]
                    }
                ),
                encoding="utf-8",
            )
            rep_bad = check_repo_standards.audit_repo(
                bad_repo,
                repo_name="examples",
                repo_type="examples",
                schemas_dir=VULPI_SCHEMAS_DIR,
            )
            valid_chk = next(
                c for c in rep_bad.checks if c.id == "4.0-json-schemas-valid"
            )
            self.assertEqual(valid_chk.status, "FAIL")

    def test_benchmarks_tauri_capabilities_fixture_excluded_from_vulpi_schema_check(self) -> None:
        if not VULPI_SCHEMAS_DIR.exists():
            self.skipTest("local vulpi/schemas/v1 not present")

        with tempfile.TemporaryDirectory() as tmp:
            bench_repo = Path(tmp) / "benchmarks"
            (bench_repo / "apps" / "tauri" / "capabilities").mkdir(parents=True)
            (bench_repo / "README.md").write_text("# Benchmarks\nBenchmark harness.\n", encoding="utf-8")
            (bench_repo / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            (bench_repo / "bench.py").write_text("#!/usr/bin/env python3\n", encoding="utf-8")
            # Tauri v2 capability JSON uses identifier/windows/permissions, not Vulpi's capabilities schema.
            (bench_repo / "apps" / "tauri" / "capabilities" / "default.json").write_text(
                json.dumps(
                    {
                        "identifier": "default",
                        "description": "Default capability for the Tauri benchmark window",
                        "windows": ["main"],
                        "permissions": ["core:default"],
                    }
                ),
                encoding="utf-8",
            )
            rep = check_repo_standards.audit_repo(
                bench_repo,
                repo_name="benchmarks",
                repo_type="benchmarks",
                schemas_dir=VULPI_SCHEMAS_DIR,
            )
            self.assertEqual(rep.summary["FAIL"], 0, rep.checks)
            self.assertEqual(rep.summary["WARN"], 0, rep.checks)
            self.assertFalse(any(c.id == "4.0-json-schemas-valid" for c in rep.checks))

    def test_repo_standards_checks_benchmarks_and_examples_top_dirs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            bench_ok = Path(tmp) / "benchmarks"
            for d in ("apps", "binary-ipc-bench", "e2e-ipc-bench", "tests"):
                (bench_ok / d).mkdir(parents=True)
            (bench_ok / "README.md").write_text("# Benchmarks\nBenchmark suite.\n", encoding="utf-8")
            (bench_ok / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            (bench_ok / "bench.py").write_text("#!/usr/bin/env python3\n", encoding="utf-8")
            rep_b_ok = check_repo_standards.audit_repo(
                bench_ok, repo_name="benchmarks", repo_type="benchmarks"
            )
            self.assertEqual(rep_b_ok.summary["FAIL"], 0, rep_b_ok.checks)

            (bench_ok / "unexpected-bench-dir").mkdir()
            rep_b_bad = check_repo_standards.audit_repo(
                bench_ok, repo_name="benchmarks", repo_type="benchmarks"
            )
            b_chk = next(c for c in rep_b_bad.checks if c.id == "1.2-known-top-dirs")
            self.assertEqual(b_chk.status, "FAIL")

            ex_ok = Path(tmp) / "examples"
            for d in ("mobile-probe", "mobile-showcase"):
                (ex_ok / d).mkdir(parents=True)
            (ex_ok / "README.md").write_text("# Examples\nSample apps.\n", encoding="utf-8")
            (ex_ok / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            rep_e_ok = check_repo_standards.audit_repo(
                ex_ok, repo_name="examples", repo_type="examples"
            )
            self.assertEqual(rep_e_ok.summary["FAIL"], 0, rep_e_ok.checks)

            (ex_ok / "unexpected-example-dir").mkdir()
            rep_e_bad = check_repo_standards.audit_repo(
                ex_ok, repo_name="examples", repo_type="examples"
            )
            e_chk = next(c for c in rep_e_bad.checks if c.id == "1.2-known-top-dirs")
            self.assertEqual(e_chk.status, "FAIL")


if __name__ == "__main__":
    unittest.main()
