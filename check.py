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
    print(json.dumps({"org": ORG, "checked": list(EXPECTED), "failures": failures}, indent=2))
    return 1 if failures else 0

if __name__ == "__main__":
    sys.exit(main())
