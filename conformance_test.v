import conformance
import json2
import os

fn vulpi_schemas_dir() string {
	return os.join_path(os.dir(@VMODROOT), 'vulpi', 'schemas', 'v1')
}

fn make_temp_dir(name string) string {
	dir := os.join_path(os.temp_dir(), 'vulpi_conformance_test_${name}_${os.getpid()}')
	if os.exists(dir) {
		os.rmdir_all(dir) or {}
	}
	os.mkdir_all(dir) or { panic(err) }
	return dir
}

fn create_minimal_npm_repo(root string) {
	os.mkdir_all(root) or { panic(err) }
	pkg := json2.encode({
		'name':    json2.Any('@vulpi-apps/monorepo')
		'private': json2.Any(true)
	})
	os.write_file(os.join_path(root, 'package.json'), pkg) or { panic(err) }
	os.write_file(os.join_path(root, 'README.md'), '# Vulpi JS\nMonorepo README description.\n') or {
		panic(err)
	}
	os.write_file(os.join_path(root, 'LICENSE'), 'MIT License\n') or { panic(err) }
}

@[params]
struct TrackCPkgOpts {
	name          string
	deps          map[string]json2.Any = {
		'@vulpi-apps/api': json2.Any('0.14.2')
	}
	co_attributed bool = true
	extra_rel     string
	extra_content string
	scripts       map[string]json2.Any
}

fn create_thin_track_c_pkg(pkg_dir string, opts TrackCPkgOpts) {
	os.mkdir_all(os.join_path(pkg_dir, 'src')) or { panic(err) }
	desc := if opts.co_attributed {
		"Thin TypeScript IPC client (delegates to @medvednikov's V module)"
	} else {
		'Standalone TypeScript plugin'
	}
	mut pkg_obj := {
		'name':         json2.Any('@vulpi-apps/${opts.name}')
		'version':      json2.Any('0.14.2')
		'description':  json2.Any(desc)
		'dependencies': json2.Any(opts.deps)
	}
	if opts.scripts.len > 0 {
		pkg_obj['scripts'] = json2.Any(opts.scripts)
	}
	os.write_file(os.join_path(pkg_dir, 'package.json'), json2.encode(pkg_obj)) or { panic(err) }
	attr_line := if opts.co_attributed {
		'Co-attributed to @medvednikov.\n'
	} else {
		'No attribution.\n'
	}
	os.write_file(os.join_path(pkg_dir, 'README.md'), '# @vulpi-apps/${opts.name}\n${attr_line}') or {
		panic(err)
	}
	os.write_file(os.join_path(pkg_dir, 'src', 'index.ts'), "import { invoke } from '@vulpi-apps/api';\nexport const ping = () => invoke('ok');\n") or {
		panic(err)
	}
	if opts.extra_rel != '' {
		target := os.join_path(pkg_dir, opts.extra_rel)
		os.mkdir_all(os.dir(target)) or { panic(err) }
		os.write_file(target, opts.extra_content) or { panic(err) }
	}
}

fn find_check(rep conformance.RepoReport, id string) ?conformance.CheckResult {
	for c in rep.checks {
		if c.id == id {
			return c
		}
	}
	return none
}

fn test_competitive_matrix_valid_and_has_14_reserved() {
	failures := conformance.validate_competitive_matrix()
	assert failures == []

	raw := os.read_file(os.join_path(@VMODROOT, 'competitive-matrix.json')) or { panic(err) }
	matrix := (json2.decode[json2.Any](raw) or { panic(err) }).as_map()
	features := (matrix['features'] or { json2.Any([]json2.Any{}) }).as_array()

	mut reserved := []string{}
	mut feat_ids := map[string]bool{}
	mut by_id := map[string]map[string]json2.Any{}
	for f_any in features {
		f := f_any.as_map()
		fid := (f['id'] or { json2.Any('') }).str()
		feat_ids[fid] = true
		by_id[fid] = f.clone()
		if (f['owner_boundary'] or { json2.Any('') }).str() == 'medvednikov_reserved' {
			reserved << fid
		}
	}

	assert reserved.len == 14
	mut exp_reserved := conformance.reserved_capability_ids[..].clone()
	exp_reserved.sort()
	reserved.sort()
	assert reserved == exp_reserved

	mut bl_keys := (matrix['competitor_baselines'] or { json2.Any(map[string]json2.Any{}) }).as_map().keys()
	bl_keys.sort()
	assert bl_keys == [
		'capacitor',
		'electrobun',
		'electron',
		'flutter',
		'neutralinojs',
		'react_native',
		'tauri',
		'wails',
	]

	for expected_id in [
		'mobile-safe-area-status-bar',
		'mobile-runtime-permissions',
		'plugin-mobile-haptics',
		'plugin-mobile-geolocation',
		'plugin-mobile-keyboard',
		'plugin-mobile-camera',
		'webview-capture-snapshot',
		'bundler-resource-dirs',
		'runtime-crash-hook',
		'examples-mobile-showcase',
		'bundler-mobile-android-ios',
		'benchmarks-mobile-android-ios',
	] {
		assert expected_id in feat_ids
	}

	for shipped_id in [
		'plugin-mobile-geolocation',
		'plugin-mobile-keyboard',
		'plugin-mobile-camera',
		'webview-capture-snapshot',
		'bundler-resource-dirs',
		'runtime-crash-hook',
		'examples-mobile-showcase',
	] {
		f := (by_id[shipped_id] or { panic('missing ${shipped_id}') }).clone()
		assert (f['vulpi_status'] or { json2.Any('') }).str() == 'implemented'
	}
}

fn test_matrix_rejects_duplicate_ids_and_reassigned_reserved_boundary() {
	schema_path := os.join_path(@VMODROOT, 'competitive-matrix.schema.json')
	raw := os.read_file(os.join_path(@VMODROOT, 'competitive-matrix.json')) or { panic(err) }

	mut dup_matrix := (json2.decode[json2.Any](raw) or { panic(err) }).as_map().clone()
	mut dup_feats := (dup_matrix['features'] or { json2.Any([]json2.Any{}) }).as_array().clone()
	dup_feats << dup_feats[0]
	dup_matrix['features'] = json2.Any(dup_feats)

	mut bad_owner := (json2.decode[json2.Any](raw) or { panic(err) }).as_map().clone()
	mut bad_feats := []json2.Any{}
	for f_any in (bad_owner['features'] or { json2.Any([]json2.Any{}) }).as_array() {
		mut f := f_any.as_map().clone()
		if (f['id'] or { json2.Any('') }).str() == 'native-system-tray' {
			f['owner_boundary'] = json2.Any('core_team')
		}
		bad_feats << json2.Any(f)
	}
	bad_owner['features'] = json2.Any(bad_feats)

	tmp := make_temp_dir('matrix_dup_owner')
	defer {
		os.rmdir_all(tmp) or {}
	}

	p_dup := os.join_path(tmp, 'dup.json')
	os.write_file(p_dup, json2.encode(dup_matrix)) or { panic(err) }
	dup_failures := conformance.validate_competitive_matrix(
		matrix_path: p_dup
		schema_path: schema_path
	)
	assert dup_failures.any(it.contains('duplicate feature id'))

	p_owner := os.join_path(tmp, 'owner.json')
	os.write_file(p_owner, json2.encode(bad_owner)) or { panic(err) }
	owner_failures := conformance.validate_competitive_matrix(
		matrix_path: p_owner
		schema_path: schema_path
	)
	assert owner_failures.any(it.contains('medvednikov_reserved'))
}

fn test_matrix_rejects_missing_mobile_competitor() {
	schema_path := os.join_path(@VMODROOT, 'competitive-matrix.schema.json')
	raw := os.read_file(os.join_path(@VMODROOT, 'competitive-matrix.json')) or { panic(err) }

	mut missing_base := (json2.decode[json2.Any](raw) or { panic(err) }).as_map().clone()
	mut bl := (missing_base['competitor_baselines'] or { json2.Any(map[string]json2.Any{}) }).as_map().clone()
	bl.delete('capacitor')
	missing_base['competitor_baselines'] = json2.Any(bl)

	mut missing_support := (json2.decode[json2.Any](raw) or { panic(err) }).as_map().clone()
	mut feats := (missing_support['features'] or { json2.Any([]json2.Any{}) }).as_array().clone()
	mut first := feats[0].as_map().clone()
	mut cs := (first['competitor_support'] or { json2.Any(map[string]json2.Any{}) }).as_map().clone()
	cs.delete('flutter')
	first['competitor_support'] = json2.Any(cs)
	feats[0] = json2.Any(first)
	missing_support['features'] = json2.Any(feats)

	tmp := make_temp_dir('matrix_mobile_comp')
	defer {
		os.rmdir_all(tmp) or {}
	}

	p_base := os.join_path(tmp, 'missing_base.json')
	os.write_file(p_base, json2.encode(missing_base)) or { panic(err) }
	base_failures := conformance.validate_competitive_matrix(
		matrix_path: p_base
		schema_path: schema_path
	)
	assert base_failures.any(it.contains('competitor_baselines') || it.contains('capacitor'))

	p_sup := os.join_path(tmp, 'missing_sup.json')
	os.write_file(p_sup, json2.encode(missing_support)) or { panic(err) }
	sup_failures := conformance.validate_competitive_matrix(
		matrix_path: p_sup
		schema_path: schema_path
	)
	assert sup_failures.any(it.contains('competitor_support') || it.contains('flutter'))
}

fn test_extract_vulpi_version_supports_vmod_version_v_and_legacy_cli() {
	ver, errs := conformance.extract_vulpi_version(
		vmod_text: "Module {\n\tname: 'vulpi'\n\tversion: '0.15.0'\n}\n"
		cli_text:  "pub fn info_text() string { return 'version: 0.15.0\\n' }\n"
	)
	assert errs == []
	assert ver or { '' } == '0.15.0'

	ver2, errs2 := conformance.extract_vulpi_version(
		vmod_text:      "Module {\n\tname: 'vulpi'\n\tversion: '0.15.0'\n}\n"
		version_v_text: "module main\npub const vulpi_version = '0.15.0'\n"
		cli_text:       "pub fn info_text() string { return 'version: \${vulpi_version}\\n' }\n"
	)
	assert errs2 == []
	assert ver2 or { '' } == '0.15.0'

	ver3, errs3 := conformance.extract_vulpi_version(
		vmod_text:      "Module {\n\tversion: '0.14.0'\n}\n"
		version_v_text: "pub const version = '0.15.0'\n"
	)
	assert ver3 == none
	assert errs3.any(it.contains('mismatched version constants'))
}

fn test_validate_website_release_links_legacy_and_astro() {
	errs_ok := conformance.validate_website_release_links('v0.15.0',
		website_files: {
			'index.html': '<a href="https://github.com/vulpi-apps/vulpi/releases/tag/v0.15.0">v0.15.0</a>'
		}
	)
	assert errs_ok == []

	errs_astro := conformance.validate_website_release_links('v0.15.0',
		website_files: {
			'src/data/releases.json': '{"latestTag": "v0.15.0"}'
		}
		pages_files:   {
			'index.html': '<meta http-equiv="refresh" content="0;url=https://vulpi-apps.github.io/">'
		}
	)
	assert errs_astro == []

	errs_bad := conformance.validate_website_release_links('v0.15.0',
		website_files: {
			'index.html': '<a href="https://github.com/vulpi-apps/vulpi/releases/tag/v0.13.0">v0.13.0</a>'
		}
	)
	assert errs_bad.any(it.contains('does not link latest release v0.15.0'))
}

fn test_repo_standards_allows_merged_sidecar_sql_and_rejects_competing_vulpi_plugin() {
	tmp := make_temp_dir('vulpi_boundary')
	defer {
		os.rmdir_all(tmp) or {}
	}
	root := os.join_path(tmp, 'vulpi')
	for d in ['plugins/sidecar', 'plugins/sql', 'schemas/v1', 'fuzz', 'skills', '.clusterfuzzlite',
		'bin'] {
		os.mkdir_all(os.join_path(root, d)) or { panic(err) }
	}
	bin_test := os.join_path(root, 'bin', 'test')
	os.write_file(bin_test, '#!/bin/sh\n') or { panic(err) }
	os.chmod(bin_test, 0o755) or { panic(err) }
	os.write_file(os.join_path(root, 'v.mod'), "Module {\n\tname: 'vulpi'\n\tversion: '0.15.0'\n\tdescription: 'Vulpi'\n\tlicense: 'MIT'\n}\n") or {
		panic(err)
	}
	os.write_file(os.join_path(root, 'LICENSE'), 'MIT License\n') or { panic(err) }
	os.write_file(os.join_path(root, 'README.md'), '# Vulpi\nLong enough description.\n') or {
		panic(err)
	}

	rep_ok := conformance.audit_repo(root, repo_name: 'vulpi', repo_type: 'vulpi-core')
	b_ok := find_check(rep_ok, '3.0-reserved-capability-boundary') or { panic('missing check') }
	assert b_ok.status == 'PASS'
	dirs_ok := find_check(rep_ok, '1.2-known-top-dirs') or { panic('missing check') }
	assert dirs_ok.status == 'PASS'

	os.mkdir_all(os.join_path(root, 'plugins', 'tray')) or { panic(err) }
	rep_bad := conformance.audit_repo(root, repo_name: 'vulpi', repo_type: 'vulpi-core')
	b_bad := find_check(rep_bad, '3.0-reserved-capability-boundary') or { panic('missing check') }
	assert b_bad.status == 'FAIL'
}

fn test_track_c_thin_adapter_boundary_accepts_thin_and_rejects_non_thin_or_unauthorized() {
	tmp := make_temp_dir('track_c')
	defer {
		os.rmdir_all(tmp) or {}
	}

	js_ok := os.join_path(tmp, 'js-ok')
	create_minimal_npm_repo(js_ok)
	for name in ['plugin-menu', 'plugin-dialog', 'plugin-notification', 'plugin-sidecar'] {
		create_thin_track_c_pkg(os.join_path(js_ok, 'packages', name), name: name)
	}
	rep_ok := conformance.audit_repo(js_ok, repo_name: 'js', repo_type: 'npm-sdk')
	c_ok := find_check(rep_ok, '3.0-reserved-npm-boundary') or { panic('missing check') }
	assert c_ok.status == 'PASS'

	for bad_slug in ['plugin-tray', 'plugin-sql', 'plugin-autostart', 'plugin-shortcuts'] {
		js_unauth := os.join_path(tmp, 'js-${bad_slug}')
		create_minimal_npm_repo(js_unauth)
		create_thin_track_c_pkg(os.join_path(js_unauth, 'packages', bad_slug), name: bad_slug)
		rep := conformance.audit_repo(js_unauth, repo_name: 'js', repo_type: 'npm-sdk')
		chk := find_check(rep, '3.0-reserved-npm-boundary') or { panic('missing check') }
		assert chk.status == 'FAIL'
	}

	invalid_variants := [
		TrackCPkgOpts{
			name: 'plugin-menu'
			deps: {
				'@vulpi-apps/api': json2.Any('0.14.2')
				'node-ffi-napi':   json2.Any('1.0.0')
			}
		},
		TrackCPkgOpts{
			name:          'plugin-menu'
			co_attributed: false
		},
		TrackCPkgOpts{
			name:          'plugin-menu'
			extra_rel:     'src/native.v'
			extra_content: 'module tray\n'
		},
		TrackCPkgOpts{
			name:    'plugin-menu'
			scripts: {
				'postinstall': json2.Any('node install.js')
			}
		},
	]
	for idx, opts in invalid_variants {
		js_bad := os.join_path(tmp, 'js-bad-${idx}')
		create_minimal_npm_repo(js_bad)
		create_thin_track_c_pkg(os.join_path(js_bad, 'packages', 'plugin-menu'), opts)
		rep := conformance.audit_repo(js_bad, repo_name: 'js', repo_type: 'npm-sdk')
		chk := find_check(rep, '3.0-reserved-npm-boundary') or { panic('missing check') }
		assert chk.status == 'FAIL'
	}
}

fn test_json_schema_conformance_validates_configs_and_capabilities() {
	sdir := vulpi_schemas_dir()
	if !os.is_dir(sdir) {
		return
	}

	tmp := make_temp_dir('json_schema_local')
	defer {
		os.rmdir_all(tmp) or {}
	}

	good_repo := os.join_path(tmp, 'examples-good')
	os.mkdir_all(os.join_path(good_repo, 'minimal', 'capabilities')) or { panic(err) }
	os.write_file(os.join_path(good_repo, 'README.md'), '# Examples\nSample apps.\n') or {
		panic(err)
	}
	os.write_file(os.join_path(good_repo, 'LICENSE'), 'MIT License\n') or { panic(err) }
	os.write_file(os.join_path(good_repo, 'minimal', 'vulpi.config.json'), json2.encode({
		'\$schema': json2.Any('https://vulpi-apps.github.io/schemas/v1/vulpi.config.schema.json')
		'id':       json2.Any('dev.vulpi.sample')
		'name':     json2.Any('sample')
		'version':  json2.Any('0.15.0')
		'entry':    json2.Any('main.v')
	})) or { panic(err) }
	os.write_file(os.join_path(good_repo, 'minimal', 'capabilities', 'default.json'), json2.encode({
		'\$schema': json2.Any('https://vulpi-apps.github.io/schemas/v1/capabilities.schema.json')
		'app_id':   json2.Any('dev.vulpi.sample')
		'allow':    json2.Any([
			json2.Any({
				'window':  json2.Any('main')
				'command': json2.Any('os.info')
			}),
		])
	})) or { panic(err) }

	rep_good := conformance.audit_repo(good_repo,
		repo_name:   'examples'
		repo_type:   'examples'
		schemas_dir: sdir
	)
	assert rep_good.summary['FAIL'] == 0
	assert rep_good.summary['WARN'] == 0

	bad_repo := os.join_path(tmp, 'examples-bad')
	os.mkdir_all(os.join_path(bad_repo, 'minimal', 'capabilities')) or { panic(err) }
	os.write_file(os.join_path(bad_repo, 'README.md'), '# Examples\nSample apps.\n') or {
		panic(err)
	}
	os.write_file(os.join_path(bad_repo, 'LICENSE'), 'MIT License\n') or { panic(err) }
	os.write_file(os.join_path(bad_repo, 'minimal', 'vulpi.config.json'), json2.encode({
		'\$schema':     json2.Any('https://example.com/wrong.schema.json')
		'id':           json2.Any('dev.vulpi.bad')
		'unknownField': json2.Any(true)
	})) or { panic(err) }
	os.write_file(os.join_path(bad_repo, 'minimal', 'capabilities', 'default.json'), json2.encode({
		'allow': json2.Any([
			json2.Any({
				'window':  json2.Any('main')
				'command': json2.Any('fs.read')
				'effect':  json2.Any('invalid_effect')
			}),
		])
	})) or { panic(err) }

	rep_bad := conformance.audit_repo(bad_repo,
		repo_name:   'examples'
		repo_type:   'examples'
		schemas_dir: sdir
	)
	valid_chk := find_check(rep_bad, '4.0-json-schemas-valid') or { panic('missing check') }
	assert valid_chk.status == 'FAIL'
}

fn test_json_schema_validator_standalone_draft_2020_12() {
	tmp := make_temp_dir('json_schema_standalone')
	defer {
		os.rmdir_all(tmp) or {}
	}
	sdir := os.join_path(tmp, 'schemas', 'v1')
	os.mkdir_all(sdir) or { panic(err) }

	cfg_schema := '{"\$schema":"https://json-schema.org/draft/2020-12/schema","type":"object","additionalProperties":false,"required":["id","name"],"properties":{"\$schema":{"type":"string"},"id":{"type":"string","pattern":"^[A-Za-z][A-Za-z0-9_-]*(\\\\.[A-Za-z0-9_-]+)+$"},"name":{"type":"string","minLength":1},"color":{"type":"string","pattern":"^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$"}}}'
	cap_schema := '{"\$schema":"https://json-schema.org/draft/2020-12/schema","type":"object","additionalProperties":false,"properties":{"\$schema":{"type":"string"},"app_id":{"type":"string"},"allow":{"type":"array","items":{"type":"object","required":["window","command"],"properties":{"window":{"type":"string"},"command":{"type":"string"},"effect":{"type":"string","enum":["allow","deny"]}}}}}}'

	os.write_file(os.join_path(sdir, 'vulpi.config.schema.json'), cfg_schema) or { panic(err) }
	os.write_file(os.join_path(sdir, 'capabilities.schema.json'), cap_schema) or { panic(err) }

	repo := os.join_path(tmp, 'examples')
	os.mkdir_all(os.join_path(repo, 'minimal', 'capabilities')) or { panic(err) }
	os.write_file(os.join_path(repo, 'README.md'), '# Examples\nSample apps.\n') or { panic(err) }
	os.write_file(os.join_path(repo, 'LICENSE'), 'MIT License\n') or { panic(err) }
	os.write_file(os.join_path(repo, 'minimal', 'vulpi.config.json'), '{"\$schema":"https://vulpi-apps.github.io/schemas/v1/vulpi.config.schema.json","id":"dev.vulpi.app","name":"app","color":"#112233"}') or {
		panic(err)
	}
	os.write_file(os.join_path(repo, 'minimal', 'capabilities', 'default.json'), '{"\$schema":"https://vulpi-apps.github.io/schemas/v1/capabilities.schema.json","app_id":"dev.vulpi.app","allow":[{"window":"main","command":"os.info","effect":"allow"}]}') or {
		panic(err)
	}

	rep_ok := conformance.audit_repo(repo,
		repo_name:   'examples'
		repo_type:   'examples'
		schemas_dir: sdir
	)
	assert rep_ok.summary['FAIL'] == 0
	assert rep_ok.summary['WARN'] == 0

	// Negative lookahead patterns & invalid color
	assert !(conformance.match_json_pattern('javascript', '^(?!(javascript|data|vbscript)$)[A-Za-z][A-Za-z0-9+.-]*$') or {
		panic(err)
	})
	assert conformance.match_json_pattern('vulpi', '^(?!(javascript|data|vbscript)$)[A-Za-z][A-Za-z0-9+.-]*$') or {
		panic(err)
	}
	assert !(conformance.match_json_pattern('../etc/passwd', '^(?!/)(?!.*\\.\\.).+$') or {
		panic(err)
	})
}

fn test_benchmarks_tauri_capabilities_fixture_excluded_from_vulpi_schema_check() {
	sdir := vulpi_schemas_dir()
	if !os.is_dir(sdir) {
		return
	}

	tmp := make_temp_dir('bench_tauri_exclude')
	defer {
		os.rmdir_all(tmp) or {}
	}
	bench_repo := os.join_path(tmp, 'benchmarks')
	os.mkdir_all(os.join_path(bench_repo, 'apps', 'tauri', 'capabilities')) or { panic(err) }
	os.write_file(os.join_path(bench_repo, 'README.md'), '# Benchmarks\nBenchmark harness.\n') or {
		panic(err)
	}
	os.write_file(os.join_path(bench_repo, 'LICENSE'), 'MIT License\n') or { panic(err) }
	os.write_file(os.join_path(bench_repo, 'bench.vsh'), '#!/usr/bin/env -S v run\n') or {
		panic(err)
	}
	os.write_file(os.join_path(bench_repo, 'apps', 'tauri', 'capabilities', 'default.json'),
		json2.encode({
			'identifier':  json2.Any('default')
			'description': json2.Any('Default capability for the Tauri benchmark window')
			'windows':     json2.Any([json2.Any('main')])
			'permissions': json2.Any([json2.Any('core:default')])
		})) or { panic(err) }

	rep := conformance.audit_repo(bench_repo,
		repo_name:   'benchmarks'
		repo_type:   'benchmarks'
		schemas_dir: sdir
	)
	assert rep.summary['FAIL'] == 0
	assert rep.summary['WARN'] == 0
	assert !rep.checks.any(it.id == '4.0-json-schemas-valid')
}

fn test_repo_standards_checks_benchmarks_and_examples_top_dirs() {
	tmp := make_temp_dir('bench_ex_dirs')
	defer {
		os.rmdir_all(tmp) or {}
	}

	bench_ok := os.join_path(tmp, 'benchmarks')
	for d in ['apps', 'binary-ipc-bench', 'e2e-ipc-bench', 'tests'] {
		os.mkdir_all(os.join_path(bench_ok, d)) or { panic(err) }
	}
	os.write_file(os.join_path(bench_ok, 'README.md'), '# Benchmarks\nBenchmark suite.\n') or {
		panic(err)
	}
	os.write_file(os.join_path(bench_ok, 'LICENSE'), 'MIT License\n') or { panic(err) }
	os.write_file(os.join_path(bench_ok, 'bench.vsh'), '#!/usr/bin/env -S v run\n') or { panic(err) }

	rep_b_ok := conformance.audit_repo(bench_ok,
		repo_name: 'benchmarks'
		repo_type: 'benchmarks'
	)
	assert rep_b_ok.summary['FAIL'] == 0

	os.mkdir_all(os.join_path(bench_ok, 'unexpected-bench-dir')) or { panic(err) }
	rep_b_bad := conformance.audit_repo(bench_ok,
		repo_name: 'benchmarks'
		repo_type: 'benchmarks'
	)
	b_chk := find_check(rep_b_bad, '1.2-known-top-dirs') or { panic('missing check') }
	assert b_chk.status == 'FAIL'

	ex_ok := os.join_path(tmp, 'examples')
	for d in ['mobile-probe', 'mobile-showcase'] {
		os.mkdir_all(os.join_path(ex_ok, d)) or { panic(err) }
	}
	os.write_file(os.join_path(ex_ok, 'README.md'), '# Examples\nSample apps.\n') or { panic(err) }
	os.write_file(os.join_path(ex_ok, 'LICENSE'), 'MIT License\n') or { panic(err) }

	rep_e_ok := conformance.audit_repo(ex_ok, repo_name: 'examples', repo_type: 'examples')
	assert rep_e_ok.summary['FAIL'] == 0

	os.mkdir_all(os.join_path(ex_ok, 'unexpected-example-dir')) or { panic(err) }
	rep_e_bad := conformance.audit_repo(ex_ok, repo_name: 'examples', repo_type: 'examples')
	e_chk := find_check(rep_e_bad, '1.2-known-top-dirs') or { panic('missing check') }
	assert e_chk.status == 'FAIL'
}

fn test_conformance_self_audit_passes() {
	rep := conformance.audit_repo(@VMODROOT, repo_name: 'conformance', repo_type: 'conformance')
	assert rep.summary['FAIL'] == 0
}
