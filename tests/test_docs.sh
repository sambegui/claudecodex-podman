#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
assert_file "$ROOT/README.md"
assert_file "$ROOT/THIRD_PARTY_NOTICES.md"
readme=$(<"$ROOT/README.md")
assert_contains "$readme" './claudecodex build'
assert_contains "$readme" './claudecodex auth'
assert_contains "$readme" './claudecodex run'
assert_contains "$readme" './claudecodex config-diff'
assert_contains "$readme" './claudecodex fresh'
assert_contains "$readme" './claudecodex reset'
assert_contains "$readme" '/home/agent/.claude'
assert_contains "$readme" '/home/agent/.codex/claude-code-proxy/codex/auth.json'
assert_contains "$readme" '--userns=keep-id:uid=1000,gid=1000'
assert_contains "$readme" 'No host port is published'
assert_contains "$readme" 'unofficial subscription client'
assert_contains "$readme" 'SELinux'
assert_contains "$readme" 'normal permission prompts'
notices=$(<"$ROOT/THIRD_PARTY_NOTICES.md")
assert_contains "$notices" '@anthropic-ai/claude-code 2.1.220'
assert_contains "$notices" 'claude-code-proxy 0.1.25'
assert_contains "$notices" '87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0'
assert_contains "$notices" '4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498'
printf 'PASS: documentation contract\n'
