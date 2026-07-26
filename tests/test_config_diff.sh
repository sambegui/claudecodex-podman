#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.codex/claude-code-proxy/codex" "$TMP/home/.claude"
printf 'refresh-token-secret' >"$TMP/home/.codex/claude-code-proxy/codex/auth.json"

clean=$(HOME="$TMP/home" "$ROOT/container/config-diff.sh")
assert_contains "$clean" 'configuration baseline: clean'
assert_not_contains "$clean" 'auth.json'
assert_not_contains "$clean" 'refresh-token-secret'

printf '{"permissions":{"allow":[]}}' >"$TMP/home/.claude/settings.json"
set +e
HOME="$TMP/home" "$ROOT/container/config-diff.sh" >"$TMP/out"
status=$?
set -e
assert_eq 2 "$status" 'config drift must use exit status 2'
out=$(<"$TMP/out")
assert_contains "$out" 'path=.claude/settings.json'
assert_not_contains "$out" 'permissions'
assert_not_contains "$out" 'refresh-token-secret'

mkdir -p "$TMP/home/.claude/projects/project/memory"
printf 'poisoned prompt text' >"$TMP/home/.claude/projects/project/memory/fact.md"
set +e
HOME="$TMP/home" "$ROOT/container/config-diff.sh" >"$TMP/memory.out"
status=$?
set -e
assert_eq 2 "$status" 'memory drift must use exit status 2'
assert_contains "$(<"$TMP/memory.out")" 'path=.claude/projects/project/memory'
assert_not_contains "$(<"$TMP/memory.out")" 'poisoned prompt text'

printf 'PASS: config diff redaction\n'
