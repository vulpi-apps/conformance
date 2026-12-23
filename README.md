# Vulpi Conformance

Cross-repository contract, competitive intelligence, ownership boundary, JSON Schema, and standards enforcement for the `vulpi-apps` ecosystem (`v0.15.0+`), implemented in pure V and `.vsh` scripts.

## Contents

- `v.mod` - V module manifest for `conformance`.
- `competitive-matrix.schema.json` - Draft 2020-12 JSON Schema for the competitive feature matrix.
- `competitive-matrix.json` - Machine-readable competitive matrix (features across Tauri, Electron, Wails, Neutralinojs, Electrobun, Capacitor, React Native, Flutter, desktop/mobile capabilities, Track C thin adapters, and `@medvednikov`'s 14 merged/reserved native capabilities).
- `conformance/` - Core reusable V module (`check.v`, `standards.v`, `json_schema.v`).
- `check.vsh` - Executable V script validating `competitive-matrix.json`, `@medvednikov` boundaries, repo layout, and single-source release consistency (`v.mod`, `cmd/vulpi/version.v` / `cli.v`, `website` / `vulpi-apps.github.io`).
- `check_repo_standards.vsh` - Executable V script auditing repository standards across all 11 `vulpi-apps` repos (`vulpi`, `js`, `examples`, `benchmarks`, `conformance`, `website`, `vulpi-apps.github.io`, `.github`, `action`, `homebrew-tap`, `aur-package`), verifying:
  - Thin Track C TypeScript IPC adapter rules (`plugin-menu`, `plugin-dialog`, `plugin-notification`, `plugin-sidecar`: `@vulpi-apps/api`-only dependency, zero native C/V code, `@medvednikov` co-attribution) vs forbidden competing `plugin-*` slugs (`tray`, `sql`, `autostart`, `shortcuts`, `clipboard`, `secure-storage`, `deep-links`, `single-instance`, `window-bounds`, `file-drop`, etc.).
  - Draft 2020-12 JSON Schema validation of `vulpi/schemas/v1/*.schema.json`, `vulpi.config.json`, `vulpi.capabilities.json`, and `capabilities/*.json`.
  - 40-char Action SHA pinning and zero `systemd-run` inside `.github/workflows/`.
- `conformance_test.v` - V unit test suite (`v test .`).

## Usage

```bash
v fmt -verify .
v vet .
v test .
v run check.vsh --matrix-only
v run check.vsh
v run check_repo_standards.vsh --all-local --strict
```

Both `.vsh` entrypoints also include `#!/usr/bin/env -S v run` and can be invoked directly (`./check.vsh --matrix-only`, `./check_repo_standards.vsh --repo . --strict`).
