#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
assert_file "$ROOT/README.md"
assert_file "$ROOT/THIRD_PARTY_NOTICES.md"
assert_file "$ROOT/LICENSE"
assert_file "$ROOT/SECURITY.md"
readme=$(<"$ROOT/README.md")
assert_contains "$readme" 'actions/workflows/ci.yml/badge.svg'
assert_contains "$readme" 'img.shields.io/badge/License-MIT-green.svg'
assert_contains "$readme" 'img.shields.io/badge/shell-bash-'
assert_contains "$readme" 'img.shields.io/badge/platform-Linux%2Famd64-'
assert_contains "$readme" 'img.shields.io/badge/model-GPT--5.6%20Sol-'
assert_not_contains "$readme" 'macOS'
assert_contains "$readme" './claudecodex build'
assert_contains "$readme" './claudecodex auth'
assert_contains "$readme" 'claudecodex-podman run'
assert_contains "$readme" 'claudecodex-podman config-diff'
assert_contains "$readme" 'claudecodex-podman fresh'
assert_contains "$readme" 'claudecodex-podman reset'
assert_contains "$readme" '/home/agent/.claude'
assert_contains "$readme" '/home/agent/.codex/claude-code-proxy/codex/auth.json'
assert_contains "$readme" '--userns=keep-id:uid=1000,gid=1000'
assert_contains "$readme" 'No host port is published'
assert_contains "$readme" 'unofficial subscription client'
assert_contains "$readme" 'SELinux'
assert_contains "$readme" 'normal permission prompts are the public default'
assert_contains "$readme" '--dangerously-skip-permissions'
assert_contains "$readme" 'private runtime file'
if grep -Eq '/home/[^/]+/(projects|Projects)/' <<<"$readme"; then
  fail 'README contains a host-specific project path'
fi
assert_contains "$readme" "alias claudecodex-podman='/path/to/claudecodex-podman/claudecodex'"
assert_contains "$readme" 'karem505/claudecodex'
assert_contains "$readme" 'independent rootless-Podman implementation'
license=$(<"$ROOT/LICENSE")
assert_contains "$license" 'MIT License'
assert_contains "$license" 'Copyright (c) 2026 Samuel Beguiristain'
security=$(<"$ROOT/SECURITY.md")
assert_contains "$security" 'private vulnerability reporting'
assert_contains "$security" 'Never include OAuth credentials'
assert_contains "$security" 'normal permission prompts'
notices=$(<"$ROOT/THIRD_PARTY_NOTICES.md")
assert_contains "$notices" '@anthropic-ai/claude-code 2.1.220'
assert_contains "$notices" 'claude-code-proxy 0.1.25'
assert_contains "$notices" '87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0'
assert_contains "$notices" '4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498'
assert_contains "$notices" 'https://github.com/karem505/claudecodex'
assert_contains "$notices" 'Copyright (c) 2026 karem505'
assert_contains "$notices" 'Copyright (c) 2026 Raine Virta'
printf 'PASS: documentation contract\n'
