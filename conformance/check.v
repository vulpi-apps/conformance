module conformance

import encoding.base64
import json2
import net.http
import os
import regex

pub const org = 'vulpi-apps'

pub const expected_repos = {
	'vulpi':      ['README.md', 'LICENSE', 'STATUS.md', 'v.mod', 'bin/test', '.github/workflows/ci.yml']
	'js':         ['README.md', 'LICENSE', 'package.json']
	'examples':   ['README.md', 'LICENSE']
	'benchmarks': ['README.md', 'LICENSE', 'bench.vsh']
	'website':    ['README.md', 'LICENSE']
	'.github':    ['CODE_OF_CONDUCT.md', 'SECURITY.md', 'CONTRIBUTING.md']
}

pub const expected_repo_order = ['vulpi', 'js', 'examples', 'benchmarks', 'website', '.github']!

pub const reserved_capability_ids = [
	'native-system-tray',
	'native-menus',
	'native-dialogs',
	'native-clipboard',
	'native-notifications',
	'native-global-shortcuts',
	'native-shell-sidecars',
	'native-sql-sqlite',
	'native-secure-storage',
	'native-deep-links',
	'native-autostart',
	'native-single-instance',
	'native-window-state',
	'native-drag-and-drop',
]!

const expected_competitors = [
	'tauri',
	'electron',
	'wails',
	'neutralinojs',
	'electrobun',
	'capacitor',
	'react_native',
	'flutter',
]!

// VersionSources holds optional source texts used to resolve Vulpi's version.
@[params]
pub struct VersionSources {
pub:
	vmod_text      string
	version_v_text string
	cli_text       string
}

// WebsiteReleaseCheckOptions holds website and pages file maps for release link checks.
@[params]
pub struct WebsiteReleaseCheckOptions {
pub:
	website_files map[string]string
	pages_files   map[string]string
}

// MatrixValidationOptions holds optional paths for `validate_competitive_matrix`.
@[params]
pub struct MatrixValidationOptions {
pub:
	matrix_path string
	schema_path string
}

// ConformanceOptions configures `run_conformance`.
@[params]
pub struct ConformanceOptions {
pub:
	matrix_only     bool
	standards_local bool
	base_dir        string
	strict          bool
}

// ConformanceOutput is the JSON-serializable report emitted by `check.vsh`.
pub struct ConformanceOutput {
pub:
	org            string
	matrix_checked bool
	checked        []string
	failures       []string
}

// ConformanceOutputWithStandards includes local repo standards summaries.
pub struct ConformanceOutputWithStandards {
pub:
	org            string
	matrix_checked bool
	checked        []string
	failures       []string
	standards      map[string]map[string]int
}

// ConformanceRunResult holds the structured output and exit code for `check.vsh`.
pub struct ConformanceRunResult {
pub:
	json_output string
	exit_code   int
}

struct GitHubHttpError {
	Error
	status_code int
	path        string
	body        string
}

fn (e GitHubHttpError) msg() string {
	return 'GitHub API HTTP ${e.status_code} for ${e.path}'
}

// github_get fetches and decodes JSON from the GitHub REST API.
pub fn github_get(path string) !json2.Any {
	mut header := http.new_header()
	header.add(.accept, 'application/vnd.github+json')
	header.add(.user_agent, 'vulpi-conformance')
	token := os.getenv('GITHUB_TOKEN')
	if token != '' {
		header.add(.authorization, 'Bearer ${token}')
	}
	resp := http.fetch(
		url:    'https://api.github.com${path}'
		header: header
	)!
	if resp.status_code >= 400 {
		return GitHubHttpError{
			status_code: resp.status_code
			path:        path
			body:        resp.body
		}
	}
	return json2.decode[json2.Any](resp.body)!
}

// github_get_text fetches and base64-decodes a repository file via the GitHub contents API.
pub fn github_get_text(repo string, path string) !string {
	data := github_get('/repos/${org}/${repo}/contents/${path}')!
	if data !is map[string]json2.Any {
		return error('unexpected response type for ${repo}/${path}')
	}
	m := data.as_map()
	raw_content := (m['content'] or { json2.Any('') }).str()
	cleaned := raw_content.replace('\n', '').replace('\r', '')
	return base64.decode_str(cleaned)
}

// FetchTextResult represents an optional file fetch from GitHub (404 -> exists: false).
pub struct FetchTextResult {
pub:
	exists  bool
	content string
}

// try_github_get_text returns file contents or `exists: false` when GitHub responds with 404.
pub fn try_github_get_text(repo string, path string) !FetchTextResult {
	txt := github_get_text(repo, path) or {
		if err is GitHubHttpError && err.status_code == 404 {
			return FetchTextResult{
				exists: false
			}
		}
		return err
	}
	return FetchTextResult{
		exists:  true
		content: txt
	}
}

// extract_vulpi_version resolves the canonical Vulpi version from v.mod, version.v, or cli.v and detects drift.
pub fn extract_vulpi_version(sources VersionSources) (?string, []string) {
	mut found := map[string]string{}

	if sources.vmod_text != '' {
		vmod := parse_vmod(sources.vmod_text)
		if ver := vmod.fields['version'] {
			if ver != '' {
				found['v.mod'] = ver
			}
		}
	}

	if sources.version_v_text != '' {
		if ver := match_version_const(sources.version_v_text) {
			found['cmd/vulpi/version.v'] = ver
		}
	}

	if sources.cli_text != '' {
		if ver := match_version_const(sources.cli_text) {
			found['cmd/vulpi/cli.v'] = ver
		} else if ver_legacy := match_legacy_cli_version(sources.cli_text) {
			found['cmd/vulpi/cli.v'] = ver_legacy
		}
	}

	if found.len == 0 {
		return none, ['vulpi: no version found in v.mod, cmd/vulpi/version.v, or cmd/vulpi/cli.v']
	}

	mut unique := map[string]bool{}
	for _, v in found {
		unique[v] = true
	}
	if unique.len > 1 {
		mut keys := found.keys()
		keys.sort()
		mut parts := []string{}
		for k in keys {
			parts << '${k}=${found[k]}'
		}
		return none, ['vulpi: mismatched version constants (${parts.join(', ')})']
	}

	for v, _ in unique {
		return v, []string{}
	}
	return none, []string{}
}

fn match_version_const(txt string) ?string {
	for raw_line in txt.split_into_lines() {
		mut line := raw_line.trim_space()
		if line.starts_with('//') {
			continue
		}
		if line.starts_with('pub ') {
			line = line['pub '.len..].trim_space()
		}
		if !line.starts_with('const ') {
			continue
		}
		rest := line['const '.len..].trim_space()
		for prefix in ['vulpi_version', 'version'] {
			if rest.starts_with(prefix) {
				after_name := rest[prefix.len..].trim_space()
				if after_name.starts_with('=') {
					rhs := after_name[1..].trim_space()
					if rhs.starts_with("'") {
						if ver := extract_single_quoted(rhs) {
							return ver
						}
					}
				}
			}
		}
	}
	return none
}

fn match_legacy_cli_version(txt string) ?string {
	mut re := regex.regex_opt("'version:\\s*([0-9]+\\.[0-9]+\\.[0-9]+)\\\\n'") or { return none }
	start, _ := re.find(txt)
	if start >= 0 {
		return re.get_group_by_id(txt, 0)
	}
	return none
}

// validate_website_release_links validates release link consistency across static HTML or Astro sources.
pub fn validate_website_release_links(tag string, opts WebsiteReleaseCheckOptions) []string {
	mut failures := []string{}

	if site := opts.website_files['index.html'] {
		if !site.contains('releases/tag/${tag}') {
			failures << 'website: index.html does not link latest release ${tag}'
		} else if !site.contains('>${tag}</a>') {
			failures << 'website: release link text is not ${tag}'
		}
	} else {
		mut astro_candidates := []string{}
		for path, content in opts.website_files {
			if path.ends_with('.astro') || path.ends_with('.json') || path.ends_with('.ts')
				|| path.ends_with('.mjs') || path.ends_with('.md') {
				astro_candidates << content
			}
		}
		if astro_candidates.len == 0 {
			failures << 'website: neither index.html nor Astro source files found'
		} else if !astro_candidates.any(it.contains(tag)) {
			failures << 'website: Astro sources do not reference latest release ${tag}'
		}
	}

	if root_site := opts.pages_files['index.html'] {
		if root_site.contains('releases/tag/') && !root_site.contains('releases/tag/${tag}') {
			failures << 'vulpi-apps.github.io: index.html release link does not match ${tag}'
		}
	}

	return failures
}

fn default_repo_root() string {
	vmod_root := @VMODROOT
	if os.exists(os.join_path(vmod_root, 'competitive-matrix.json')) {
		return vmod_root
	}
	return os.getwd()
}

// validate_competitive_matrix validates competitive-matrix.json against schema rules and @medvednikov boundaries.
pub fn validate_competitive_matrix(opts MatrixValidationOptions) []string {
	root := default_repo_root()
	m_path := if opts.matrix_path != '' {
		opts.matrix_path
	} else {
		os.join_path(root, 'competitive-matrix.json')
	}
	s_path := if opts.schema_path != '' {
		opts.schema_path
	} else {
		os.join_path(root, 'competitive-matrix.schema.json')
	}

	if !os.exists(s_path) {
		return ['conformance: missing ${os.base(s_path)}']
	}
	if !os.exists(m_path) {
		return ['conformance: missing ${os.base(m_path)}']
	}

	s_raw := os.read_file(s_path) or { return ['conformance: cannot read schema: ${err}'] }
	m_raw := os.read_file(m_path) or { return ['conformance: cannot read matrix: ${err}'] }

	schema_any := json2.decode[json2.Any](s_raw) or {
		return ['conformance: invalid JSON: ${err}']
	}
	matrix_any := json2.decode[json2.Any](m_raw) or {
		return ['conformance: invalid JSON: ${err}']
	}

	if schema_any !is map[string]json2.Any || matrix_any !is map[string]json2.Any {
		return ['conformance: schema and matrix roots must be JSON objects']
	}

	schema := schema_any.as_map()
	matrix := matrix_any.as_map()
	mut failures := []string{}

	schema_errs := validate_json_against_schema(matrix_any, schema)
	if schema_errs.len > 0 {
		failures << 'conformance: jsonschema validation failed: ${schema_errs[0]}'
	}

	mut missing_top := []string{}
	if req_top := schema['required'] {
		if req_top is []json2.Any {
			for rk in req_top {
				if rk is string && rk !in matrix {
					missing_top << rk
				}
			}
		}
	}
	missing_top.sort()
	if missing_top.len > 0 {
		failures << 'conformance: matrix missing top-level keys: ${missing_top}'
		return failures
	}

	sv := (matrix['schema_version'] or { json2.Any('') }).str()
	if sv != '1.0.0' {
		failures << "conformance: invalid schema_version='${sv}'"
	}

	mut maturity_ok := false
	if ms := matrix['maturity_scale'] {
		if ms is map[string]json2.Any && ms.len == 10 {
			maturity_ok = true
			for i in 1 .. 11 {
				if '${i}' !in ms {
					maturity_ok = false
					break
				}
			}
		}
	}
	if !maturity_ok {
		failures << "conformance: maturity_scale must contain exact keys '1'..'10'"
	}

	mut baselines_ok := false
	mut baseline_keys := []string{}
	if bl := matrix['competitor_baselines'] {
		if bl is map[string]json2.Any {
			baseline_keys = bl.keys()
			baseline_keys.sort()
			mut exp_sorted := expected_competitors[..].clone()
			exp_sorted.sort()
			baselines_ok = baseline_keys == exp_sorted
		}
	}
	if !baselines_ok {
		failures << 'conformance: competitor_baselines keys mismatch: ${baseline_keys}'
	}

	defs := (schema['\$defs'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	feat_def := (defs['feature_entry'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	mut req_feat := []string{}
	if rf := feat_def['required'] {
		if rf is []json2.Any {
			for r in rf {
				if r is string {
					req_feat << r
				}
			}
		}
	}
	props := (feat_def['properties'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	valid_categories := extract_enum_strings(props, 'category')
	valid_statuses := extract_enum_strings(props, 'vulpi_status')
	valid_priorities := extract_enum_strings(props, 'priority')
	valid_repos := extract_enum_strings(props, 'owning_repo')
	valid_boundaries := extract_enum_strings(props, 'owner_boundary')
	valid_platforms := extract_items_enum_strings(props, 'platform_applicability')
	comp_item_def := (defs['competitor_support_item'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	comp_item_props := (comp_item_def['properties'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	valid_comp_statuses := extract_enum_strings(comp_item_props, 'status')

	features_any := matrix['features'] or { json2.Any([]json2.Any{}) }
	if features_any !is []json2.Any {
		failures << 'conformance: features must be a non-empty list'
		return failures
	}
	features := features_any.as_array()
	if features.len == 0 {
		failures << 'conformance: features must be a non-empty list'
		return failures
	}

	mut seen_ids := map[string]bool{}
	mut by_id := map[string]map[string]json2.Any{}
	mut fid_re := regex.regex_opt('^[a-z][a-z0-9-]*$') or { panic(err) }

	for idx, feat_any in features {
		if feat_any !is map[string]json2.Any {
			failures << 'conformance: feature[${idx}] is not an object'
			continue
		}
		feat := feat_any.as_map()
		mut missing := []string{}
		for rk in req_feat {
			if rk !in feat {
				missing << rk
			}
		}
		missing.sort()
		if missing.len > 0 {
			failures << 'conformance: feature[${idx}] missing keys: ${missing}'
			continue
		}

		fid_any := feat['id'] or { json2.Any('') }
		if fid_any !is string {
			failures << "conformance: invalid feature id '${fid_any.str()}'"
			continue
		}
		fid := fid_any.str()
		if !fid_re.matches_string(fid) {
			failures << "conformance: invalid feature id '${fid}'"
			continue
		}
		if fid in seen_ids {
			failures << "conformance: duplicate feature id '${fid}'"
		}
		seen_ids[fid] = true
		by_id[fid] = feat.clone()

		cat := (feat['category'] or { json2.Any('') }).str()
		if cat !in valid_categories {
			failures << "conformance: ${fid} invalid category '${cat}'"
		}
		st := (feat['vulpi_status'] or { json2.Any('') }).str()
		if st !in valid_statuses {
			failures << "conformance: ${fid} invalid vulpi_status '${st}'"
		}
		pri := (feat['priority'] or { json2.Any('') }).str()
		if pri !in valid_priorities {
			failures << "conformance: ${fid} invalid priority '${pri}'"
		}
		repo := (feat['owning_repo'] or { json2.Any('') }).str()
		if repo !in valid_repos {
			failures << "conformance: ${fid} invalid owning_repo '${repo}'"
		}
		ob := (feat['owner_boundary'] or { json2.Any('') }).str()
		if ob !in valid_boundaries {
			failures << "conformance: ${fid} invalid owner_boundary '${ob}'"
		}

		ml := feat['maturity_level'] or { json2.Any(0) }
		if !is_json_integer(ml) || to_int(ml) < 1 || to_int(ml) > 10 {
			failures << 'conformance: ${fid} invalid maturity_level ${ml.str()}'
		}

		plats_any := feat['platform_applicability'] or { json2.Any([]json2.Any{}) }
		if plats_any !is []json2.Any {
			failures << 'conformance: ${fid} invalid platform_applicability'
		} else {
			plats := plats_any.as_array()
			mut seen_plats := map[string]bool{}
			mut plats_ok := plats.len > 0
			for p in plats {
				ps := p.str()
				if p !is string || ps !in valid_platforms || ps in seen_plats {
					plats_ok = false
					break
				}
				seen_plats[ps] = true
			}
			if !plats_ok {
				failures << 'conformance: ${fid} invalid platform_applicability'
			}
		}

		cs_any := feat['competitor_support'] or { json2.Any(map[string]json2.Any{}) }
		if cs_any !is map[string]json2.Any {
			failures << 'conformance: ${fid} missing competitors in competitor_support'
		} else {
			cs := cs_any.as_map()
			mut cs_keys := cs.keys()
			cs_keys.sort()
			mut exp_sorted := expected_competitors[..].clone()
			exp_sorted.sort()
			if cs_keys != exp_sorted {
				failures << 'conformance: ${fid} missing competitors in competitor_support'
			} else {
				for comp, item_any in cs {
					if item_any !is map[string]json2.Any {
						failures << 'conformance: ${fid} invalid competitor_support.${comp}'
						continue
					}
					item := item_any.as_map()
					cst := (item['status'] or { json2.Any('') }).str()
					mech := (item['mechanism'] or { json2.Any('') }).str()
					if cst !in valid_comp_statuses || mech == '' {
						failures << 'conformance: ${fid} invalid competitor_support.${comp}'
					}
				}
			}
		}
	}

	// Enforce @medvednikov's 14 reserved capabilities boundary
	for cap_id in reserved_capability_ids {
		if entry := by_id[cap_id] {
			ob := (entry['owner_boundary'] or { json2.Any('') }).str()
			if ob != 'medvednikov_reserved' {
				failures << "conformance: reserved capability '${cap_id}' must have owner_boundary='medvednikov_reserved' (got '${ob}')"
			}
		} else {
			failures << "conformance: missing reserved capability entry '${cap_id}'"
		}
	}

	return failures
}

fn extract_enum_strings(props map[string]json2.Any, key string) []string {
	mut out := []string{}
	prop := (props[key] or { json2.Any(map[string]json2.Any{}) }).as_map()
	if enum_any := prop['enum'] {
		if enum_any is []json2.Any {
			for item in enum_any {
				if item is string {
					out << item
				}
			}
		}
	}
	return out
}

fn extract_items_enum_strings(props map[string]json2.Any, key string) []string {
	prop := (props[key] or { json2.Any(map[string]json2.Any{}) }).as_map()
	items := (prop['items'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	return extract_enum_strings({
		'items': json2.Any(items)
	}, 'items')
}

// check_release_consistency verifies latest GitHub release tag, vulpi single-source version, and website links agree.
pub fn check_release_consistency(mut failures []string, repos map[string]bool) ! {
	releases_any := github_get('/repos/${org}/vulpi/releases?per_page=1')!
	if releases_any !is []json2.Any || releases_any.as_array().len == 0 {
		failures << 'vulpi: no releases found'
		return
	}
	first_rel := releases_any.as_array()[0].as_map()
	tag := (first_rel['tag_name'] or { json2.Any('') }).str()

	vmod_res := try_github_get_text('vulpi', 'v.mod')!
	version_v_res := try_github_get_text('vulpi', 'cmd/vulpi/version.v')!
	cli_res := try_github_get_text('vulpi', 'cmd/vulpi/cli.v')!

	ver, v_errors := extract_vulpi_version(
		vmod_text:      vmod_res.content
		version_v_text: version_v_res.content
		cli_text:       cli_res.content
	)
	failures << v_errors
	if version := ver {
		if 'v${version}' != tag {
			failures << 'vulpi: version ${version} != latest release ${tag}'
		}
	}

	mut website_files := map[string]string{}
	for candidate in ['index.html', 'src/data/releases.json', 'src/pages/index.astro',
		'astro.config.mjs'] {
		txt_res := try_github_get_text('website', candidate)!
		if txt_res.exists {
			website_files[candidate] = txt_res.content
		}
	}

	mut pages_files := map[string]string{}
	if 'vulpi-apps.github.io' in repos {
		root_html_res := try_github_get_text('vulpi-apps.github.io', 'index.html')!
		if root_html_res.exists {
			pages_files['index.html'] = root_html_res.content
		}
	}

	failures << validate_website_release_links(tag,
		website_files: website_files
		pages_files:   pages_files
	)
}

// run_conformance executes all selected conformance checks and returns JSON output and exit status.
pub fn run_conformance(opts ConformanceOptions) ConformanceRunResult {
	mut failures := []string{}
	failures << validate_competitive_matrix()

	if !opts.matrix_only {
		repos_any := github_get('/orgs/${org}/repos?per_page=100') or {
			failures << 'github org repos query failed: ${err}'
			json2.Any([]json2.Any{})
		}
		mut repos := map[string]bool{}
		if repos_any is []json2.Any {
			for r in repos_any {
				if r is map[string]json2.Any {
					rname := (r['name'] or { json2.Any('') }).str()
					if rname != '' {
						repos[rname] = true
					}
				}
			}
		}
		if repos.len > 0 {
			for name in expected_repo_order {
				files := (expected_repos[name] or { continue })[..]
				if name !in repos {
					failures << '${name}: repository missing'
					continue
				}
				for f in files {
					github_get('/repos/${org}/${name}/contents/${f}') or {
						failures << '${name}: missing ${f}'
						continue
					}
				}
			}
			if 'vulpi' in repos && 'website' in repos {
				check_release_consistency(mut failures, repos) or {
					failures << 'release consistency check errored: ${err}'
				}
			}
		}
	}

	mut has_standards := false
	mut standards_summary := map[string]map[string]int{}
	if opts.standards_local {
		has_standards = true
		targets := discover_local_repos(opts.base_dir)
		mut reports := []RepoReport{}
		for t in targets {
			reports << audit_repo(t.path, repo_name: t.name)
		}
		for r in reports {
			standards_summary[r.repo_name] = r.summary.clone()
		}
		if opts.strict {
			for r in reports {
				for c in r.checks {
					if c.status == 'FAIL' {
						failures << '${r.repo_name}: standards FAIL ${c.id}: ${c.detail}'
					}
				}
			}
		}
	}

	checked := if opts.matrix_only { []string{} } else { expected_repo_order[..].clone() }
	json_out := if has_standards {
		json2.encode(ConformanceOutputWithStandards{
			org:            org
			matrix_checked: true
			checked:        checked
			failures:       failures
			standards:      standards_summary
		}, prettify: true, indent_string: '  ')
	} else {
		json2.encode(ConformanceOutput{
			org:            org
			matrix_checked: true
			checked:        checked
			failures:       failures
		}, prettify: true, indent_string: '  ')
	}

	return ConformanceRunResult{
		json_output: json_out
		exit_code:   if failures.len > 0 { 1 } else { 0 }
	}
}
