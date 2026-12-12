#!/usr/bin/env python3
"""Ecosystem conformance checks for vulpi-apps (stdlib only, no network writes)."""
import json, sys, urllib.request

ORG = "vulpi-apps"
EXPECTED = {
    "vulpi": ["README.md", "LICENSE", "STATUS.md", "bin/test", ".github/workflows/ci.yml"],
    "js": ["README.md", "LICENSE", "package.json"],
    "examples": ["README.md", "LICENSE"],
    "benchmarks": ["README.md", "LICENSE", "bench.py"],
    "website": ["README.md", "LICENSE", "index.html"],
    ".github": ["CODE_OF_CONDUCT.md", "SECURITY.md", "CONTRIBUTING.md"],
}

def get(path):
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "vulpi-conformance"}
    token = __import__("os").environ.get("GITHUB_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request("https://api.github.com" + path, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)

def get_text(repo, path):
    import base64

    data = get(f"/repos/{ORG}/{repo}/contents/{path}")
    return base64.b64decode(data["content"]).decode("utf-8", "replace")


def check_release_consistency(failures):
    """Latest release tag, CLI version string, and website link must agree."""
    import re

    releases = get(f"/repos/{ORG}/vulpi/releases?per_page=1")
    if not releases:
        failures.append("vulpi: no releases found")
        return
    tag = releases[0]["tag_name"]  # e.g. v0.6.0
    cli = get_text("vulpi", "cmd/vulpi/cli.v")
    m = re.search(r"'version: ([0-9]+\.[0-9]+\.[0-9]+)\\n'", cli)
    if not m:
        failures.append("vulpi: CLI version string not found in cmd/vulpi/cli.v")
    elif f"v{m.group(1)}" != tag:
        failures.append(f"vulpi: CLI version {m.group(1)} != latest release {tag}")
    site = get_text("website", "index.html")
    if f"releases/tag/{tag}" not in site:
        failures.append(f"website: index.html does not link latest release {tag}")
    elif f">{tag}</a>" not in site:
        failures.append(f"website: release link text is not {tag}")


def main():
    failures = []
    repos = {r["name"] for r in get(f"/orgs/{ORG}/repos?per_page=100")}
    for name, files in EXPECTED.items():
        if name not in repos:
            failures.append(f"{name}: repository missing")
            continue
        for f in files:
            try:
                get(f"/repos/{ORG}/{name}/contents/{f}")
            except Exception:
                failures.append(f"{name}: missing {f}")
    if {"vulpi", "website"} <= repos:
        try:
            check_release_consistency(failures)
        except Exception as e:
            failures.append(f"release consistency check errored: {e}")
    print(json.dumps({"org": ORG, "checked": list(EXPECTED), "failures": failures}, indent=2))
    return 1 if failures else 0

if __name__ == "__main__":
    sys.exit(main())
