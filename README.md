# Vulpi Conformance

Cross-repository contract, competitive intelligence, ownership boundary, and standards enforcement for the `vulpi-apps` ecosystem.

## Contents

- `competitive-matrix.schema.json` — JSON Schema (`draft/2020-12`) for the competitive feature matrix.
- `competitive-matrix.json` — Machine-readable competitive matrix covering Tauri, Electron, Wails, Neutralinojs, Electrobun, and `@medvednikov`'s 14 reserved native capabilities.
- `check.py` — Ecosystem conformance runner (validates `competitive-matrix.json`, enforces `@medvednikov` boundaries, verifies repo layout, and checks single-source release version consistency across `vulpi/v.mod`, `cmd/vulpi/version.v` or `cmd/vulpi/cli.v`, and `website` / `vulpi-apps.github.io`).
- `check_repo_standards.py` — `vlang-science`-derived repository standards checker adapted for `vulpi-apps` repo types.
- `test_conformance.py` — Unit tests (`python3 -m unittest discover -v`).

## Usage

```bash
python3 -m unittest discover -v
python3 check.py --matrix-only
python3 check.py
python3 check_repo_standards.py --all-local
```
