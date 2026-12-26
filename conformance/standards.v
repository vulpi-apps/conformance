module conformance

import json2
import os

pub const pinned_v_sha = 'd339825c9603448b2cbff630078ffc2b746d5269'
pub const allowed_v_shas = [pinned_v_sha]!

pub const vulpi_known_top_level_dirs = [
	'.clusterfuzzlite',
	'.github',
	'assets',
	'bin',
	'bundler',
	'capabilities',
	'cmd',
	'docs',
	'examples',
	'fuzz',
	'ipc',
	'platform',
	'plugins',
	'runtime',
	'schemas',
	'skills',
	'tools',
	'updater',
	'webview',
	'window',
]!

pub const benchmarks_known_top_level_dirs = [
	'.github',
	'apps',
	'benchlib',
	'binary-ipc-bench',
	'e2e-ipc-bench',
	'ipc-bench',
	'results',
	'scripts',
	'tests',
]!

pub const examples_known_top_level_dirs = [
	'.github',
	'ai-app-playground',
	'desktop-notes-studio',
	'ipc-echo',
	'markdown-editor',
	'minimal',
	'mobile-probe',
	'mobile-showcase',
	'multimedia-studio',
	'multi-window',
	'notes',
	'plugin-bridge',
	'streaming-workbench',
]!

// @medvednikov's merged V capability modules under vulpi/plugins/
pub const merged_medvednikov_v_plugins = [
	'sidecar',
	'sql',
]!

// Authorized Track C thin TypeScript IPC adapter packages in vulpi-apps/js/packages/
pub const authorized_track_c_npm_adapters = [
	'plugin-menu',
	'plugin-dialog',
	'plugin-notification',
	'plugin-sidecar',
]!

pub const reserved_capability_plugin_slugs = [
	'tray',
	'system-tray',
	'system_tray',
	'menu',
	'menus',
	'dialog',
	'dialogs',
	'clipboard',
	'notification',
	'notifications',
	'shortcut',
	'shortcuts',
	'global_shortcut',
	'global-shortcut',
	'global_shortcuts',
	'global-shortcuts',
	'shell',
	'sidecar',
	'sidecars',
	'sql',
	'sqlite',
	'secure_storage',
	'secure-storage',
	'keychain',
	'deep_link',
	'deep-link',
	'deep_links',
	'deep-links',
	'autostart',
	'single_instance',
	'single-instance',
	'window_state',
	'window-state',
	'window_bounds',
	'window-bounds',
	'dnd',
	'drag_and_drop',
	'drag-and-drop',
	'file_drop',
	'file-drop',
]!

pub const native_code_extensions = [
	'.v',
	'.c',
	'.cpp',
	'.cc',
	'.cxx',
	'.h',
	'.hpp',
	'.m',
	'.mm',
	'.rs',
	'.go',
	'.o',
	'.a',
	'.so',
	'.dylib',
	'.dll',
	'.exe',
]!

pub const valid_repo_types = [
	'vulpi-core',
	'npm-sdk',
	'examples',
	'benchmarks',
	'conformance',
	'website',
	'portal',
	'dot-github',
	'github-action',
	'homebrew-tap',
	'aur-package',
]!

const skip_walk_dirs = [
	'.git',
	'node_modules',
	'dist',
	'target',
	'.astro',
	'__pycache__',
	'build',
]!

const canonical_schema_ids = {
	'vulpi.config.schema.json':      [
		'https://vulpi-apps.github.io/schemas/v1/vulpi.config.schema.json',
		'schemas/vulpi.config.schema.json',
	]
	'capabilities.schema.json':      [
		'https://vulpi-apps.github.io/schemas/v1/capabilities.schema.json',
		'schemas/capabilities.schema.json',
	]
	'updater.schema.json':           [
		'https://vulpi-apps.github.io/schemas/v1/updater.schema.json',
		'schemas/updater.schema.json',
	]
	'resource-manifest.schema.json': [
		'https://vulpi-apps.github.io/schemas/v1/resource-manifest.schema.json',
		'schemas/resource-manifest.schema.json',
	]
}

// CheckResult represents a single repository standards check outcome.
pub struct CheckResult {
pub:
	id       string
	category string
	status   string // PASS, FAIL, WARN, SKIP
	detail   string
	severity string = 'mandatory'
}

// RepoReport aggregates all standards check results for a single repository.
pub struct RepoReport {
pub:
	repo_name string
	repo_path string
	repo_type string
pub mut:
	checks  []CheckResult
	summary map[string]int
}

// AuditOptions configures `audit_repo`.
@[params]
pub struct AuditOptions {
pub:
	repo_name   string
	repo_type   string
	schemas_dir string
}

// RepoTarget pairs a local repository path with its canonical name.
pub struct RepoTarget {
pub:
	path string
	name string
}

// VmodData holds parsed metadata from a V `v.mod` file.
pub struct VmodData {
pub mut:
	fields       map[string]string
	dependencies []string
}

// add records a check result on the report.
pub fn (mut r RepoReport) add(check_id string, category string, passed bool, detail string, severity string, skip bool) {
	status := if skip {
		'SKIP'
	} else if passed {
		'PASS'
	} else if severity == 'recommended' {
		'WARN'
	} else {
		'FAIL'
	}
	r.checks << CheckResult{
		id:       check_id
		category: category
		status:   status
		detail:   detail
		severity: severity
	}
}

// finalize computes PASS/FAIL/WARN/SKIP counts in `summary`.
pub fn (mut r RepoReport) finalize() {
	mut counts := {
		'PASS': 0
		'FAIL': 0
		'WARN': 0
		'SKIP': 0
	}
	for c in r.checks {
		counts[c.status] = (counts[c.status] or { 0 }) + 1
	}
	r.summary = counts.move()
}

fn read_text_lossy(path string) string {
	return os.read_file(path) or { '' }
}

// parse_vmod parses fields and dependencies from `v.mod` text.
pub fn parse_vmod(vmod_text string) VmodData {
	mut data := VmodData{}
	target_keys := ['name', 'description', 'version', 'license', 'repo_url']
	for raw_line in vmod_text.split_into_lines() {
		line := raw_line.trim_space()
		colon_idx := line.index(':') or { continue }
		key := line[..colon_idx].trim_space()
		if key in target_keys {
			rest := line[colon_idx + 1..].trim_space()
			if val := extract_single_quoted(rest) {
				data.fields[key] = val
			}
		}
	}
	if dep_idx := vmod_text.index('dependencies') {
		rest := vmod_text[dep_idx..]
		if lb := rest.index('[') {
			if rb := rest.index_after(']', lb) {
				inner := rest[lb + 1..rb]
				mut pos := 0
				for pos < inner.len {
					if q1 := inner.index_after("'", pos) {
						if q2 := inner.index_after("'", q1 + 1) {
							data.dependencies << inner[q1 + 1..q2]
							pos = q2 + 1
							continue
						}
					}
					break
				}
			}
		}
	}
	return data
}

fn extract_single_quoted(s string) ?string {
	q1 := s.index("'") or { return none }
	q2 := s.index_after("'", q1 + 1) or { return none }
	return s[q1 + 1..q2]
}

// infer_repo_type infers the vulpi-apps repository type from its name and contents.
pub fn infer_repo_type(name string, path string) string {
	if name == '.github' || os.exists(os.join_path(path, 'profile', 'README.md')) {
		return 'dot-github'
	}
	if name == 'vulpi' && os.exists(os.join_path(path, 'v.mod')) {
		return 'vulpi-core'
	}
	if name == 'action' || os.exists(os.join_path(path, 'action.yml')) {
		return 'github-action'
	}
	if name == 'homebrew-tap' || os.is_dir(os.join_path(path, 'Formula')) {
		return 'homebrew-tap'
	}
	if name == 'aur-package'
		|| (os.exists(os.join_path(path, 'vulpi', 'PKGBUILD'))
			&& os.exists(os.join_path(path, 'vulpi-bin', 'PKGBUILD'))) {
		return 'aur-package'
	}
	if name == 'js'
		|| (os.exists(os.join_path(path, 'package.json'))
			&& (os.exists(os.join_path(path, 'packages'))
				|| os.exists(os.join_path(path, 'src', 'index.ts')))) {
		return 'npm-sdk'
	}
	if name == 'conformance' || os.exists(os.join_path(path, 'competitive-matrix.json')) {
		return 'conformance'
	}
	if name == 'benchmarks' || os.exists(os.join_path(path, 'bench.vsh')) {
		return 'benchmarks'
	}
	if name == 'examples' {
		return 'examples'
	}
	if name == 'vulpi-apps.github.io' {
		return 'portal'
	}
	if name == 'website' || os.exists(os.join_path(path, 'astro.config.mjs'))
		|| os.exists(os.join_path(path, 'index.html')) {
		return 'website'
	}
	return 'vulpi-core'
}

// find_vulpi_schemas_dir locates `vulpi/schemas/v1` from explicit path, env, or standard locations.
pub fn find_vulpi_schemas_dir(root string, explicit_dir string) ?string {
	mut candidates := []string{}
	if explicit_dir != '' {
		candidates << explicit_dir
	}
	env_dir := os.getenv('VULPI_SCHEMAS_DIR')
	if env_dir != '' {
		candidates << env_dir
	}
	home := os.home_dir()
	candidates << [
		os.join_path(root, 'schemas', 'v1'),
		os.join_path(os.dir(root), 'vulpi', 'schemas', 'v1'),
		os.join_path(home, '.ai-workspace', 'repos', 'github.com', 'vulpi-apps', 'vulpi',
			'schemas', 'v1'),
		os.join_path(home, '.vmodules', 'vulpi', 'schemas', 'v1'),
	]
	for cand in candidates {
		if os.exists(os.join_path(cand, 'vulpi.config.schema.json'))
			&& os.exists(os.join_path(cand, 'capabilities.schema.json')) {
			return cand
		}
	}
	return none
}

// verify_thin_track_c_adapter checks that a Track C npm package is strictly a thin TypeScript IPC adapter.
pub fn verify_thin_track_c_adapter(pkg_dir string) (bool, string) {
	pkg_json_path := os.join_path(pkg_dir, 'package.json')
	if !os.exists(pkg_json_path) {
		return false, 'missing package.json'
	}
	pkg_raw := os.read_file(pkg_json_path) or { return false, 'cannot read package.json: ${err}' }
	pkg_any := json2.decode[json2.Any](pkg_raw) or {
		return false, 'invalid package.json: ${err}'
	}
	if pkg_any !is map[string]json2.Any {
		return false, 'package.json must be a JSON object'
	}
	pkg := pkg_any.as_map()

	deps_any := pkg['dependencies'] or { json2.Any(json2.null) }
	if deps_any !is map[string]json2.Any {
		return false, "dependencies must contain only '@vulpi-apps/api'"
	}
	deps := deps_any.as_map()
	if deps.len != 1 || '@vulpi-apps/api' !in deps {
		mut got_keys := deps.keys()
		got_keys.sort()
		return false, "dependencies must contain only '@vulpi-apps/api' (got ${got_keys})"
	}

	for extra_key in ['optionalDependencies', 'peerDependencies'] {
		if extra := pkg[extra_key] {
			if extra is map[string]json2.Any && extra.len > 0 {
				mut ek := extra.keys()
				ek.sort()
				return false, 'unexpected ${extra_key}: ${ek}'
			}
		}
	}

	if scripts_any := pkg['scripts'] {
		if scripts_any is map[string]json2.Any {
			for sname, scmd in scripts_any {
				if sname in ['preinstall', 'install', 'postinstall'] {
					return false, "forbidden lifecycle script '${sname}'"
				}
				cmd_str := scmd.str()
				for tok in ['node-gyp', 'cmake', 'cargo', 'gcc', 'clang'] {
					if cmd_str.contains(tok) {
						return false, "native build command in script '${sname}'"
					}
				}
			}
		}
	}

	desc := (pkg['description'] or { json2.Any('') }).str()
	readme_path := os.join_path(pkg_dir, 'README.md')
	readme_txt := if os.exists(readme_path) { read_text_lossy(readme_path) } else { '' }
	if !desc.to_lower().contains('@medvednikov')
		&& !readme_txt.to_lower().contains('@medvednikov') {
		return false, "missing explicit '@medvednikov' co-attribution in package.json or README.md"
	}

	mut files := []string{}
	walk_files_filtered(pkg_dir, ['node_modules', 'dist', '.git'], mut files)
	mut has_ts_src := false
	for fpath in files {
		rel := rel_path(pkg_dir, fpath)
		base := os.base(fpath)
		ext := os.file_ext(fpath).to_lower()
		if base == 'binding.gyp' || ext in native_code_extensions {
			return false, "forbidden native file '${rel}'"
		}
		parts := rel.split(os.path_separator)
		if 'src' in parts && ext == '.ts' {
			has_ts_src = true
		}
	}
	if !has_ts_src {
		return false, 'missing TypeScript adapter sources under src/*.ts'
	}
	return true, 'verified thin TypeScript IPC adapter delegated to @vulpi-apps/api + @medvednikov'
}

fn check_json_schemas(mut report RepoReport, root string, schemas_dir string) {
	resolved_dir := find_vulpi_schemas_dir(root, schemas_dir) or { '' }

	if report.repo_type == 'vulpi-core' {
		v1_dir := os.join_path(root, 'schemas', 'v1')
		expected_schemas := [
			'vulpi.config.schema.json',
			'capabilities.schema.json',
			'updater.schema.json',
			'resource-manifest.schema.json',
		]
		mut schema_errors := []string{}
		for sname in expected_schemas {
			spath := os.join_path(v1_dir, sname)
			if !os.exists(spath) {
				schema_errors << 'missing schemas/v1/${sname}'
				continue
			}
			sraw := os.read_file(spath) or {
				schema_errors << '${sname}: cannot read (${err})'
				continue
			}
			sobj_any := json2.decode[json2.Any](sraw) or {
				schema_errors << '${sname}: invalid JSON (${err})'
				continue
			}
			if sobj_any !is map[string]json2.Any {
				schema_errors << '${sname}: schema root must be an object'
				continue
			}
			sobj := sobj_any.as_map()
			for serr in check_schema_draft_2020_12(sobj) {
				schema_errors << '${sname}: ${serr}'
			}
			if examples_any := sobj['examples'] {
				if examples_any is []json2.Any {
					for idx, ex in examples_any {
						for err in validate_json_against_schema(ex, sobj) {
							schema_errors << '${sname} example[${idx}]: ${err}'
						}
					}
				}
			}
		}
		report.add('4.0-json-schemas-defs', 'JSON Schemas', schema_errors.len == 0, if schema_errors.len == 0 {
			'All 4 Draft 2020-12 v1 schemas and inline examples valid'
		} else {
			schema_errors.join('; ')
		}, 'mandatory', false)
	}

	mut json_files := []string{}
	walk_files_filtered(root, ['.git', 'node_modules', 'dist', 'target', '.astro', '__pycache__'], mut
		json_files)
	json_files.sort()

	mut config_paths := []string{}
	mut config_schemas := []string{}
	for p in json_files {
		if !p.ends_with('.json') {
			continue
		}
		rel := rel_path(root, p)
		rel_parts := rel.split(os.path_separator)
		// Competitor fixtures (e.g. benchmarks/apps/tauri/capabilities/default.json) use Tauri v2 schemas, not Vulpi.
		if 'src-tauri' in rel_parts || (report.repo_type == 'benchmarks' && 'tauri' in rel_parts) {
			continue
		}
		fname := os.base(p)
		parent_name := os.base(os.dir(p))
		if fname == 'vulpi.config.json' {
			config_paths << p
			config_schemas << 'vulpi.config.schema.json'
		} else if fname == 'vulpi.capabilities.json' || parent_name == 'capabilities' {
			config_paths << p
			config_schemas << 'capabilities.schema.json'
		}
	}

	if config_paths.len == 0 {
		return
	}

	if resolved_dir == '' {
		report.add('4.0-json-schemas-valid', 'JSON Schemas', false, 'Found ${config_paths.len} config/capabilities manifests but could not locate vulpi/schemas/v1/',
			'mandatory', false)
		return
	}

	mut loaded_schemas := map[string]map[string]json2.Any{}
	for sname in ['vulpi.config.schema.json', 'capabilities.schema.json'] {
		raw := read_text_lossy(os.join_path(resolved_dir, sname))
		parsed := json2.decode[json2.Any](raw) or { map[string]json2.Any{} }
		loaded_schemas[sname] = parsed.as_map()
	}

	mut violations := []string{}
	mut missing_schema_uri := []string{}
	for i, fpath in config_paths {
		sname := config_schemas[i]
		rel := rel_path(root, fpath)
		raw := os.read_file(fpath) or {
			violations << '${rel}: cannot read (${err})'
			continue
		}
		data := json2.decode[json2.Any](raw) or {
			violations << '${rel}: invalid JSON (${err})'
			continue
		}
		schema := (loaded_schemas[sname] or { map[string]json2.Any{} }).clone()
		for err in validate_json_against_schema(data, schema) {
			violations << '${rel}: ${err}'
		}
		if data is map[string]json2.Any {
			if sv := data['\$schema'] {
				allowed_ids := canonical_schema_ids[sname] or { []string{} }
				if sv.str() !in allowed_ids {
					violations << "${rel}: unexpected \$schema='${sv.str()}' (expected one of ${allowed_ids})"
				}
			} else {
				missing_schema_uri << rel
			}
		}
	}

	report.add('4.0-json-schemas-valid', 'JSON Schemas', violations.len == 0, if violations.len == 0 {
		'Validated ${config_paths.len} manifests against Draft 2020-12 schemas with 0 violations'
	} else {
		violations.join('; ')
	}, 'mandatory', false)

	report.add('4.0-json-schemas-header', 'JSON Schemas', missing_schema_uri.len == 0,
		if missing_schema_uri.len == 0 {
			'All ${config_paths.len} manifests declare canonical \$schema'
		} else {
			'Manifests missing optional \$schema URI: ${missing_schema_uri}'
		}, 'recommended', false)
}

fn check_workflows_common(mut report RepoReport, root string) {
	wf_dir := os.join_path(root, '.github', 'workflows')
	mut all_wfs := []string{}
	if os.is_dir(wf_dir) {
		entries := os.ls(wf_dir) or { []string{} }
		for e in entries {
			if e.ends_with('.yml') || e.ends_with('.yaml') {
				all_wfs << os.join_path(wf_dir, e)
			}
		}
		all_wfs.sort()
	}

	mut has_systemd_in_ci := false
	mut unpinned_actions := []string{}
	for w in all_wfs {
		txt := read_text_lossy(w)
		if txt.contains('systemd-run') {
			has_systemd_in_ci = true
		}
		wname := os.base(w)
		for action_ref in extract_workflow_uses(txt) {
			parts := action_ref.split('@')
			if parts.len == 2 {
				action := parts[0]
				ref := parts[1]
				if !is_40_char_hex(ref) {
					unpinned_actions << '${wname}:${action}@${ref}'
				}
			}
		}
	}

	report.add('8.0-no-systemd-in-ci', 'CI Workflows', !has_systemd_in_ci, 'No systemd-run inside .github/workflows/',
		'mandatory', false)
	sev := if all_wfs.len == 0 { 'recommended' } else { 'mandatory' }
	report.add('8.0-pinned-actions', 'CI Workflows', unpinned_actions.len == 0, if unpinned_actions.len == 0 {
		'All workflow actions pinned by 40-char SHA'
	} else {
		'Unpinned actions: ${unpinned_actions}'
	}, sev, false)
}

fn extract_workflow_uses(txt string) []string {
	mut out := []string{}
	for raw_line in txt.split_into_lines() {
		trimmed := raw_line.trim_space()
		if trimmed.starts_with('#') {
			continue
		}
		idx := trimmed.index('uses:') or { continue }
		// Ensure `uses:` is preceded by start-of-line or `-` / whitespace (YAML key).
		if idx > 0 {
			prefix := trimmed[..idx].trim_space()
			if prefix != '' && prefix != '-' {
				continue
			}
		}
		mut rest := trimmed[idx + 'uses:'.len..].trim_space()
		if hash_idx := rest.index('#') {
			rest = rest[..hash_idx].trim_space()
		}
		rest = rest.trim('\'"')
		if at_idx := rest.index('@') {
			action := rest[..at_idx].trim_space()
			ref := rest[at_idx + 1..].trim_space()
			if action.contains('/') && ref != '' {
				out << '${action}@${ref}'
			}
		}
	}
	return out
}

fn is_40_char_hex(s string) bool {
	if s.len != 40 {
		return false
	}
	for ch in s {
		is_digit := ch >= `0` && ch <= `9`
		is_hex := ch >= `a` && ch <= `f`
		if !is_digit && !is_hex {
			return false
		}
	}
	return true
}

fn check_common_docs(mut report RepoReport, root string, require_license bool) {
	readme := os.join_path(root, 'README.md')
	readme_exists := os.exists(readme)
	readme_ok := readme_exists && os.file_size(readme) > 20
	report.add('2.1-readme', 'Docs', readme_ok, 'README.md exists=${readme_exists}', 'mandatory',
		false)
	if require_license {
		lic := os.join_path(root, 'LICENSE')
		lic_exists := os.exists(lic)
		lic_ok := lic_exists && read_text_lossy(lic).contains('MIT')
		report.add('1.3-license', 'Manifest', lic_ok, if lic_exists {
			'LICENSE exists with MIT terms'
		} else {
			'Missing LICENSE'
		}, 'mandatory', false)
	}
}

fn list_unregistered_top_dirs(root string, known []string) []string {
	entries := os.ls(root) or { return []string{} }
	mut unregistered := []string{}
	for name in entries {
		if name in skip_walk_dirs {
			continue
		}
		full := os.join_path(root, name)
		if os.is_dir(full) && name !in known {
			unregistered << name
		}
	}
	unregistered.sort()
	return unregistered
}

fn check_vulpi_core(mut report RepoReport, root string, schemas_dir string) {
	vmod_path := os.join_path(root, 'v.mod')
	if os.exists(vmod_path) {
		vmod := parse_vmod(read_text_lossy(vmod_path))
		name := vmod.fields['name'] or { '' }
		license := vmod.fields['license'] or { '' }
		version := vmod.fields['version'] or { '' }
		desc := vmod.fields['description'] or { '' }
		report.add('1.1-vmod-name', 'Manifest', name == 'vulpi', "v.mod name='${name}' (expected 'vulpi')",
			'mandatory', false)
		report.add('1.1-vmod-license', 'Manifest', license == 'MIT', "v.mod license='${license}'",
			'mandatory', false)
		report.add('1.1-vmod-version', 'Manifest', version != '' && desc != '', "v.mod version='${version}'",
			'mandatory', false)
	} else {
		report.add('1.1-vmod-exists', 'Manifest', false, 'Missing root v.mod', 'mandatory',
			false)
	}

	check_common_docs(mut report, root, true)

	gov_docs := [
		['2.2-agents', 'AGENTS.md'],
		['2.3-status', 'STATUS.md'],
		['2.4-blockers', 'BLOCKERS.md'],
	]
	for item in gov_docs {
		cid := item[0]
		rel := item[1]
		p := os.join_path(root, rel)
		exists := os.exists(p)
		report.add(cid, 'Governance Docs', exists && os.file_size(p) > 20, '${rel} exists=${exists}',
			'mandatory', false)
	}

	unregistered := list_unregistered_top_dirs(root, vulpi_known_top_level_dirs[..])
	report.add('1.2-known-top-dirs', 'Layout', unregistered.len == 0, if unregistered.len == 0 {
		'All top-level dirs match knownTopLevelDirs'
	} else {
		'Unregistered top-level dirs: ${unregistered}'
	}, 'mandatory', false)

	plugins_dir := os.join_path(root, 'plugins')
	mut competing_plugin_dirs := []string{}
	mut merged_reserved_dirs := []string{}
	if os.is_dir(plugins_dir) {
		mut children := os.ls(plugins_dir) or { []string{} }
		children.sort()
		for child in children {
			if !os.is_dir(os.join_path(plugins_dir, child)) {
				continue
			}
			lname := child.to_lower()
			if lname in merged_medvednikov_v_plugins {
				merged_reserved_dirs << child
			} else if lname in reserved_capability_plugin_slugs {
				competing_plugin_dirs << child
			}
		}
	}
	report.add('3.0-reserved-capability-boundary', 'Ownership Boundary', competing_plugin_dirs.len == 0,
		if competing_plugin_dirs.len == 0 {
			'Zero unauthorized reserved capability plugin dirs (merged @medvednikov V modules: ${merged_reserved_dirs})'
		} else {
			'Unauthorized competing reserved plugin dirs found: ${competing_plugin_dirs}'
		}, 'mandatory', false)

	bin_test := os.join_path(root, 'bin', 'test')
	bin_ok := os.exists(bin_test) && os.is_executable(bin_test)
	report.add('5.1-bin-test', 'Tooling', bin_ok, 'bin/test executable=${bin_ok}', 'mandatory',
		false)

	check_json_schemas(mut report, root, schemas_dir)
	check_workflows_common(mut report, root)
}

fn check_npm_sdk(mut report RepoReport, root string, schemas_dir string) {
	check_common_docs(mut report, root, true)
	pkg_json := os.join_path(root, 'package.json')
	mut pkg_ok := false
	if os.exists(pkg_json) {
		if parsed := json2.decode[json2.Any](read_text_lossy(pkg_json)) {
			if parsed is map[string]json2.Any {
				name_val := (parsed['name'] or { json2.Any('') }).str()
				pkg_ok = name_val != ''
			}
		}
	}

	mut forbidden_pkgs := []string{}
	mut verified_track_c := []string{}
	mut invalid_track_c := []string{}

	packages_dir := os.join_path(root, 'packages')
	if os.is_dir(packages_dir) {
		mut children := os.ls(packages_dir) or { []string{} }
		children.sort()
		for p in children {
			pdir := os.join_path(packages_dir, p)
			if !os.is_dir(pdir) {
				continue
			}
			if p in authorized_track_c_npm_adapters {
				ok, reason := verify_thin_track_c_adapter(pdir)
				if ok {
					verified_track_c << p
				} else {
					invalid_track_c << '${p}: ${reason}'
				}
			} else if p.starts_with('plugin-') {
				slug := p['plugin-'.len..].to_lower()
				if slug in reserved_capability_plugin_slugs {
					forbidden_pkgs << p
				}
			}
		}
	}

	report.add('1.1-package-json', 'Manifest', pkg_ok, 'package.json valid=${pkg_ok}',
		'mandatory', false)
	boundary_ok := forbidden_pkgs.len == 0 && invalid_track_c.len == 0
	mut boundary_detail := ''
	if !boundary_ok {
		mut details := []string{}
		if forbidden_pkgs.len > 0 {
			details << 'unauthorized reserved npm packages: ${forbidden_pkgs}'
		}
		if invalid_track_c.len > 0 {
			details << 'invalid Track C adapters: ${invalid_track_c}'
		}
		boundary_detail = details.join('; ')
	} else if verified_track_c.len > 0 {
		boundary_detail = 'No unauthorized reserved npm packages; verified thin Track C adapters: ${verified_track_c}'
	} else {
		boundary_detail = 'No reserved capability npm plugin packages'
	}
	report.add('3.0-reserved-npm-boundary', 'Ownership Boundary', boundary_ok, boundary_detail,
		'mandatory', false)

	check_json_schemas(mut report, root, schemas_dir)
	check_workflows_common(mut report, root)
}

fn check_dot_github(mut report RepoReport, root string) {
	items := [
		['ORG-profile-readme', 'profile/README.md'],
		['ORG-takeover-audit', 'TAKEOVER_AUDIT.md'],
		['ORG-engineering-standards', 'ENGINEERING_STANDARDS.md'],
		['ORG-ownership-matrix', 'OWNERSHIP_MATRIX.md'],
		['ORG-contributing', 'CONTRIBUTING.md'],
		['ORG-security', 'SECURITY.md'],
		['ORG-coc', 'CODE_OF_CONDUCT.md'],
		['ORG-governance', 'GOVERNANCE.md'],
		['ORG-danger-core', 'danger/danger-core.mjs'],
		['ORG-dangerfile', 'danger/dangerfile.js'],
		['ORG-danger-test', 'danger/dangerfile.test.mjs'],
		['ORG-megalinter', '.mega-linter.yml'],
		['ORG-editorconfig', '.editorconfig'],
	]
	for item in items {
		cid := item[0]
		rel := item[1]
		exists := os.exists(os.join_path(root, rel))
		report.add(cid, 'Org Health', exists, '${rel} exists=${exists}', 'mandatory',
			false)
	}
	check_workflows_common(mut report, root)
}

fn check_conformance(mut report RepoReport, root string) {
	check_common_docs(mut report, root, true)
	items := [
		['CONF-vmod', 'v.mod'],
		['CONF-check-vsh', 'check.vsh'],
		['CONF-standards-vsh', 'check_repo_standards.vsh'],
		['CONF-matrix-schema', 'competitive-matrix.schema.json'],
		['CONF-matrix-json', 'competitive-matrix.json'],
		['CONF-tests', 'conformance_test.v'],
	]
	for item in items {
		cid := item[0]
		rel := item[1]
		exists := os.exists(os.join_path(root, rel))
		report.add(cid, 'Conformance', exists, '${rel} exists=${exists}', 'mandatory',
			false)
	}
	check_workflows_common(mut report, root)
}

fn check_generic_repo(mut report RepoReport, root string, schemas_dir string) {
	check_common_docs(mut report, root, report.repo_type != 'portal')
	if report.repo_type == 'benchmarks' {
		report.add('BENCH-vsh', 'Benchmarks', os.exists(os.join_path(root, 'bench.vsh')),
			'bench.vsh exists', 'mandatory', false)
		unregistered := list_unregistered_top_dirs(root, benchmarks_known_top_level_dirs[..])
		report.add('1.2-known-top-dirs', 'Layout', unregistered.len == 0, if unregistered.len == 0 {
			'All top-level dirs match benchmarks knownTopLevelDirs'
		} else {
			'Unregistered top-level dirs: ${unregistered}'
		}, 'mandatory', false)
	} else if report.repo_type == 'examples' {
		unregistered := list_unregistered_top_dirs(root, examples_known_top_level_dirs[..])
		report.add('1.2-known-top-dirs', 'Layout', unregistered.len == 0, if unregistered.len == 0 {
			'All top-level dirs match examples knownTopLevelDirs'
		} else {
			'Unregistered top-level dirs: ${unregistered}'
		}, 'mandatory', false)
	} else if report.repo_type == 'website' {
		has_site := os.exists(os.join_path(root, 'index.html'))
			|| os.exists(os.join_path(root, 'astro.config.mjs'))
		report.add('WEB-entry', 'Website', has_site, 'Website entrypoint present=${has_site}',
			'mandatory', false)
	} else if report.repo_type == 'portal' {
		has_wf := os.exists(os.join_path(root, '.github', 'workflows'))
		report.add('PORTAL-wf', 'Portal', has_wf, 'Pages workflow dir exists=${has_wf}',
			'mandatory', false)
	} else if report.repo_type == 'github-action' {
		report.add('ACT-yml', 'Action', os.exists(os.join_path(root, 'action.yml')),
			'action.yml exists', 'mandatory', false)
		report.add('ACT-pkg', 'Action', os.exists(os.join_path(root, 'package.json')),
			'package.json exists', 'mandatory', false)
	} else if report.repo_type == 'homebrew-tap' {
		fdir := os.join_path(root, 'Formula')
		mut formula_count := 0
		if os.is_dir(fdir) {
			entries := os.ls(fdir) or { []string{} }
			for e in entries {
				if e.ends_with('.rb') {
					formula_count++
				}
			}
		}
		report.add('BREW-formula', 'Homebrew', formula_count >= 1, 'Formula/*.rb count=${formula_count}',
			'mandatory', false)
	} else if report.repo_type == 'aur-package' {
		for pkg in ['vulpi', 'vulpi-bin'] {
			has_pkg := os.exists(os.join_path(root, pkg, 'PKGBUILD'))
				&& os.exists(os.join_path(root, pkg, '.SRCINFO'))
			report.add('AUR-${pkg}', 'AUR', has_pkg, '${pkg}/PKGBUILD + .SRCINFO present=${has_pkg}',
				'mandatory', false)
		}
	}

	check_json_schemas(mut report, root, schemas_dir)
	check_workflows_common(mut report, root)
}

// audit_repo audits a local repository against vulpi-apps standards.
pub fn audit_repo(path string, opts AuditOptions) RepoReport {
	root := os.real_path(path)
	name := if opts.repo_name != '' { opts.repo_name } else { os.base(root) }
	rtype := if opts.repo_type != '' { opts.repo_type } else { infer_repo_type(name, root) }
	mut report := RepoReport{
		repo_name: name
		repo_path: root
		repo_type: rtype
	}

	match rtype {
		'vulpi-core' { check_vulpi_core(mut report, root, opts.schemas_dir) }
		'npm-sdk' { check_npm_sdk(mut report, root, opts.schemas_dir) }
		'dot-github' { check_dot_github(mut report, root) }
		'conformance' { check_conformance(mut report, root) }
		else { check_generic_repo(mut report, root, opts.schemas_dir) }
	}

	report.finalize()
	return report
}

// discover_local_repos discovers standard vulpi-apps clones under `base_dir` (or `~/.ai-workspace/...`).
pub fn discover_local_repos(base_dir string) []RepoTarget {
	root := if base_dir != '' {
		base_dir
	} else {
		os.join_path(os.home_dir(), '.ai-workspace', 'repos', 'github.com', 'vulpi-apps')
	}
	names := [
		'vulpi',
		'js',
		'examples',
		'benchmarks',
		'conformance',
		'website',
		'vulpi-apps.github.io',
		'.github',
		'action',
		'homebrew-tap',
		'aur-package',
	]
	mut out := []RepoTarget{}
	for n in names {
		p := os.join_path(root, n)
		if os.exists(p) {
			out << RepoTarget{
				path: p
				name: n
			}
		}
	}
	return out
}

// format_text formats repository audit reports into a human-readable summary.
pub fn format_text(reports []RepoReport) string {
	mut lines := []string{}
	for rep in reports {
		p := rep.summary['PASS'] or { 0 }
		f := rep.summary['FAIL'] or { 0 }
		w := rep.summary['WARN'] or { 0 }
		lines << '=== ${rep.repo_name} (${rep.repo_type}) [${rep.repo_path}] PASS=${p} FAIL=${f} WARN=${w} ==='
		for c in rep.checks {
			if c.status in ['FAIL', 'WARN'] {
				lines << '  [${c.status}] ${c.id} (${c.category}): ${c.detail}'
			}
		}
	}
	return lines.join('\n')
}

// format_json formats repository audit reports as pretty-printed JSON.
pub fn format_json(reports []RepoReport) string {
	return json2.encode(reports, prettify: true, indent_string: '  ')
}

fn walk_files_filtered(dir string, skip_dirs []string, mut out []string) {
	entries := os.ls(dir) or { return }
	for entry in entries {
		full := os.join_path(dir, entry)
		if os.is_dir(full) {
			if entry in skip_dirs {
				continue
			}
			walk_files_filtered(full, skip_dirs, mut out)
		} else if os.is_file(full) {
			out << full
		}
	}
}

fn rel_path(base string, target string) string {
	b := base.trim_right(os.path_separator)
	prefix := b + os.path_separator
	if target.starts_with(prefix) {
		return target[prefix.len..]
	}
	return target
}
