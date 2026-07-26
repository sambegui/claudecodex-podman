#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/home"
export FAKE_PROXY_LOG="$TMP/proxy.log" FAKE_CLAUDE_LOG="$TMP/claude.log"
PORT=$((30000 + $$ % 20000))

cat >"$TMP/bin/claude-code-proxy" <<'PROXY'
#!/usr/bin/env bash
set -euo pipefail
printf '%q ' "$@" >>"$FAKE_PROXY_LOG"
printf '\n' >>"$FAKE_PROXY_LOG"
if [[ "${1:-} ${2:-} ${3:-}" == 'codex auth status' ]]; then
  [[ "${FAKE_AUTH_STATUS:-ok}" == ok ]]
elif [[ "${1:-} ${2:-} ${3:-}" == 'codex auth device' ]]; then
  exit 0
elif [[ "${1:-}" == --version ]]; then
  printf 'claude-code-proxy 0.1.25\n'
elif [[ "${1:-}" == models ]]; then
  printf 'gpt-5.6-sol\n'
elif [[ "${1:-}" == serve ]]; then
  port=18765
  while (($#)); do
    if [[ "$1" == --port ]]; then
      port=$2
      break
    fi
    shift
  done
  exec python3 -m http.server "$port" --bind 127.0.0.1
fi
PROXY

cat >"$TMP/bin/claude" <<'CLAUDE'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == --version ]]; then
  printf '2.1.220 (Claude Code)\n'
  exit 0
fi
{
  printf 'ARGS='
  printf '%q ' "$@"
  printf '\n'
  printf 'BASE=%s\n' "${ANTHROPIC_BASE_URL:-}"
  printf 'MODEL=%s\n' "${ANTHROPIC_MODEL:-}"
  printf 'DISABLE_MDS=%s\n' "${CLAUDE_CODE_DISABLE_CLAUDE_MDS:-}"
  printf 'CCP_TRAFFIC_LOG=%s\n' "${CCP_TRAFFIC_LOG:-}"
} >"$FAKE_CLAUDE_LOG"
CLAUDE
chmod 0755 "$TMP/bin/claude-code-proxy" "$TMP/bin/claude"

common_env=(
  env PATH="$TMP/bin:$PATH" HOME="$TMP/home"
  CLAUDECODEX_PORT="$PORT"
)

"${common_env[@]}" "$ROOT/container/entrypoint.sh" auth
assert_contains "$(<"$FAKE_PROXY_LOG")" 'codex auth device'

if FAKE_AUTH_STATUS=missing "${common_env[@]}" "$ROOT/container/entrypoint.sh" run >"$TMP/out" 2>"$TMP/err"; then
  fail 'run accepted missing OAuth'
fi
assert_contains "$(<"$TMP/err")" 'OAuth is missing or expired'

: >"$FAKE_PROXY_LOG"
"${common_env[@]}" "$ROOT/container/entrypoint.sh" run -p hello
claude_log=$(<"$FAKE_CLAUDE_LOG")
assert_contains "$claude_log" '--safe-mode'
assert_not_contains "$claude_log" '--dangerously-skip-permissions'
assert_contains "$claude_log" '--model gpt-5.6-sol'
assert_contains "$claude_log" '--effort max'
assert_contains "$claude_log" "BASE=http://127.0.0.1:$PORT"
assert_contains "$claude_log" 'MODEL=gpt-5.6-sol'
assert_contains "$claude_log" 'DISABLE_MDS=1'
assert_contains "$claude_log" 'CCP_TRAFFIC_LOG=0'

"${common_env[@]}" CLAUDECODEX_SKIP_PERMISSIONS=1 "$ROOT/container/entrypoint.sh" run -p hello
assert_contains "$(<"$FAKE_CLAUDE_LOG")" '--dangerously-skip-permissions'

"${common_env[@]}" CLAUDECODEX_SKIP_PERMISSIONS=0 "$ROOT/container/entrypoint.sh" run -p hello
assert_not_contains "$(<"$FAKE_CLAUDE_LOG")" '--dangerously-skip-permissions'

CLAUDECODEX_TRUST_CONFIG=1 "${common_env[@]}" "$ROOT/container/entrypoint.sh" run -p hello
assert_not_contains "$(<"$FAKE_CLAUDE_LOG")" '--safe-mode'
assert_contains "$(<"$FAKE_CLAUDE_LOG")" 'DISABLE_MDS='

if "${common_env[@]}" "$ROOT/container/entrypoint.sh" run --permission-mode=plan >"$TMP/out" 2>"$TMP/err"; then
  fail 'entrypoint accepted a permission-mode override'
fi
assert_contains "$(<"$TMP/err")" 'forbidden permission option'

"${common_env[@]}" "$ROOT/container/entrypoint.sh" run --allow-dangerously-skip-permissions
assert_contains "$(<"$FAKE_CLAUDE_LOG")" '--allow-dangerously-skip-permissions'

if "${common_env[@]}" "$ROOT/container/entrypoint.sh" run --dangerously-skip-permissions >"$TMP/out" 2>"$TMP/err"; then
  fail 'entrypoint accepted dangerous permission bypass'
fi
assert_contains "$(<"$TMP/err")" 'forbidden permission option'

if "${common_env[@]}" CLAUDECODEX_SKIP_PERMISSIONS=2 "$ROOT/container/entrypoint.sh" run >"$TMP/out" 2>"$TMP/err"; then
  fail 'entrypoint accepted invalid skip-permissions environment'
fi
assert_contains "$(<"$TMP/err")" 'CLAUDECODEX_SKIP_PERMISSIONS must be 0 or 1'

printf 'PASS: container entrypoint\n'
