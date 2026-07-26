#!/usr/bin/env python3
"""Scan local source/history for credential-shaped values without printing them."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path
from typing import Iterable

ROOT = Path(__file__).resolve().parents[1]
SKIP_DIRS = {".git", ".tests-tmp", "graphify-out", "node_modules", "__pycache__"}
PATTERNS = {
    "private-key": re.compile(
        rb"-----BEGIN (?:RSA |DSA |EC |OPENSSH |PGP )?PRIVATE KEY-----"
    ),
    "aws-access-key": re.compile(rb"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"),
    "github-token": re.compile(
        rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,255}|github_pat_[A-Za-z0-9_]{82,255})\b"
    ),
    "anthropic-key": re.compile(rb"\bsk-ant-[A-Za-z0-9_-]{20,}\b"),
    "openai-key": re.compile(rb"\bsk-(?:proj-)?[A-Za-z0-9_-]{20,}\b"),
    "google-api-key": re.compile(rb"\bAIza[0-9A-Za-z_-]{35}\b"),
    "slack-token": re.compile(rb"\bxox[baprs]-[0-9A-Za-z-]{20,}\b"),
    "stripe-live-key": re.compile(rb"\b[rs]k_live_[0-9A-Za-z]{16,}\b"),
    "credential-url": re.compile(rb"https?://[^/@\s:]+:[^/@\s]+@"),
    "generic-credential": re.compile(
        rb"(?i)(?:api[_-]?key|client[_-]?secret|password|passwd|"
        rb"auth[_-]?token|access[_-]?token|refresh[_-]?token)"
        rb"\s*[:=]\s*[\"']?[A-Za-z0-9+/=_-]{20,}"
    ),
}


def categories(data: bytes) -> list[str]:
    return [name for name, pattern in PATTERNS.items() if pattern.search(data)]


def report(label: str, matches: Iterable[str]) -> int:
    count = 0
    for category in matches:
        print(f"secret-scan: potential {category} in {label}", file=sys.stderr)
        count += 1
    return count


def scan_files(files: Iterable[Path], base: Path) -> int:
    findings = 0
    for path in files:
        if path.is_symlink() or not path.is_file():
            continue
        try:
            label = path.relative_to(base).as_posix()
        except ValueError:
            label = path.name
        findings += report(label, categories(path.read_bytes()))
    return findings


def working_tree_files() -> list[Path]:
    result = subprocess.run(
        [
            "git",
            "-C",
            str(ROOT),
            "ls-files",
            "-z",
            "--cached",
            "--others",
            "--exclude-standard",
        ],
        check=True,
        stdout=subprocess.PIPE,
    )
    return [ROOT / item.decode("utf-8", "surrogateescape") for item in result.stdout.split(b"\0") if item]


def path_files(root: Path) -> Iterable[Path]:
    for path in root.rglob("*"):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        yield path


def scan_history() -> int:
    result = subprocess.run(
        [
            "git",
            "-C",
            str(ROOT),
            "log",
            "--all",
            "--format=",
            "--patch",
            "--no-ext-diff",
            "--no-renames",
            "--binary",
        ],
        check=True,
        stdout=subprocess.PIPE,
    )
    return report("git-history", categories(result.stdout))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--working-tree", action="store_true")
    mode.add_argument("--history", action="store_true")
    mode.add_argument("--path", type=Path)
    args = parser.parse_args()

    if args.working_tree:
        findings = scan_files(working_tree_files(), ROOT)
    elif args.history:
        findings = scan_history()
    else:
        root = args.path.resolve()
        findings = scan_files(path_files(root), root)

    if findings:
        print(f"secret-scan: {findings} potential finding(s)", file=sys.stderr)
        return 1
    print("secret-scan: no credential-shaped values found")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
