# Vulpi Conformance

Cross-repository contract, competitive intelligence, ownership boundary, JSON Schema, and standards enforcement for the `vulpi-apps` ecosystem (`v0.15.0+`).

## Contents

- `competitive-matrix.schema.json` — Draft 2020-12 JSON Schema for the competitive feature matrix.
- `competitive-matrix.json` — Machine-readable competitive matrix (74 features across Tauri, Electron, Wails, Neutralinojs, Electrobun, Capacitor, React Native, Flutter, desktop/mobile capabilities, Track C thin adapters, and `@medvednikov`'s 14 merged/reserved native capabilities).
- `check.py` — Ecosystem conformance runner validating `competitive-matrix.json`, `@medvednikov` boundaries, repo layout, and single-source release consistency (`v.mod`, `cmd/vulpi/version.v` / `cli.v`, `website` / `vulpi-apps.github.io`).
- `check_repo_standards.py` — Repository standards checker across all 11 `vulpi-apps` repos (`vulpi`, `js`, `examples`, `benchmarks`, `conformance`, `website`, `vulpi-apps.github.io`, `.github`, `action`, `homebrew-tap`, `aur-package`), verifying:
  - Thin Track C TypeScript IPC adapter rules (`plugin-menu`, `plugin-dialog`, `plugin-notification`, `plugin-sidecar`: `@vulpi-apps/api`-only dependency, zero native C/V code, `@medvednikov` co-attribution) vs forbidden competing `plugin-*` slugs (`tray`, `sql`, `autostart`, `shortcuts`, `clipboard`, `secure-storage`, `deep-links`, `single-instance`, `window-bounds`, `file-drop`, etc.).
  - Draft 2020-12 JSON Schema validation of `vulpi/schemas/v1/*.schema.json`, `vulpi.config.json`, `vulpi.capabilities.json`, and `capabilities/*.json`.
  - 40-char Action SHA pinning and zero `systemd-run` inside `.github/workflows/`.
- `test_conformance.py` — Unit tests (`python3 -m unittest discover -v`).

## Usage

```bash
python3 -m unittest discover -v
python3 check.py --matrix-only
python3 check.py
python3 check_repo_standards.py --all-local --strict
```
