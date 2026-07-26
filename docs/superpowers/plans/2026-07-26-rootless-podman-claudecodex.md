# Rootless Podman claudecodex Harness Implementation Plan

> **Status:** Implemented historical plan. The permission policy was subsequently revised for publication: normal prompts are the repository default, while validated host options or a private mode-`0600` runtime file can opt in to bypass. Current code, tests, the design spec, and README are authoritative where old task snippets differ.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a reproducible rootless-Podman harness that runs the real Claude Code UI through a container-loopback `claude-code-proxy`, authenticates to Codex with proxy-owned OAuth, defaults to GPT-5.6-sol, and exposes only one selected checkout plus one container-state volume.

**Architecture:** A checksum-pinned image contains Claude Code and `claude-code-proxy`; a PID-1 entrypoint supervises the proxy and Claude processes. A single host wrapper owns build, OAuth, run, sensitive-path refusal, clean-state recovery, reset, and inspection commands. Default Claude startup uses safe mode and normal permission prompts; bypass requires a validated host opt-in.

**Tech Stack:** Bash 5.2, rootless Podman 5.x, OCI/Containerfile, Node.js 22, `@anthropic-ai/claude-code` 2.1.220, `claude-code-proxy` 0.1.25, shell-based tests, jq, ShellCheck in a disposable image build stage.

## Global Constraints

- Work only in the isolated feature checkout; never implement directly on `main`.
- Initial runtime target is Linux/amd64 and rootless Podman 5.x.
- Pin the base image to `docker.io/library/node:22-trixie-slim@sha256:4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498`.
- Pin Claude Code to `2.1.220` through `package-lock.json`.
- Pin `claude-code-proxy` to `0.1.25` and verify archive SHA-256 `87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0`.
- Do not install the native Codex CLI.
- Do not copy files, instructions, state, or installers from the reference checkout.
- Do not use `curl | sh`, unverified downloads, host-home mounts, private-key copies, browser-profile mounts, cloud-credential mounts, host networking, published ports, privileged mode, devices, or container-engine sockets.
- Keep proxy-owned OAuth under `~/.codex/claude-code-proxy`, Claude state under `~/.claude`, and all mutable runtime state in one named volume mounted at `/home/agent`.
- Default to `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`, `claude --safe-mode`, normal permission prompts, GPT-5.6-sol, max effort, and a 372,000-token context setting.
- Reject every explicit `--permission-mode` option and duplicate bypass arguments after the command. Permit bypass only through the validated host option or a mode-`0600` private runtime file; `--normal-permissions` overrides private configuration.
- Keep proxy traffic capture disabled.
- OAuth is an operator gate; tests may verify missing-auth failure but must not start or fake a real provider login.

## File Structure

- `Containerfile` — pinned multi-stage image build, dependency verification, in-build ShellCheck, minimal runtime image.
- `package.json`, `package-lock.json` — exact Claude Code dependency lock.
- `claudecodex` — self-contained host command; it must not source code from the mounted checkout.
- `container/entrypoint.sh` — runtime subcommands, safe defaults, proxy/Claude supervision, signal handling.
- `container/config-diff.sh` — offline metadata-only state/config comparison that excludes OAuth and prompt-bearing state.
- `.env.example` — non-secret tuning values only.
- `.gitignore` — excludes runtime secrets/state while retaining `.env.example`.
- `tests/assert.sh` — shared shell-test assertions.
- `tests/test_metadata.sh` — dependency and non-secret configuration contract.
- `tests/test_host_wrapper.sh` — host CLI argument, mount, sensitive-path, fresh, and reset tests using a fake Podman executable.
- `tests/test_entrypoint.sh` — entrypoint auth, safe-mode, dangerous-flag, proxy-readiness, and supervision tests using fake CLIs.
- `tests/test_config_diff.sh` — proves config reporting never emits OAuth/token/session content.
- `tests/test_containerfile.sh` — static pinning and hardening checks.
- `tests/smoke.sh` — real rootless Podman build/runtime isolation checks without OAuth.
- `README.md` — exact build, auth, run, inspect, recovery, and residual-risk instructions.
- `THIRD_PARTY_NOTICES.md` — upstream projects, versions, licenses, URLs, and integrity pins.

---

### Task 1: Lock metadata and establish the shell-test foundation

**Files:**
- Create: `.gitignore`
- Create: `.env.example`
- Create: `package.json`
- Create: `package-lock.json`
- Create: `tests/assert.sh`
- Create: `tests/test_metadata.sh`

**Interfaces:**
- Consumes: approved version and path constants from the design specification.
- Produces: `tests/assert.sh` functions `fail`, `assert_eq`, `assert_contains`, `assert_not_contains`, `assert_file`; exact npm dependency lock consumed by `Containerfile`.

- [ ] **Step 1: Write the failing metadata test and assertion library**

Create `tests/assert.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  local expected=$1 actual=$2 message=${3:-values differ}
  [[ "$actual" == "$expected" ]] || fail "$message: expected '$expected', got '$actual'"
}

assert_contains() {
  local haystack=$1 needle=$2 message=${3:-missing expected text}
  [[ "$haystack" == *"$needle"* ]] || fail "$message: '$needle'"
}

assert_not_contains() {
  local haystack=$1 needle=$2 message=${3:-unexpected text present}
  [[ "$haystack" != *"$needle"* ]] || fail "$message: '$needle'"
}

assert_file() {
  [[ -f "$1" ]] || fail "missing file: $1"
}
```

Create `tests/test_metadata.sh`:

```bash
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
assert_not_contains "$example" 'SKIP_PERMISSIONS='

printf 'PASS: metadata contract\n'
```

- [ ] **Step 2: Run the test to verify it fails on missing metadata**

Run:

```bash
bash tests/test_metadata.sh
```

Expected: nonzero exit with `FAIL: missing file: .../package.json`.

- [ ] **Step 3: Add the exact metadata files**

Create `package.json`:

```json
{
  "name": "claudecodex-podman-image",
  "version": "0.1.0",
  "private": true,
  "description": "Locked image dependency manifest for the rootless claudecodex harness",
  "license": "UNLICENSED",
  "dependencies": {
    "@anthropic-ai/claude-code": "2.1.220"
  }
}
```

Generate the lock without installing into the repository:

```bash
npm install --package-lock-only --ignore-scripts --no-audit --no-fund
```

Create `.env.example`:

```dotenv
# Non-secret runtime tuning only. OAuth is stored in the Podman state volume.
CLAUDECODEX_MODEL=gpt-5.6-sol
CLAUDECODEX_SMALL_MODEL=gpt-5.6-luna
CLAUDECODEX_EFFORT=max
CLAUDECODEX_CONTEXT=372000
CLAUDECODEX_PORT=18765
```

Create `.gitignore`:

```gitignore
.env
.env.*
!.env.example
*.log
.tests-tmp/
graphify-out/
```

Make tests executable:

```bash
chmod 0755 tests/assert.sh tests/test_metadata.sh
```

- [ ] **Step 4: Run metadata verification**

Run:

```bash
bash tests/test_metadata.sh
npm ci --no-audit --no-fund
./node_modules/.bin/claude --version
rm -rf node_modules
```

Expected: metadata test prints `PASS: metadata contract`; Claude reports `2.1.220 (Claude Code)`.

- [ ] **Step 5: Commit the locked foundation**

```bash
git add .gitignore .env.example package.json package-lock.json tests/assert.sh tests/test_metadata.sh
git commit -m "build: lock Claude Code image dependency

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 2: Implement the host wrapper with fail-closed path and state handling

**Files:**
- Create: `claudecodex`
- Create: `tests/test_host_wrapper.sh`

**Interfaces:**
- Consumes: image tag from `CLAUDECODEX_IMAGE` or default `localhost/claudecodex-podman:0.1.0`; current working directory or `--project-dir`; state volume name or default `claudecodex-podman-state`.
- Produces: commands `build`, `auth`, `auth-status`, `run`, `doctor`, `config-diff`, `fresh`, `reset`, `shell`; options `--state-volume`, `--project-dir`, `--env-file`, `--trust-config`, `--dry-run`, `--force`.

- [ ] **Step 1: Write host-wrapper tests against a fake Podman binary**

Create `tests/test_host_wrapper.sh` with isolated temporary repositories and a fake `podman` that records calls. Required test cases:

```bash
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
if cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run >"$TMP/out" 2>"$TMP/err"; then
  fail 'run accepted a blocked .env file'
fi
assert_contains "$(<"$TMP/err")" 'blocked sensitive path: .env'
rm "$TMP/work/.env"
: >"$TMP/work/.env.example"
cd "$TMP/work" && "$ROOT/claudecodex" --dry-run run >/dev/null

if "$ROOT/claudecodex" --project-dir "$HOME" --dry-run run >"$TMP/out" 2>"$TMP/err"; then
  fail 'run accepted the full host home'
fi
assert_contains "$(<"$TMP/err")" 'refusing over-broad project path'

: >"$PODMAN_LOG"
"$ROOT/claudecodex" --state-volume test-reset --force reset >/dev/null
assert_contains "$(<"$PODMAN_LOG")" 'volume rm test-reset'

fresh=$(cd "$TMP/work" && "$ROOT/claudecodex" --dry-run fresh)
assert_contains "$fresh" 'created fresh state volume:'
assert_contains "$fresh" 'localhost/claudecodex-podman:0.1.0 auth'
assert_contains "$fresh" 'localhost/claudecodex-podman:0.1.0 run'

printf 'PASS: host wrapper\n'
```

- [ ] **Step 2: Run the host-wrapper test to verify it fails**

Run:

```bash
bash tests/test_host_wrapper.sh
```

Expected: nonzero exit because `claudecodex` does not exist.

- [ ] **Step 3: Implement the self-contained host command**

Create `claudecodex` with these concrete functions and invariants:

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
IMAGE=${CLAUDECODEX_IMAGE:-localhost/claudecodex-podman:0.1.0}
DEFAULT_STATE_VOLUME=claudecodex-podman-state
STATE_VOLUME=$DEFAULT_STATE_VOLUME
PROJECT_DIR=${CLAUDECODEX_PROJECT_DIR:-$PWD}
ENV_FILE=${CLAUDECODEX_ENV_FILE:-}
TRUST_CONFIG=0
DRY_RUN=0
FORCE=0
COMMAND=

usage() {
  cat <<'USAGE'
Usage: claudecodex [options] [command] [-- Claude arguments]
Commands: build, auth, auth-status, run, doctor, config-diff, fresh, reset, shell
Options:
  --state-volume NAME  Select container-local state volume
  --project-dir DIR    Select the only checkout mounted at /workspace
  --env-file FILE      Read runtime tuning outside the mounted checkout
  --trust-config       Explicitly enable project/user Claude customizations
  --dry-run            Print Podman mutations/runs without performing them
  --force              Skip reset confirmation
USAGE
}

die() { printf 'claudecodex: %s\n' "$*" >&2; exit 1; }

print_command() {
  printf 'DRY-RUN:'
  printf ' %q' "$@"
  printf '\n'
}

run_or_print() {
  if [[ "$DRY_RUN" == 1 ]]; then print_command "$@"; else "$@"; fi
}

while (($#)); do
  case "$1" in
    --state-volume) (($# >= 2)) || die '--state-volume needs a value'; STATE_VOLUME=$2; shift 2 ;;
    --project-dir) (($# >= 2)) || die '--project-dir needs a value'; PROJECT_DIR=$2; shift 2 ;;
    --env-file) (($# >= 2)) || die '--env-file needs a value'; ENV_FILE=$2; shift 2 ;;
    --trust-config) TRUST_CONFIG=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    build|auth|auth-status|run|doctor|config-diff|fresh|reset|shell) COMMAND=$1; shift; break ;;
    --) COMMAND=run; shift; break ;;
    *) COMMAND=run; break ;;
  esac
done
PASSTHRU=("$@")
COMMAND=${COMMAND:-run}

[[ "$STATE_VOLUME" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die 'invalid state volume name'
command -v podman >/dev/null 2>&1 || die 'Podman is required'
[[ "$(podman info --format '{{.Host.Security.Rootless}}')" == true ]] || die 'Podman must run rootless'
[[ "$(podman info --format '{{.Host.Arch}}')" == amd64 ]] || die 'initial image supports linux/amd64 only'

canonical_workspace() {
  local root home
  root=$(realpath -e -- "$PROJECT_DIR") || die 'project path does not exist'
  [[ -d "$root" ]] || die 'project path is not a directory'
  home=$(realpath -e -- "$HOME")
  if [[ "$root" == / || "$root" == "$home" ]]; then
    die "refusing over-broad project path: $root"
  fi
  case "$home/" in "$root/"*) die "refusing over-broad project path: $root" ;; esac
  printf '%s\n' "$root"
}

scan_sensitive_paths() {
  local root=$1 path rel base lower
  local -a blocked=()
  while IFS= read -r -d '' path; do
    rel=${path#"$root"/}
    base=${path##*/}
    lower=${base,,}
    case "$lower" in
      .env.example|.env.sample|.env.template|*.env.example|*.env.sample|*.env.template) continue ;;
    esac
    blocked+=("$rel")
  done < <(
    find "$root" -xdev \
      \( -path "$root/.git" -o -path "$root/.git/*" \) -prune -o \
      \( \
        \( -type d \( -iname '.ssh' -o -iname '.aws' -o -iname '.config' -o -iname 'secrets' -o -iname '.secrets' -o -iname 'credentials' -o -iname '.credentials' \) \) -o \
        \( -type f \( -name '.env' -o -name '.env.*' -o -name '*.env' -o -iname 'id_rsa' -o -iname 'id_dsa' -o -iname 'id_ecdsa' -o -iname 'id_ed25519' -o -iname '*.pem' -o -iname '*.key' -o -iname '*.p12' -o -iname '*.pfx' \) \) \
      \) -print0
  )
  if [[ -f "$root/.git/config" ]] && grep -Eq 'https?://[^/@[:space:]]+:[^/@[:space:]]+@' "$root/.git/config"; then
    blocked+=('.git/config')
  fi
  if ((${#blocked[@]})); then
    printf '%s\n' "${blocked[@]}" | LC_ALL=C sort -u | while IFS= read -r rel; do
      printf 'claudecodex: blocked sensitive path: %s\n' "$rel" >&2
    done
    return 1
  fi
}

validate_env_file() {
  [[ -n "$ENV_FILE" ]] || return 0
  local root=$1 env_path mode perm
  env_path=$(realpath -e -- "$ENV_FILE") || die 'env file does not exist'
  case "$env_path" in "$root"|"$root"/*) die 'env file must be outside the mounted checkout' ;; esac
  mode=$(stat -c '%a' "$env_path")
  perm=$((8#$mode))
  (( (perm & 077) == 0 )) || die 'env file must not be group/world accessible'
  ENV_FILE=$env_path
}

ensure_volume() {
  if ! podman volume exists "$STATE_VOLUME"; then
    run_or_print podman volume create --label io.claudecodex.role=state "$STATE_VOLUME" >/dev/null
  fi
}

reject_dangerous_args() {
  local arg
  for arg in "${PASSTHRU[@]}"; do
    case "$arg" in
      --permission-mode|--permission-mode=*)
        die "permission-mode overrides are forbidden: $arg"
        ;;
      --dangerously-skip-permissions)
        die "dangerous Claude permission flag is forbidden: $arg"
        ;;
    esac
  done
}

container_command() {
  local state_mode=$1 network=$2 mount_workspace=$3 subcommand=$4
  shift 4
  local -a args=(
    podman run --rm
    --name "claudecodex-${subcommand}-$$"
    --hostname claudecodex
    --userns=keep-id:uid=1000,gid=1000
    --read-only --read-only-tmpfs=false
    --cap-drop=ALL --security-opt=no-new-privileges
    --pids-limit=512 --memory=8g --cpus=4 --log-driver=none
    --pid=private --ipc=private --uts=private
    --network "$network"
    --tmpfs /tmp:rw,nosuid,nodev,size=1g,mode=1777
    --tmpfs /run:rw,nosuid,nodev,size=64m,mode=0755
    --tmpfs /home/agent/.ssh:ro,nosuid,nodev,noexec,size=64k,mode=000
    --tmpfs /home/agent/.aws:ro,nosuid,nodev,noexec,size=64k,mode=000
    --tmpfs /home/agent/.config:ro,nosuid,nodev,noexec,size=64k,mode=000
    --workdir /workspace
  )
  if [[ -t 0 && -t 1 ]]; then args+=(--interactive --tty); fi
  if [[ "$state_mode" == rw ]]; then
    args+=(--volume "$STATE_VOLUME:/home/agent:Z,U")
  else
    args+=(--volume "$STATE_VOLUME:/home/agent:Z,ro")
  fi
  if [[ "$mount_workspace" == yes ]]; then
    args+=(--volume "$WORKSPACE:/workspace:Z,rw")
  fi
  [[ -z "$ENV_FILE" ]] || args+=(--env-file "$ENV_FILE")
  args+=(--env "CLAUDECODEX_TRUST_CONFIG=$TRUST_CONFIG")
  args+=("$IMAGE" "$subcommand" "$@")
  run_or_print "${args[@]}"
}
```

Complete the command dispatch exactly as follows:

```bash
case "$COMMAND" in
  build)
    run_or_print podman build --pull=always --tag "$IMAGE" "$SCRIPT_DIR"
    ;;
  auth|auth-status|doctor)
    ensure_volume
    if [[ "$COMMAND" == auth && "$DRY_RUN" != 1 ]] && { [[ ! -t 0 ]] || [[ ! -t 1 ]]; }; then
      die 'auth requires an interactive terminal'
    fi
    container_command rw slirp4netns:allow_host_loopback=false no "$COMMAND" "${PASSTHRU[@]}"
    ;;
  config-diff)
    podman volume exists "$STATE_VOLUME" || die "state volume does not exist: $STATE_VOLUME"
    container_command ro none no config-diff "${PASSTHRU[@]}"
    ;;
  run|shell)
    WORKSPACE=$(canonical_workspace)
    scan_sensitive_paths "$WORKSPACE" || exit 1
    validate_env_file "$WORKSPACE"
    reject_dangerous_args
    ensure_volume
    container_command rw slirp4netns:allow_host_loopback=false yes "$COMMAND" "${PASSTHRU[@]}"
    ;;
  fresh)
    WORKSPACE=$(canonical_workspace)
    scan_sensitive_paths "$WORKSPACE" || exit 1
    validate_env_file "$WORKSPACE"
    STATE_VOLUME="${DEFAULT_STATE_VOLUME}-fresh-$(date -u +%Y%m%dT%H%M%SZ)-$$"
    printf 'created fresh state volume: %s\n' "$STATE_VOLUME"
    ensure_volume
    container_command rw slirp4netns:allow_host_loopback=false no auth
    container_command rw slirp4netns:allow_host_loopback=false yes run "${PASSTHRU[@]}"
    ;;
  reset)
    podman volume exists "$STATE_VOLUME" || die "state volume does not exist: $STATE_VOLUME"
    if [[ -n "$(podman ps -a --filter "volume=$STATE_VOLUME" -q)" ]]; then
      die "state volume is in use: $STATE_VOLUME"
    fi
    printf 'state volume selected for reset: %s\n' "$STATE_VOLUME"
    if [[ "$FORCE" != 1 && "$DRY_RUN" != 1 ]]; then
      read -r -p "Type RESET to remove only this volume: " answer
      [[ "$answer" == RESET ]] || die 'reset cancelled'
    fi
    run_or_print podman volume rm "$STATE_VOLUME"
    ;;
  *) die "unknown command: $COMMAND" ;;
esac
```

Make the command executable:

```bash
chmod 0755 claudecodex
```

- [ ] **Step 4: Run host-wrapper tests and syntax validation**

Run:

```bash
bash -n claudecodex tests/test_host_wrapper.sh
bash tests/test_host_wrapper.sh
```

Expected: `PASS: host wrapper`.

- [ ] **Step 5: Commit the host boundary**

```bash
git add claudecodex tests/test_host_wrapper.sh
git commit -m "feat: add rootless Podman host boundary

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 3: Implement the safe container entrypoint and supervised proxy flow

**Files:**
- Create: `container/entrypoint.sh`
- Create: `tests/test_entrypoint.sh`

**Interfaces:**
- Consumes: `HOME=/home/agent`, `CCP_CONFIG_DIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, non-secret `CLAUDECODEX_*` tuning, and entrypoint subcommand.
- Produces: `run`, `auth`, `auth-status`, `doctor`, `config-diff`, `shell`; starts proxy only on `127.0.0.1`; invokes `claude` with safe defaults.

- [ ] **Step 1: Write entrypoint tests with fake Claude/proxy executables**

Create `tests/test_entrypoint.sh`. The fake proxy must:

- make `codex auth status` fail when `FAKE_AUTH_STATUS=missing` and succeed otherwise;
- make `codex auth device` record its arguments;
- make `serve --port N` start `python3 -m http.server N --bind 127.0.0.1`;
- print `gpt-5.6-sol` for `models`.

The fake Claude executable writes its arguments and selected environment variables to `FAKE_CLAUDE_LOG`. Test these exact behaviors:

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/home"
export FAKE_PROXY_LOG="$TMP/proxy.log" FAKE_CLAUDE_LOG="$TMP/claude.log"

cat >"$TMP/bin/claude-code-proxy" <<'PROXY'
#!/usr/bin/env bash
set -euo pipefail
printf '%q ' "$@" >>"$FAKE_PROXY_LOG"; printf '\n' >>"$FAKE_PROXY_LOG"
case "${1:-} ${2:-} ${3:-}" in
  'codex auth status') [[ "${FAKE_AUTH_STATUS:-ok}" == ok ]] ;;
  'codex auth device') exit 0 ;;
  'serve --port '*) port=$3; exec python3 -m http.server "$port" --bind 127.0.0.1 ;;
  *)
    case "${1:-}" in
      --version) printf 'claude-code-proxy 0.1.25\n' ;;
      models) printf 'gpt-5.6-sol\n' ;;
      serve)
        port=18765
        while (($#)); do [[ "$1" == --port ]] && { port=$2; break; }; shift; done
        exec python3 -m http.server "$port" --bind 127.0.0.1
        ;;
    esac
    ;;
esac
PROXY

cat >"$TMP/bin/claude" <<'CLAUDE'
#!/usr/bin/env bash
set -euo pipefail
{
  printf 'ARGS='; printf '%q ' "$@"; printf '\n'
  printf 'BASE=%s\n' "${ANTHROPIC_BASE_URL:-}"
  printf 'MODEL=%s\n' "${ANTHROPIC_MODEL:-}"
  printf 'DISABLE_MDS=%s\n' "${CLAUDE_CODE_DISABLE_CLAUDE_MDS:-}"
} >"$FAKE_CLAUDE_LOG"
CLAUDE
chmod 0755 "$TMP/bin/claude-code-proxy" "$TMP/bin/claude"

common_env=(
  env PATH="$TMP/bin:$PATH" HOME="$TMP/home"
  CCP_CONFIG_DIR="$TMP/home/.codex/claude-code-proxy"
  XDG_CONFIG_HOME="$TMP/home/.local/xdg-config"
  XDG_STATE_HOME="$TMP/home/.local/state"
  CLAUDECODEX_PORT=28765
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
assert_contains "$claude_log" '--model gpt-5.6-sol'
assert_contains "$claude_log" '--effort max'
assert_contains "$claude_log" 'BASE=http://127.0.0.1:28765'
assert_contains "$claude_log" 'DISABLE_MDS=1'

CLAUDECODEX_TRUST_CONFIG=1 "${common_env[@]}" "$ROOT/container/entrypoint.sh" run -p hello
assert_not_contains "$(<"$FAKE_CLAUDE_LOG")" '--safe-mode'

if "${common_env[@]}" "$ROOT/container/entrypoint.sh" run --dangerously-skip-permissions >"$TMP/out" 2>"$TMP/err"; then
  fail 'entrypoint accepted dangerous permission bypass'
fi
assert_contains "$(<"$TMP/err")" 'forbidden permission option'

printf 'PASS: container entrypoint\n'
```

- [ ] **Step 2: Run the entrypoint test to verify it fails**

Run:

```bash
bash tests/test_entrypoint.sh
```

Expected: nonzero exit because `container/entrypoint.sh` does not exist.

- [ ] **Step 3: Implement safe startup and process supervision**

Create `container/entrypoint.sh` with:

```bash
#!/usr/bin/env bash
set -euo pipefail
umask 077

export HOME=/home/agent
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

fail() { printf 'container-entrypoint: %s\n' "$*" >&2; exit 1; }

prepare_home() {
  mkdir -p "$CLAUDE_CONFIG_DIR" "$CCP_CONFIG_DIR" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME/claude-code-proxy"
  [[ -w "$HOME" && -w "$CLAUDE_CONFIG_DIR" && -w "$CCP_CONFIG_DIR" ]] || fail 'state volume is not writable by uid 1000'
}

validate_tuning() {
  [[ "$PORT" =~ ^[0-9]+$ ]] && ((PORT > 0 && PORT < 65536)) || fail 'invalid CLAUDECODEX_PORT'
  [[ "$CONTEXT" =~ ^[0-9]+$ ]] && ((CONTEXT >= 1000)) || fail 'invalid CLAUDECODEX_CONTEXT'
  [[ "$EFFORT" =~ ^(low|medium|high|xhigh|max)$ ]] || fail 'invalid CLAUDECODEX_EFFORT'
  [[ "${CLAUDECODEX_SKIP_PERMISSIONS:-0}" == 0 ]] || fail 'CLAUDECODEX_SKIP_PERMISSIONS is forbidden'
}

validate_claude_args() {
  local previous= arg
  for arg in "$@"; do
    case "$arg" in
      --dangerously-skip-permissions|--allow-dangerously-skip-permissions|--permission-mode=bypass)
        fail "forbidden permission option: $arg" ;;
    esac
    if [[ "$previous" == --permission-mode && "$arg" == bypass ]]; then
      fail 'forbidden permission option: --permission-mode bypass'
    fi
    if [[ "$TRUST_CONFIG" != 1 ]]; then
      case "$arg" in
        --settings|--settings=*|--setting-sources|--setting-sources=*|--mcp-config|--mcp-config=*|--plugin-dir|--plugin-dir=*)
          fail "customization option requires --trust-config: $arg" ;;
      esac
    fi
    previous=$arg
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
    kill -0 "$proxy_pid" 2>/dev/null || fail "proxy exited before readiness; inspect $XDG_STATE_HOME/claude-code-proxy/stdio.log"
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
  claude-code-proxy codex auth status >/dev/null 2>&1 || fail 'Codex OAuth is missing or expired; run ./claudecodex auth'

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

  local proxy_log="$XDG_STATE_HOME/claude-code-proxy/stdio.log"
  claude-code-proxy serve --port "$PORT" --no-monitor >>"$proxy_log" 2>&1 &
  proxy_pid=$!
  wait_for_proxy

  local -a flags=(--model "$MODEL" --effort "$EFFORT")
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
  run) run_claude "$@" ;;
  auth) exec claude-code-proxy codex auth device "$@" ;;
  auth-status) exec claude-code-proxy codex auth status "$@" ;;
  doctor)
    printf 'uid=%s gid=%s\n' "$(id -u)" "$(id -g)"
    claude --version
    claude-code-proxy --version
    printf 'claude_config=%s\nproxy_config=%s\n' "$CLAUDE_CONFIG_DIR" "$CCP_CONFIG_DIR"
    if claude-code-proxy codex auth status; then :; else printf 'oauth=missing\n'; fi
    claude-code-proxy models | grep -F 'gpt-5.6-sol' >/dev/null || fail 'gpt-5.6-sol is absent from proxy model catalog'
    ;;
  shell)
    [[ "${1:-}" != -- ]] || shift
    if (($#)); then exec "$@"; else exec /bin/bash --noprofile --norc; fi
    ;;
  *) fail "unknown subcommand: $command" ;;
esac
```

Make it executable:

```bash
chmod 0755 container/entrypoint.sh
```

- [ ] **Step 4: Run entrypoint tests**

Run:

```bash
bash -n container/entrypoint.sh tests/test_entrypoint.sh
bash tests/test_entrypoint.sh
```

Expected: `PASS: container entrypoint`.

- [ ] **Step 5: Commit the supervised runtime**

```bash
git add container/entrypoint.sh tests/test_entrypoint.sh
git commit -m "feat: supervise safe Claude proxy sessions

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 4: Add offline poisoned-config comparison

**Files:**
- Create: `container/config-diff.sh`
- Create: `tests/test_config_diff.sh`

**Interfaces:**
- Consumes: state volume at `/home/agent` or test `HOME`.
- Produces: metadata-only lines such as `ADDED mode=600 path=.claude/settings.json`; exit zero for clean state and exit two when config drift exists.

- [ ] **Step 1: Write a redaction-focused failing test**

Create `tests/test_config_diff.sh`:

```bash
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

printf 'PASS: config diff redaction\n'
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
bash tests/test_config_diff.sh
```

Expected: nonzero exit because `container/config-diff.sh` does not exist.

- [ ] **Step 3: Implement metadata-only comparison**

Create `container/config-diff.sh`:

```bash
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
  while IFS= read -r -d '' path; do report "$path"; done < <(
    find "$home/.claude/projects" -type d -name memory -print0 2>/dev/null
  )
fi

if [[ "$found" == 0 ]]; then
  printf 'configuration baseline: clean\n'
  exit 0
fi
printf 'configuration baseline: drift detected; OAuth, sessions, caches, and logs were excluded\n'
exit 2
```

Make it executable:

```bash
chmod 0755 container/config-diff.sh
```

- [ ] **Step 4: Verify comparison and redaction**

Run:

```bash
bash -n container/config-diff.sh tests/test_config_diff.sh
bash tests/test_config_diff.sh
```

Expected: `PASS: config diff redaction`.

- [ ] **Step 5: Commit recovery diagnostics**

```bash
git add container/config-diff.sh tests/test_config_diff.sh
git commit -m "feat: add redacted config drift checks

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 5: Build the pinned runtime image

**Files:**
- Create: `Containerfile`
- Create: `tests/test_containerfile.sh`

**Interfaces:**
- Consumes: `package.json`, `package-lock.json`, container scripts.
- Produces: image `localhost/claudecodex-podman:0.1.0`; executables `claude`, `claude-code-proxy`, `container-entrypoint`, and `config-diff`; runtime user `agent` UID/GID 1000.

- [ ] **Step 1: Write static Containerfile tests**

Create `tests/test_containerfile.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
assert_file "$ROOT/Containerfile"
text=$(<"$ROOT/Containerfile")
assert_contains "$text" 'sha256:4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498'
assert_contains "$text" 'CLAUDE_CODE_PROXY_VERSION=0.1.25'
assert_contains "$text" '87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0'
assert_contains "$text" 'npm ci --omit=dev'
assert_contains "$text" 'shellcheck'
assert_contains "$text" 'USER 1000:1000'
assert_contains "$text" 'ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/container-entrypoint"]'
assert_not_contains "$text" 'curl | sh'
assert_not_contains "$text" 'ADD https://'
printf 'PASS: Containerfile contract\n'
```

- [ ] **Step 2: Run the static test to verify it fails**

Run:

```bash
bash tests/test_containerfile.sh
```

Expected: nonzero exit because `Containerfile` does not exist.

- [ ] **Step 3: Implement the checksum-pinned multi-stage image**

Create `Containerfile`:

```dockerfile
FROM docker.io/library/node:22-trixie-slim@sha256:4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498 AS runtime-deps

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      bash ca-certificates curl git jq less openssh-client passwd procps ripgrep tini \
    && rm -rf /var/lib/apt/lists/*

FROM runtime-deps AS claude-build
WORKDIR /opt/claude-code
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund \
    && ./node_modules/.bin/claude --version | grep -Fx '2.1.220 (Claude Code)'

FROM runtime-deps AS proxy-build
ARG CLAUDE_CODE_PROXY_VERSION=0.1.25
ARG CLAUDE_CODE_PROXY_SHA256=87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0
RUN curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
      "https://github.com/raine/claude-code-proxy/releases/download/v${CLAUDE_CODE_PROXY_VERSION}/claude-code-proxy-linux-amd64.tar.gz" \
      --output /tmp/claude-code-proxy.tar.gz \
    && printf '%s  %s\n' "$CLAUDE_CODE_PROXY_SHA256" /tmp/claude-code-proxy.tar.gz | sha256sum --check --strict - \
    && mkdir -p /out \
    && tar -xzf /tmp/claude-code-proxy.tar.gz -C /out \
    && test -x /out/claude-code-proxy \
    && /out/claude-code-proxy --version | grep -Fx "claude-code-proxy ${CLAUDE_CODE_PROXY_VERSION}"

FROM runtime-deps AS lint
RUN apt-get update \
    && apt-get install -y --no-install-recommends shellcheck \
    && rm -rf /var/lib/apt/lists/*
COPY claudecodex /src/claudecodex
COPY container/*.sh /src/container/
COPY tests/*.sh /src/tests/
RUN shellcheck /src/claudecodex /src/container/*.sh /src/tests/*.sh \
    && touch /lint-passed

FROM runtime-deps AS final
RUN usermod --login agent --home /home/agent --move-home node \
    && groupmod --new-name agent node \
    && mkdir -p /workspace /home/agent \
    && chown -R 1000:1000 /workspace /home/agent
COPY --from=claude-build /opt/claude-code /opt/claude-code
RUN ln -s /opt/claude-code/node_modules/.bin/claude /usr/local/bin/claude
COPY --from=proxy-build /out/claude-code-proxy /usr/local/bin/claude-code-proxy
COPY --from=lint /lint-passed /usr/share/claudecodex/lint-passed
COPY --chmod=0555 container/entrypoint.sh /usr/local/bin/container-entrypoint
COPY --chmod=0555 container/config-diff.sh /usr/local/bin/config-diff

ENV HOME=/home/agent \
    CLAUDE_CONFIG_DIR=/home/agent/.claude \
    CCP_CONFIG_DIR=/home/agent/.codex/claude-code-proxy \
    XDG_CONFIG_HOME=/home/agent/.local/xdg-config \
    XDG_STATE_HOME=/home/agent/.local/state
WORKDIR /workspace
USER 1000:1000
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/container-entrypoint"]
CMD ["run"]
```

- [ ] **Step 4: Run static tests and build the real image**

Run:

```bash
bash tests/test_containerfile.sh
podman build --pull=always --tag localhost/claudecodex-podman:0.1.0 .
podman run --rm --entrypoint /usr/local/bin/claude localhost/claudecodex-podman:0.1.0 --version
podman run --rm --entrypoint /usr/local/bin/claude-code-proxy localhost/claudecodex-podman:0.1.0 --version
```

Expected:

```text
PASS: Containerfile contract
2.1.220 (Claude Code)
claude-code-proxy 0.1.25
```

The package postinstall is intentionally enabled: the locked Claude package copies its locked platform binary over `bin/claude.exe`. The verified proxy archive contains a single top-level executable named `claude-code-proxy`, so no archive path adjustment is permitted.

- [ ] **Step 5: Commit the reproducible image**

```bash
git add Containerfile tests/test_containerfile.sh
git commit -m "build: add pinned claudecodex image

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 6: Verify real rootless runtime isolation and recovery semantics

**Files:**
- Create: `tests/smoke.sh`
- Modify only if a verified runtime mismatch requires it: `claudecodex`, `container/entrypoint.sh`, `Containerfile`

**Interfaces:**
- Consumes: built image and host wrapper.
- Produces: executable evidence for UID mapping, mounts, read-only rootfs, masked paths, no ports, state persistence, fresh isolation, reset scope, and missing-auth failure.

- [ ] **Step 1: Write the rootless Podman smoke test**

Create `tests/smoke.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
IMAGE=${CLAUDECODEX_IMAGE:-localhost/claudecodex-podman:0.1.0}
suffix="$$"
state_a="claudecodex-smoke-a-$suffix"
state_b="claudecodex-smoke-b-$suffix"
name="claudecodex-smoke-$suffix"
work=$(mktemp -d)
cleanup() {
  podman rm -f "$name" >/dev/null 2>&1 || true
  podman volume rm -f "$state_a" "$state_b" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

git -C "$work" init -q
printf 'workspace-preserved\n' >"$work/workspace-marker"
assert_eq true "$(podman info --format '{{.Host.Security.Rootless}}')" 'Podman must be rootless'
assert_eq amd64 "$(podman info --format '{{.Host.Arch}}')" 'host architecture must be amd64'
podman volume create --label io.claudecodex.role=state "$state_a" >/dev/null
podman volume create --label io.claudecodex.role=state "$state_b" >/dev/null

claude_version=$(podman run --rm --entrypoint /usr/local/bin/claude "$IMAGE" --version)
assert_eq '2.1.220 (Claude Code)' "$claude_version" 'Claude version mismatch'
proxy_version=$(podman run --rm --entrypoint /usr/local/bin/claude-code-proxy "$IMAGE" --version)
assert_eq 'claude-code-proxy 0.1.25' "$proxy_version" 'proxy version mismatch'

start_shell() {
  local state=$1
  podman run -d --name "$name" --hostname claudecodex \
    --userns=keep-id:uid=1000,gid=1000 \
    --read-only --read-only-tmpfs=false \
    --cap-drop=ALL --security-opt=no-new-privileges \
    --pids-limit=512 --memory=8g --cpus=4 --log-driver=none
    --pid=private --ipc=private --uts=private \
    --network slirp4netns:allow_host_loopback=false \
    --tmpfs /tmp:rw,nosuid,nodev,size=1g,mode=1777 \
    --tmpfs /run:rw,nosuid,nodev,size=64m,mode=0755 \
    --tmpfs /home/agent/.ssh:ro,nosuid,nodev,noexec,size=64k,mode=000 \
    --tmpfs /home/agent/.aws:ro,nosuid,nodev,noexec,size=64k,mode=000 \
    --tmpfs /home/agent/.config:ro,nosuid,nodev,noexec,size=64k,mode=000 \
    --volume "$state:/home/agent:Z,U" \
    --volume "$work:/workspace:Z,rw" \
    --workdir /workspace \
    "$IMAGE" shell -- sleep 60 >/dev/null
}

start_shell "$state_a"
inspect=$(podman inspect "$name")
assert_eq true "$(jq -r '.[0].HostConfig.ReadonlyRootfs' <<<"$inspect")" 'rootfs must be read-only'
assert_eq 1000 "$(podman exec "$name" id -u)" 'container uid must be 1000'
ports=$(jq -c '.[0].NetworkSettings.Ports // {}' <<<"$inspect")
assert_eq '{}' "$ports" 'no ports may be published'
mounts=$(jq -r '.[0].Mounts[] | select(.Type == "bind" or .Type == "volume") | .Destination' <<<"$inspect")
assert_contains "$mounts" '/workspace'
assert_contains "$mounts" '/home/agent'
assert_eq 2 "$(wc -l <<<"$mounts" | tr -d ' ')" 'only two persistent mounts are allowed'
security=$(jq -r '.[0].HostConfig.SecurityOpt[]?' <<<"$inspect")
assert_contains "$security" 'no-new-privileges'
if podman exec "$name" sh -c 'touch /usr/local/share/rootfs-write' >/dev/null 2>&1; then
  fail 'read-only root filesystem accepted a write'
fi
podman exec "$name" sh -c 'touch /workspace/workspace-write /home/agent/state-marker'
podman exec "$name" sh -c 'test ! -r /home/agent/.ssh && test ! -r /home/agent/.aws && test ! -r /home/agent/.config'
podman rm -f "$name" >/dev/null

start_shell "$state_a"
podman exec "$name" test -f /home/agent/state-marker
podman rm -f "$name" >/dev/null
start_shell "$state_b"
if podman exec "$name" test -e /home/agent/state-marker; then
  fail 'fresh volume inherited state marker'
fi
podman rm -f "$name" >/dev/null

set +e
"$ROOT/claudecodex" --project-dir "$work" --state-volume "$state_b" run >"$work/run.out" 2>"$work/run.err"
status=$?
set -e
[[ "$status" -ne 0 ]] || fail 'unauthenticated run unexpectedly succeeded'
assert_contains "$(<"$work/run.err")" 'run ./claudecodex auth'

"$ROOT/claudecodex" --state-volume "$state_b" --force reset >/dev/null
if podman volume exists "$state_b"; then fail 'reset left the selected state volume'; fi
assert_eq 'workspace-preserved' "$(<"$work/workspace-marker")" 'reset modified the checkout'
printf 'PASS: rootless runtime isolation\n'
```

This script is the executable evidence for rootless mode, both version pins, UID mapping, exactly two persistent mounts, read-only rootfs, no ports, masked paths, writable workspace/state, persistence, fresh isolation, missing-auth failure, and reset scope.

- [ ] **Step 2: Run the smoke test and capture the first failing invariant**

Run:

```bash
chmod 0755 tests/smoke.sh
bash tests/smoke.sh
```

Expected before runtime adjustments: either all checks pass or the script stops on one concrete Podman/runtime mismatch with the failed assertion printed.

- [ ] **Step 3: Make only evidence-driven compatibility corrections**

For each concrete failure:

- preserve rootless `keep-id`, read-only rootfs, no port publication, no host-home mounts, safe mode, and permission-bypass rejection;
- change mount syntax or process supervision only when Podman/CLI output proves the current syntax invalid;
- add a regression assertion to `tests/smoke.sh` before changing implementation;
- rerun the focused assertion, then the full smoke test.

Do not weaken SELinux relabeling, capabilities, `no-new-privileges`, masked paths, or state isolation to make the test pass.

- [ ] **Step 4: Run the complete automated suite**

Run:

```bash
for test in tests/test_metadata.sh tests/test_host_wrapper.sh tests/test_entrypoint.sh tests/test_config_diff.sh tests/test_containerfile.sh; do
  bash "$test"
done
bash tests/smoke.sh
```

Expected: every test prints a `PASS:` line and exits zero.

- [ ] **Step 5: Commit verified runtime behavior**

```bash
git add tests/smoke.sh claudecodex container/entrypoint.sh Containerfile
git commit -m "test: verify rootless runtime isolation

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 7: Document exact operations, credential flow, and recovery

**Files:**
- Create: `README.md`
- Create: `THIRD_PARTY_NOTICES.md`
- Create: `tests/test_docs.sh`
- Modify: `.env.example` only if verified runtime variable names changed.

**Interfaces:**
- Consumes: final wrapper commands and tested image tag.
- Produces: user-facing output in the requested order: five architecture bullets, build commands, runtime command, credential/reset behavior, isolation checklist.

- [ ] **Step 1: Write a failing documentation contract**

Create `tests/test_docs.sh`:

```bash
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
assert_not_contains "$readme" '--dangerously-skip-permissions'
notices=$(<"$ROOT/THIRD_PARTY_NOTICES.md")
assert_contains "$notices" '@anthropic-ai/claude-code 2.1.220'
assert_contains "$notices" 'claude-code-proxy 0.1.25'
assert_contains "$notices" '87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0'
printf 'PASS: documentation contract\n'
```

- [ ] **Step 2: Run the documentation test to verify it fails**

Run:

```bash
bash tests/test_docs.sh
```

Expected: nonzero exit because `README.md` is absent.

- [ ] **Step 3: Write the operational README in the required order**

Create `README.md` with this operational content, preserving the five opening bullets and section order:

````markdown
# claudecodex on rootless Podman

- A newly built, checksum-pinned image runs Claude Code and `claude-code-proxy`; it imports no prior agent state or governance instructions.
- `claudecodex` launches the real Claude Code UI, which talks to the proxy only on container loopback `127.0.0.1:18765` and streams GPT-5.6-sol responses back.
- Rootless Podman mounts exactly one selected checkout at `/workspace` plus one named state volume at `/home/agent`; it never mounts the host home, keys, cloud credentials, browser profile, or container-engine socket.
- Proxy-owned Codex OAuth lives in the named volume, while safe mode disables inherited Claude instructions and normal tool permission prompts remain enabled.
- Fresh-volume, metadata-only config comparison, and scoped reset commands recover from suspected instruction poisoning without changing the checkout.

## Build

```bash
cd /path/to/claudecodex-podman
./claudecodex build
```

Equivalent image build:

```bash
podman build --pull=always --tag localhost/claudecodex-podman:0.1.0 .
```

## Authenticate with Codex OAuth

Run the proxy-owned headless device flow. This mounts the state volume but not the checkout:

```bash
./claudecodex auth
```

Follow the displayed ChatGPT Plus/Pro device instructions. This is the only required credential action; no Anthropic or OpenAI API key is used.

## Run

```bash
./claudecodex run
```

The exact runtime shape is:

```bash
podman run --rm --hostname claudecodex \
  --userns=keep-id:uid=1000,gid=1000 \
  --read-only --read-only-tmpfs=false \
  --cap-drop=ALL --security-opt=no-new-privileges \
  --pids-limit=512 --pid=private --ipc=private --uts=private \
  --network slirp4netns:allow_host_loopback=false \
  --tmpfs /tmp:rw,nosuid,nodev,size=1g,mode=1777 \
  --tmpfs /run:rw,nosuid,nodev,size=64m,mode=0755 \
  --tmpfs /home/agent/.ssh:ro,nosuid,nodev,noexec,size=64k,mode=000 \
  --tmpfs /home/agent/.aws:ro,nosuid,nodev,noexec,size=64k,mode=000 \
  --tmpfs /home/agent/.config:ro,nosuid,nodev,noexec,size=64k,mode=000 \
  --volume claudecodex-podman-state:/home/agent:Z,U \
  --volume "$PWD:/workspace:Z,rw" \
  --workdir /workspace \
  --env CLAUDECODEX_TRUST_CONFIG=0 \
  localhost/claudecodex-podman:0.1.0 run
```

No host port is published. The proxy is reachable only by Claude Code inside the same container.

To inspect the generated command without launching it:

```bash
./claudecodex --dry-run run
```

## Non-secret tuning

`.env.example` contains model, effort, context, and proxy-port defaults. If you use an env file, keep it outside the mounted checkout:

```bash
install -d -m 0700 "$HOME/.local/share/claudecodex-podman"
cp .env.example "$HOME/.local/share/claudecodex-podman/runtime.env"
chmod 0600 "$HOME/.local/share/claudecodex-podman/runtime.env"
./claudecodex --env-file "$HOME/.local/share/claudecodex-podman/runtime.env" run
```

The wrapper rejects an env file located within `/workspace` or readable by group/other users.

## Credential and state flow

- Claude state: `/home/agent/.claude`.
- Proxy configuration root: `/home/agent/.codex/claude-code-proxy`.
- Proxy-owned Codex OAuth: `/home/agent/.codex/claude-code-proxy/codex/auth.json`.
- Proxy logs: `/home/agent/.local/state/claude-code-proxy`.
- Persistent Podman volume: `claudecodex-podman-state`.

Nothing is baked into the image or copied from host credential stores. `claude-code-proxy codex auth logout` removes the local credential but does not revoke a provider refresh token; revoke provider access separately when required.

## Instruction trust

Normal runs set `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` and use Claude Code safe mode, disabling filesystem CLAUDE.md files, auto-memory, skills, plugins, hooks, MCP servers, custom commands, and custom agents. To explicitly re-enable the active project/user configuration for one invocation:

```bash
./claudecodex --trust-config run
```

The wrapper refuses dangerous permission-bypass options. The selected checkout is writable because coding workflows require edits, but likely secret-bearing paths cause launch refusal.

## Poisoning recovery

Compare configuration-bearing state offline. OAuth files, sessions, caches, and logs are excluded and no file contents are printed:

```bash
./claudecodex config-diff
```

Create a distinct empty state volume, perform device OAuth, and launch safely while preserving the suspect volume:

```bash
./claudecodex fresh
```

Delete only the selected container-state volume after confirming the exact name:

```bash
./claudecodex reset
```

For scripted deletion after independently verifying the name:

```bash
./claudecodex --state-volume claudecodex-podman-state --force reset
```

Reset never changes `/workspace`; it requires a new OAuth login.

## Isolation checklist

1. Confirm rootless mode:

   ```bash
   podman info --format 'rootless={{.Host.Security.Rootless}} arch={{.Host.Arch}}'
   ```

2. Preview and inspect the runtime command:

   ```bash
   ./claudecodex --dry-run run
   ```

   Confirm one `/workspace` bind, one `/home/agent` volume, no host-home source, no socket/device mount, no privileged flag, and `--userns=keep-id:uid=1000,gid=1000`.

3. While a diagnostic shell container is running, inspect it:

   ```bash
   podman inspect CONTAINER \
     | jq '.[0] | {mounts: .Mounts, ports: .NetworkSettings.Ports, readOnly: .HostConfig.ReadonlyRootfs, capDrop: .HostConfig.CapDrop, security: .HostConfig.SecurityOpt}'
   podman exec CONTAINER id
   ```

4. Confirm the image metadata has no API keys or OAuth tokens:

   ```bash
   podman image inspect localhost/claudecodex-podman:0.1.0 \
     | jq '.[0].Config.Env'
   ```

5. Confirm state can be discarded independently:

   ```bash
   podman volume inspect claudecodex-podman-state
   ./claudecodex config-diff
   ```

## Limits and account risk

Outbound networking is required for OAuth and Codex model traffic. An approved command can therefore transmit mounted project data; this harness limits host filesystem and credential exposure but is not an outbound data-loss-prevention firewall.

`claude-code-proxy` is an unofficial subscription client. Its upstream project warns that provider terms, account access, and enforcement remain under the provider's control. Use only with your own ChatGPT Plus/Pro subscription for personal local work; do not expose the proxy publicly or resell access.

This harness requires no Docker Desktop, host-home mount, API key, native Codex CLI, cloud-managed enterprise feature, or browser-profile artifact.
````

Create `THIRD_PARTY_NOTICES.md`:

````markdown
# Third-Party Notices

## Claude Code

- Package: `@anthropic-ai/claude-code 2.1.220`
- Source: <https://github.com/anthropics/claude-code>
- Publisher: Anthropic
- Package integrity recorded in the design: `sha512-ogBrvwkqF9f8okmnXKxmRNHuvtFxFEffe5pWdqOV3iQDxlUOKirFqnyWC7NGXXnDA4WkkbPH8pvSbwyCR2Auyw==`
- License: see the license distributed with the npm package and upstream repository.

## claude-code-proxy

- Version: `claude-code-proxy 0.1.25`
- Source: <https://github.com/raine/claude-code-proxy>
- Linux amd64 archive SHA-256: `87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0`
- License: MIT.

## Node.js base image

- Image: `docker.io/library/node:22-trixie-slim`
- Pinned Linux amd64 digest: `sha256:4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498`
- Source and licenses: <https://github.com/nodejs/docker-node>

Claude, Claude Code, ChatGPT, Codex, GPT, Node.js, and related marks belong to their respective owners. This project is not affiliated with or endorsed by Anthropic, OpenAI, the `claude-code-proxy` maintainer, or the Node.js project.
````

- [ ] **Step 4: Verify docs against actual CLI output**

Run:

```bash
chmod 0755 tests/test_docs.sh
bash tests/test_docs.sh
./claudecodex --help
./claudecodex --dry-run run
```

Compare every README command and flag to actual output; correct the README rather than inventing compatibility aliases.

Expected: `PASS: documentation contract`.

- [ ] **Step 5: Commit documentation**

```bash
git add README.md THIRD_PARTY_NOTICES.md .env.example tests/test_docs.sh
git commit -m "docs: add build auth and recovery guide

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 8: Final security verification and clean handoff

**Files:**
- Modify only for verified defects: files implicated by failing checks.

**Interfaces:**
- Consumes: complete implementation and image.
- Produces: clean branch, passing test receipts, no leaked secrets, and an explicit operator OAuth gate.

- [ ] **Step 1: Run syntax, static, unit, and integration verification from a clean checkout state**

Run:

```bash
bash -n claudecodex container/*.sh tests/*.sh
for test in tests/test_metadata.sh tests/test_host_wrapper.sh tests/test_entrypoint.sh tests/test_config_diff.sh tests/test_containerfile.sh tests/test_docs.sh; do
  bash "$test"
done
podman build --pull=always --tag localhost/claudecodex-podman:0.1.0 .
bash tests/smoke.sh
```

Expected: all test scripts pass and image build succeeds.

- [ ] **Step 2: Verify image metadata and history contain no credential material**

Run:

```bash
podman image inspect localhost/claudecodex-podman:0.1.0 \
  | jq -e '.[0].Config.Env | all(test("API_KEY=|OPENAI_API_KEY=|ANTHROPIC_API_KEY=|refresh[_-]?token"; "i") | not)'
if podman history --no-trunc localhost/claudecodex-podman:0.1.0 \
  | grep -Ei 'API_KEY|OPENAI_API_KEY|ANTHROPIC_API_KEY|refresh[_-]?token'; then
  printf 'credential-like text found in image history\n' >&2
  exit 1
fi
if git grep -nEI '(sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY)' -- . ':!docs/superpowers/specs/*'; then
  printf 'credential-like material found\n' >&2
  exit 1
fi
```

Expected: jq exits zero; no credential-like material is found. Manually distinguish grep's no-match exit status from command errors.

- [ ] **Step 3: Verify exact runtime defaults without performing OAuth**

Run:

```bash
state="claudecodex-final-check-$$"
podman volume create --label io.claudecodex.role=state "$state"
trap 'podman volume rm -f "$state" >/dev/null 2>&1 || true' EXIT
./claudecodex --state-volume "$state" doctor
set +e
./claudecodex --state-volume "$state" run > /tmp/claudecodex-final.out 2> /tmp/claudecodex-final.err
status=$?
set -e
test "$status" -ne 0
grep -F 'run ./claudecodex auth' /tmp/claudecodex-final.err
```

Expected: doctor reports both pinned versions and missing OAuth; run fails closed before proxy startup with the auth remediation.

- [ ] **Step 4: Inspect repository state and commit any final verified corrections**

Run:

```bash
git diff --check
git status --short
git log --oneline --decorate -10
```

If verification required source corrections, commit only those corrections with:

```bash
git add --all
git diff --cached --check
git commit -m "fix: satisfy final harness verification

Co-Authored-By: Claude <noreply@anthropic.com>"
```

If no correction exists, do not create an empty commit.

- [ ] **Step 5: Stop before OAuth and use the branch-completion workflow**

Do not run `./claudecodex auth` automatically. Report that OAuth requires the operator's ChatGPT Plus/Pro device-code approval, then invoke `superpowers:finishing-a-development-branch` and follow its verification/options process.
