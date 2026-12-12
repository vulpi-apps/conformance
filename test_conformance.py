#!/usr/bin/env python3
"""Unit tests for vulpi-apps conformance matrix, version consistency, and standards checker."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

import check
import check_repo_standards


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

    def test_matrix_rejects_duplicate_ids_and_reassigned_reserved_boundary(self) -> None:
        base_dir = Path(__file__).resolve().parent
        schema_path = base_dir / "competitive-matrix.schema.json"
        matrix = json.loads((base_dir / "competitive-matrix.json").read_text(encoding="utf-8"))

        # Duplicate ID
        dup_matrix = json.loads(json.dumps(matrix))
        dup_matrix["features"].append(dict(dup_matrix["features"][0]))

        # Reassigned reserved boundary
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

    def test_extract_vulpi_version_supports_vmod_version_v_and_legacy_cli(self) -> None:
        # Legacy cli.v + matching v.mod
        ver, errs = check.extract_vulpi_version(
            vmod_text="Module {\n\tname: 'vulpi'\n\tversion: '0.13.0'\n}\n",
            cli_text="pub fn info_text() string { return 'version: 0.13.0\\n' }\n",
        )
        self.assertEqual(errs, [])
        self.assertEqual(ver, "0.13.0")

        # Single-source version.v + v.mod where cli.v uses interpolation
        ver2, errs2 = check.extract_vulpi_version(
            vmod_text="Module {\n\tname: 'vulpi'\n\tversion: '0.14.0'\n}\n",
            version_v_text="module main\npub const vulpi_version = '0.14.0'\n",
            cli_text="pub fn info_text() string { return 'version: ${vulpi_version}\\n' }\n",
        )
        self.assertEqual(errs2, [])
        self.assertEqual(ver2, "0.14.0")

        # Drift between v.mod and version.v must fail
        ver3, errs3 = check.extract_vulpi_version(
            vmod_text="Module {\n\tversion: '0.13.0'\n}\n",
            version_v_text="pub const version = '0.14.0'\n",
        )
        self.assertIsNone(ver3)
        self.assertTrue(any("mismatched version constants" in e for e in errs3))

    def test_validate_website_release_links_legacy_and_astro(self) -> None:
        errs_ok = check.validate_website_release_links(
            "v0.13.0",
            website_files={"index.html": '<a href="https://github.com/vulpi-apps/vulpi/releases/tag/v0.13.0">v0.13.0</a>'},
        )
        self.assertEqual(errs_ok, [])

        errs_astro = check.validate_website_release_links(
            "v0.13.0",
            website_files={"src/data/releases.json": '{"latestTag": "v0.13.0"}'},
            pages_files={"index.html": '<meta http-equiv="refresh" content="0;url=https://vulpi-apps.github.io/">'},
        )
        self.assertEqual(errs_astro, [])

        errs_bad = check.validate_website_release_links(
            "v0.14.0",
            website_files={"index.html": '<a href="https://github.com/vulpi-apps/vulpi/releases/tag/v0.13.0">v0.13.0</a>'},
        )
        self.assertTrue(any("does not link latest release v0.14.0" in e for e in errs_bad))

    def test_repo_standards_detects_reserved_plugin_boundary_violation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "vulpi"
            (root / "plugins" / "tray").mkdir(parents=True)
            (root / "bin").mkdir(parents=True)
            (root / "bin" / "test").write_text("#!/bin/sh\n", encoding="utf-8")
            (root / "bin" / "test").chmod(0o755)
            (root / "v.mod").write_text(
                "Module {\n\tname: 'vulpi'\n\tversion: '0.13.0'\n\tdescription: 'Vulpi'\n\tlicense: 'MIT'\n}\n",
                encoding="utf-8",
            )
            (root / "LICENSE").write_text("MIT License\n", encoding="utf-8")
            (root / "README.md").write_text("# Vulpi\nLong enough description.\n", encoding="utf-8")
            rep = check_repo_standards.audit_repo(root, repo_name="vulpi", repo_type="vulpi-core")
            boundary_check = next(
                c for c in rep.checks if c.id == "3.0-reserved-capability-boundary"
            )
            self.assertEqual(boundary_check.status, "FAIL")


if __name__ == "__main__":
    unittest.main()
