#!/usr/bin/env -S v run

import conformance
import os

fn print_usage() {
	println('Usage: check.vsh [options]')
	println('')
	println('Ecosystem conformance checks for vulpi-apps.')
	println('')
	println('Options:')
	println('  --matrix-only      Validate competitive-matrix.json offline without GitHub API calls')
	println('  --standards-local  Also run check_repo_standards across local vulpi-apps clones')
	println('  --base-dir <dir>   Local vulpi-apps clones base dir')
	println('  --strict           Fail on standards errors')
	println('  -h, --help         Show this help message and exit')
}

fn main() {
	mut matrix_only := false
	mut standards_local := false
	mut base_dir := ''
	mut strict := false

	args := os.args[1..]
	mut i := 0
	for i < args.len {
		arg := args[i]
		if arg == '-h' || arg == '--help' {
			print_usage()
			exit(0)
		} else if arg == '--matrix-only' {
			matrix_only = true
		} else if arg == '--standards-local' {
			standards_local = true
		} else if arg == '--strict' {
			strict = true
		} else if arg == '--base-dir' {
			i++
			if i >= args.len {
				eprintln('error: --base-dir requires a value')
				exit(2)
			}
			base_dir = args[i]
		} else if arg.starts_with('--base-dir=') {
			base_dir = arg['--base-dir='.len..]
		} else {
			eprintln('error: unknown argument: ${arg}')
			print_usage()
			exit(2)
		}
		i++
	}

	res := conformance.run_conformance(
		matrix_only:     matrix_only
		standards_local: standards_local
		base_dir:        base_dir
		strict:          strict
	)
	println(res.json_output)
	exit(res.exit_code)
}
