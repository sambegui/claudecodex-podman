#!/usr/bin/env bash
set -euo pipefail
umask 077

export HOME=${HOME:-/home/agent}
export CLAUDE_CONFIG_DIR="$HOME/.claude"
export CCP_CONFIG_DIR="$HOME/.codex/claude-code-proxy"
export XDG_CONFIG_HOME="$HOME/.local/xdg-config"
export XDG_STATE_HOME="$HOME/.local/state"

MODEL=${CLAUDECODEX_MODEL:-gpt-5.6-sol}
SMALL_MODEL=${CLAUDECODEX_SMALL_MODEL:-gpt-5.6-luna}
EFFORT=${CLAUDECODEX_EFFORT:-max}
CONTEXT=${CLAUDECODEX_CONTEXT:-372000}
PORT=${CLAUDECODEX_PORT:-18765}
TRUST_CONFIG=${CLAUDECODEX_TRUST_CONFIG:-0}
SKIP_PERMISSIONS=${CLAUDECODEX_SKIP_PERMISSIONS:-0}

fail() {
  printf 'container-entrypoint: %s\n' "$*" >&2
  exit 1
}

prepare_home() {
  mkdir -p \
    "$CLAUDE_CONFIG_DIR" \
    "$CCP_CONFIG_DIR" \
    "$XDG_CONFIG_HOME" \
    "$XDG_STATE_HOME/claude-code-proxy"
  [[ -w "$HOME" && -w "$CLAUDE_CONFIG_DIR" && -w "$CCP_CONFIG_DIR" ]] \
    || fail 'state volume is not writable by the container user'
}

validate_tuning() {
  if [[ ! "$PORT" =~ ^[0-9]+$ ]] || ((PORT <= 0 || PORT >= 65536)); then
    fail 'invalid CLAUDECODEX_PORT'
  fi
  if [[ ! "$CONTEXT" =~ ^[0-9]+$ ]] || ((CONTEXT < 1000)); then
    fail 'invalid CLAUDECODEX_CONTEXT'
  fi
  [[ "$EFFORT" =~ ^(low|medium|high|xhigh|max)$ ]] \
    || fail 'invalid CLAUDECODEX_EFFORT'
  [[ "$TRUST_CONFIG" == 0 || "$TRUST_CONFIG" == 1 ]] \
    || fail 'CLAUDECODEX_TRUST_CONFIG must be 0 or 1'
  [[ "$SKIP_PERMISSIONS" == 0 || "$SKIP_PERMISSIONS" == 1 ]] \
    || fail 'CLAUDECODEX_SKIP_PERMISSIONS must be 0 or 1'
}

validate_claude_args() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --permission-mode|--permission-mode=*)
        fail "forbidden permission option: $arg"
        ;;
      --dangerously-skip-permissions)
        fail "forbidden permission option: $arg"
        ;;
    esac
    if [[ "$TRUST_CONFIG" != 1 ]]; then
      case "$arg" in
        --settings|--settings=*|--setting-sources|--setting-sources=*|--mcp-config|--mcp-config=*|--plugin-dir|--plugin-dir=*)
          fail "customization option requires --trust-config: $arg"
          ;;
      esac
    fi
  done
}

proxy_pid=
claude_pid=

stop_children() {
  [[ -z "$claude_pid" ]] || kill -TERM "$claude_pid" 2>/dev/null || true
  [[ -z "$proxy_pid" ]] || kill -TERM "$proxy_pid" 2>/dev/null || true
}

reap_children() {
  stop_children
  [[ -z "$claude_pid" ]] || wait "$claude_pid" 2>/dev/null || true
  [[ -z "$proxy_pid" ]] || wait "$proxy_pid" 2>/dev/null || true
}

trap stop_children INT TERM HUP
trap reap_children EXIT

wait_for_proxy() {
  local attempt
  for ((attempt=0; attempt<100; attempt++)); do
    kill -0 "$proxy_pid" 2>/dev/null \
      || fail "proxy exited before readiness; inspect $XDG_STATE_HOME/claude-code-proxy/stdio.log"
    if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
      exec 3>&- 3<&-
      return 0
    fi
    sleep 0.1
  done
  fail "proxy readiness timed out on 127.0.0.1:$PORT"
}

run_claude() {
  validate_tuning
  validate_claude_args "$@"
  claude-code-proxy codex auth status >/dev/null 2>&1 \
    || fail 'Codex OAuth is missing or expired; run ./claudecodex auth'

  unset ANTHROPIC_API_KEY OPENAI_API_KEY
  export CCP_BIND_ADDRESS=127.0.0.1
  export CCP_TRAFFIC_LOG=0
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$PORT"
  export ANTHROPIC_AUTH_TOKEN=claudecodex-local
  export ANTHROPIC_MODEL="$MODEL"
  export ANTHROPIC_SMALL_FAST_MODEL="$SMALL_MODEL"
  export ANTHROPIC_DEFAULT_HAIKU_MODEL="$SMALL_MODEL"
  export CLAUDE_CODE_MAX_CONTEXT_TOKENS="$CONTEXT"
  export CLAUDE_CODE_AUTO_COMPACT_WINDOW="$CONTEXT"
  export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
  export CLAUDE_CODE_DISABLE_NONSTREAMING_FALLBACK=1
  export CLAUDE_CODE_DISABLE_AGENT_VIEW=1

  local proxy_log="$XDG_STATE_HOME/claude-code-proxy/stdio.log"
  claude-code-proxy serve --port "$PORT" --no-monitor >>"$proxy_log" 2>&1 &
  proxy_pid=$!
  wait_for_proxy

  local -a flags=(--model "$MODEL" --effort "$EFFORT")
  if [[ "$SKIP_PERMISSIONS" == 1 ]]; then
    flags+=(--dangerously-skip-permissions)
  fi
  if [[ "$TRUST_CONFIG" == 1 ]]; then
    unset CLAUDE_CODE_DISABLE_CLAUDE_MDS
  else
    export CLAUDE_CODE_DISABLE_CLAUDE_MDS=1
    flags+=(--safe-mode)
  fi

  claude "${flags[@]}" "$@" &
  claude_pid=$!
  local finished status
  set +e
  wait -n -p finished "$proxy_pid" "$claude_pid"
  status=$?
  set -e
  if [[ "$finished" == "$proxy_pid" ]]; then
    printf 'container-entrypoint: proxy exited while Claude was running; inspect %s\n' "$proxy_log" >&2
    kill -TERM "$claude_pid" 2>/dev/null || true
    wait "$claude_pid" 2>/dev/null || true
    return 70
  fi
  return "$status"
}

command=${1:-run}
(($# == 0)) || shift
if [[ "$command" == config-diff ]]; then
  exec /usr/local/bin/config-diff "$@"
fi
prepare_home

case "$command" in
  run)
    run_claude "$@"
    ;;
  auth)
    exec claude-code-proxy codex auth device "$@"
    ;;
  auth-status)
    exec claude-code-proxy codex auth status "$@"
    ;;
  doctor)
    validate_tuning
    printf 'uid=%s gid=%s\n' "$(id -u)" "$(id -g)"
    claude --version
    claude-code-proxy --version
    printf 'claude_config=%s\nproxy_config=%s\n' "$CLAUDE_CONFIG_DIR" "$CCP_CONFIG_DIR"
    if claude-code-proxy codex auth status; then
      :
    else
      printf 'oauth=missing\n'
    fi
    claude-code-proxy models | grep -F 'gpt-5.6-sol' >/dev/null \
      || fail 'gpt-5.6-sol is absent from proxy model catalog'
    ;;
  shell)
    [[ "${1:-}" != -- ]] || shift
    if (($#)); then
      exec "$@"
    else
      exec /bin/bash --noprofile --norc
    fi
    ;;
  *)
    fail "unknown subcommand: $command"
    ;;
esac
