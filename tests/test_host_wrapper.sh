#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/work" "$TMP/home"
export HOME="$TMP/home"
git -C "$TMP/work" init -q
export PODMAN_LOG="$TMP/podman.log"

cat >"$TMP/bin/podman" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
printf '%q ' "$@" >>"$PODMAN_LOG"
printf '\n' >>"$PODMAN_LOG"
if [[ "${PODMAN_HANG_INFO:-0}" == 1 && "${1:-}" == info ]]; then
  sleep 5
fi
case "${1:-}" in
  info)
    case "$*" in
      *Rootless*) printf 'true\n' ;;
      *Arch*) printf 'amd64\n' ;;
    esac
    ;;
  volume)
    case "${2:-}" in
      exists) exit 0 ;;
      create) printf '%s\n' "${@: -1}" ;;
      rm) exit 0 ;;
    esac
    ;;
  ps) exit 0 ;;
esac
FAKE
chmod 0755 "$TMP/bin/podman"
export PATH="$TMP/bin:$PATH"

out=$(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run -- -p 'hello')
assert_contains "$out" '--userns=keep-id:uid=1000,gid=1000'
assert_contains "$out" '--read-only'
assert_contains "$out" '--read-only-tmpfs=false'
assert_contains "$out" '--cap-drop=ALL'
assert_contains "$out" '--security-opt=no-new-privileges'
assert_contains "$out" '--memory=8g'
assert_contains "$out" '--cpus=4'
assert_contains "$out" '--log-driver=none'
assert_contains "$out" 'CLAUDECODEX_SKIP_PERMISSIONS=0'
bypass_out=$(cd "$TMP/work" && "$ROOT/claudecodex" --dangerously-skip-permissions --dry-run run)
assert_contains "$bypass_out" 'CLAUDECODEX_SKIP_PERMISSIONS=1'
normal_out=$(cd "$TMP/work" && CLAUDECODEX_SKIP_PERMISSIONS=1 "$ROOT/claudecodex" --normal-permissions --dry-run run)
assert_contains "$normal_out" 'CLAUDECODEX_SKIP_PERMISSIONS=0'
printf 'CLAUDECODEX_SKIP_PERMISSIONS=1\n' >"$TMP/runtime.env"
chmod 0600 "$TMP/runtime.env"
env_file_out=$(cd "$TMP/work" && "$ROOT/claudecodex" --env-file "$TMP/runtime.env" --dry-run run)
assert_contains "$env_file_out" "--env-file $TMP/runtime.env"
assert_not_contains "$env_file_out" 'CLAUDECODEX_SKIP_PERMISSIONS='
if (cd "$TMP/work" && "$ROOT/claudecodex" --env-file "$TMP" --dry-run run >"$TMP/out" 2>"$TMP/err"); then
  fail 'run accepted a non-regular env-file path'
fi
assert_contains "$(<"$TMP/err")" 'env file must be a readable regular file'

install -d -m 0700 "$HOME/.local/share/claudecodex-podman"
printf 'CLAUDECODEX_SKIP_PERMISSIONS=1\n' >"$HOME/.local/share/claudecodex-podman/runtime.env"
chmod 0600 "$HOME/.local/share/claudecodex-podman/runtime.env"
auto_env_out=$(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run)
assert_contains "$auto_env_out" "--env-file $HOME/.local/share/claudecodex-podman/runtime.env"
assert_not_contains "$auto_env_out" 'CLAUDECODEX_SKIP_PERMISSIONS='
chmod 0644 "$HOME/.local/share/claudecodex-podman/runtime.env"
if "$ROOT/claudecodex" --dry-run auth >"$TMP/out" 2>"$TMP/err"; then
  fail 'auth accepted an insecure private runtime file'
fi
assert_contains "$(<"$TMP/err")" 'env file must not be group/world accessible'
chmod 0600 "$HOME/.local/share/claudecodex-podman/runtime.env"
assert_contains "$out" "$TMP/work:/workspace:Z,rw"
assert_contains "$out" 'claudecodex-podman-state:/home/agent:Z,U'
assert_not_contains "$out" "$HOME:/home"
assert_not_contains "$out" '--publish'
assert_not_contains "$out" '--privileged'

: >"$TMP/work/.env"
if (cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run >"$TMP/out" 2>"$TMP/err"); then
  fail 'run accepted a blocked .env file'
fi
assert_contains "$(<"$TMP/err")" 'blocked sensitive path: .env'
rm "$TMP/work/.env"
: >"$TMP/work/.env.example"
(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run >/dev/null)

if "$ROOT/claudecodex" --project-dir "$HOME" --dry-run run >"$TMP/out" 2>"$TMP/err"; then
  fail 'run accepted the full host home'
fi
assert_contains "$(<"$TMP/err")" 'refusing over-broad project path'

if (cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run -- --permission-mode=plan >"$TMP/out" 2>"$TMP/err"); then
  fail 'run accepted a permission-mode override'
fi
assert_contains "$(<"$TMP/err")" 'permission-mode overrides are forbidden'

allowed=$(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run -- --allow-dangerously-skip-permissions)
assert_contains "$allowed" '--allow-dangerously-skip-permissions'

if (cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run -- --dangerously-skip-permissions >"$TMP/out" 2>"$TMP/err"); then
  fail 'run accepted a dangerous permission flag'
fi
assert_contains "$(<"$TMP/err")" 'dangerous Claude permission flag is forbidden'

if (cd "$TMP/work" && CLAUDECODEX_SKIP_PERMISSIONS=2 "$ROOT/claudecodex" --dry-run run >"$TMP/out" 2>"$TMP/err"); then
  fail 'run accepted an invalid permission environment value'
fi
assert_contains "$(<"$TMP/err")" 'CLAUDECODEX_SKIP_PERMISSIONS must be 0 or 1'

if (cd "$TMP/work" && PODMAN_HANG_INFO=1 CLAUDECODEX_PODMAN_TIMEOUT=1 "$ROOT/claudecodex" --dry-run run >"$TMP/out" 2>"$TMP/err"); then
  fail 'run accepted a stalled Podman preflight'
fi
assert_contains "$(<"$TMP/err")" 'Podman rootless probe timed out after 1s'

: >"$PODMAN_LOG"
"$ROOT/claudecodex" --state-volume test-reset --force reset >/dev/null
assert_contains "$(<"$PODMAN_LOG")" 'volume rm test-reset'

fresh=$(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run fresh)
assert_contains "$fresh" 'created fresh state volume:'
assert_contains "$fresh" 'localhost/claudecodex-podman:0.1.0 auth'
assert_contains "$fresh" 'localhost/claudecodex-podman:0.1.0 run'

printf 'PASS: host wrapper\n'
