#!/usr/bin/env -S v run

import conformance
import os

fn print_usage() {
	println('Usage: check_repo_standards.vsh [options]')
	println('')
	println('Automated compliance checker for vulpi-apps repository standards.')
	println('')
	println('Options:')
	println('  --repo <path>        Path to repo root (repeatable)')
	println('  --repo-name <name>   Override repo name')
	println('  --repo-type <type>   Override repo type (${conformance.valid_repo_types[..].join(', ')})')
	println('  --schemas-dir <dir>  Path to vulpi/schemas/v1 directory')
	println('  --all-local          Audit all local vulpi-apps clones')
	println('  --base-dir <dir>     Base directory for --all-local discovery')
	println('  --format <text|json> Output format (default: text)')
	println('  --strict             Exit 1 on any FAIL')
	println('  -h, --help           Show this help message and exit')
}

fn require_arg_value(args []string, next_idx int, flag_name string) string {
	if next_idx >= args.len {
		eprintln('error: ${flag_name} requires a value')
		exit(2)
	}
	return args[next_idx]
}

fn main() {
	mut repos := []string{}
	mut repo_name := ''
	mut repo_type := ''
	mut schemas_dir := ''
	mut all_local := false
	mut base_dir := ''
	mut format := 'text'
	mut strict := false

	args := os.args[1..]
	mut i := 0
	for i < args.len {
		arg := args[i]
		if arg == '-h' || arg == '--help' {
			print_usage()
			exit(0)
		} else if arg == '--all-local' {
			all_local = true
		} else if arg == '--strict' {
			strict = true
		} else if arg == '--repo' {
			i++
			repos << require_arg_value(args, i, '--repo')
		} else if arg.starts_with('--repo=') {
			repos << arg['--repo='.len..]
		} else if arg == '--repo-name' {
			i++
			repo_name = require_arg_value(args, i, '--repo-name')
		} else if arg.starts_with('--repo-name=') {
			repo_name = arg['--repo-name='.len..]
		} else if arg == '--repo-type' {
			i++
			repo_type = require_arg_value(args, i, '--repo-type')
		} else if arg.starts_with('--repo-type=') {
			repo_type = arg['--repo-type='.len..]
		} else if arg == '--schemas-dir' {
			i++
			schemas_dir = require_arg_value(args, i, '--schemas-dir')
		} else if arg.starts_with('--schemas-dir=') {
			schemas_dir = arg['--schemas-dir='.len..]
		} else if arg == '--base-dir' {
			i++
			base_dir = require_arg_value(args, i, '--base-dir')
		} else if arg.starts_with('--base-dir=') {
			base_dir = arg['--base-dir='.len..]
		} else if arg == '--format' {
			i++
			format = require_arg_value(args, i, '--format')
		} else if arg.starts_with('--format=') {
			format = arg['--format='.len..]
		} else {
			eprintln('error: unknown argument: ${arg}')
			print_usage()
			exit(2)
		}
		i++
	}

	if repo_type != '' && repo_type !in conformance.valid_repo_types {
		eprintln("error: invalid --repo-type '${repo_type}'; expected one of ${conformance.valid_repo_types}")
		exit(2)
	}
	if format !in ['text', 'json'] {
		eprintln("error: invalid --format '${format}'; expected text or json")
		exit(2)
	}

	mut targets := []conformance.RepoTarget{}
	if all_local {
		targets << conformance.discover_local_repos(base_dir)
	}
	for r in repos {
		targets << conformance.RepoTarget{
			path: r
			name: repo_name
		}
	}
	if targets.len == 0 {
		targets << conformance.RepoTarget{
			path: '.'
			name: repo_name
		}
	}

	mut reports := []conformance.RepoReport{}
	for t in targets {
		reports << conformance.audit_repo(t.path,
			repo_name:   t.name
			repo_type:   repo_type
			schemas_dir: schemas_dir
		)
	}

	if format == 'json' {
		println(conformance.format_json(reports))
	} else {
		println(conformance.format_text(reports))
	}

	if strict && reports.any((it.summary['FAIL'] or { 0 }) > 0) {
		exit(1)
	}
	exit(0)
}
