#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
workflow="$ROOT/.github/workflows/ci.yml"
assert_file "$workflow"
ci=$(<"$workflow")
assert_contains "$ci" 'contents: read'
assert_contains "$ci" 'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1'
assert_contains "$ci" '# v7.0.1'
assert_not_contains "$ci" 'actions/checkout@11d5960a326750d5838078e36cf38b85af677262'
assert_not_contains "$ci" 'actions/checkout@v'
assert_contains "$ci" 'shellcheck -x claudecodex container/*.sh tests/*.sh'
assert_contains "$ci" 'for test in tests/test_*.sh'
assert_contains "$ci" 'python3 tests/scan_secrets.py --working-tree'
assert_contains "$ci" 'python3 tests/scan_secrets.py --history'
assert_contains "$ci" 'npm audit --omit=dev --audit-level=high'
assert_contains "$ci" "podman info --format '{{.Host.Security.Rootless}}'"
assert_contains "$ci" 'podman build --pull=always --no-cache'
assert_contains "$ci" 'timeout --kill-after=10s 10m bash tests/smoke.sh'
assert_not_contains "$ci" 'sudo podman'
printf 'PASS: CI contract\n'
