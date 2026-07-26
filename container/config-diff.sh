#!/usr/bin/env bash
set -euo pipefail

home=${HOME:-/home/agent}
found=0

report() {
  local path=$1 rel mode
  [[ -e "$path" || -L "$path" ]] || return 0
  rel=${path#"$home"/}
  mode=$(stat -c '%a' "$path" 2>/dev/null || printf 'unknown')
  printf 'ADDED mode=%s path=%s\n' "$mode" "$rel"
  found=1
}

report "$home/.claude.json"
report "$home/.claude/CLAUDE.md"
report "$home/.claude/settings.json"
report "$home/.claude/settings.local.json"
report "$home/.claude/.mcp.json"
report "$home/.claude/rules"
report "$home/.claude/hooks"
report "$home/.claude/plugins"
report "$home/.claude/skills"
report "$home/.claude/commands"
report "$home/.claude/agents"
report "$home/.codex/claude-code-proxy/config.json"

if [[ -d "$home/.claude/projects" ]]; then
  while IFS= read -r -d '' path; do
    report "$path"
  done < <(find "$home/.claude/projects" -type d -name memory -print0 2>/dev/null)
fi

if [[ "$found" == 0 ]]; then
  printf 'configuration baseline: clean\n'
  exit 0
fi

printf 'configuration baseline: drift detected; OAuth, sessions, caches, and logs were excluded\n'
exit 2
