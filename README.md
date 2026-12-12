# Vulpi conformance

Cross-repository contract checks for the vulpi-apps ecosystem.

Run: `python3 check.py` — exits non-zero and prints every missing
repository or required file as JSON. Checks are read-only GitHub API
calls; no credentials needed for public data (rate limits apply).

Current scope: repository presence, required community/engineering
files, and release consistency — the latest `vulpi` release tag must
match the CLI version string in `cmd/vulpi/cli.v` and the release link
(and its text) on the website. Platform backend conformance suites
will live here as they land.
