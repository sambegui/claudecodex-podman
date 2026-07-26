#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"

assert_file "$ROOT/package.json"
assert_file "$ROOT/package-lock.json"
assert_file "$ROOT/.env.example"

version=$(jq -r '.dependencies["@anthropic-ai/claude-code"]' "$ROOT/package.json")
assert_eq '2.1.220' "$version" 'Claude Code must be exactly pinned'
lock_version=$(jq -r '.packages["node_modules/@anthropic-ai/claude-code"].version' "$ROOT/package-lock.json")
assert_eq '2.1.220' "$lock_version" 'lockfile must resolve the approved Claude Code version'

example=$(<"$ROOT/.env.example")
assert_contains "$example" 'CLAUDECODEX_MODEL=gpt-5.6-sol'
assert_contains "$example" 'CLAUDECODEX_EFFORT=max'
assert_contains "$example" 'CLAUDECODEX_CONTEXT=372000'
assert_contains "$example" 'CLAUDECODEX_PORT=18765'
assert_not_contains "$example" 'API_KEY='
assert_not_contains "$example" 'AUTH_TOKEN='
assert_contains "$example" 'CLAUDECODEX_SKIP_PERMISSIONS=0'

printf 'PASS: metadata contract\n'
