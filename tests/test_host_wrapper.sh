#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/work"
git -C "$TMP/work" init -q
export PODMAN_LOG="$TMP/podman.log"

cat >"$TMP/bin/podman" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
printf '%q ' "$@" >>"$PODMAN_LOG"
printf '\n' >>"$PODMAN_LOG"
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

: >"$PODMAN_LOG"
"$ROOT/claudecodex" --state-volume test-reset --force reset >/dev/null
assert_contains "$(<"$PODMAN_LOG")" 'volume rm test-reset'

fresh=$(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run fresh)
assert_contains "$fresh" 'created fresh state volume:'
assert_contains "$fresh" 'localhost/claudecodex-podman:0.1.0 auth'
assert_contains "$fresh" 'localhost/claudecodex-podman:0.1.0 run'

printf 'PASS: host wrapper\n'
