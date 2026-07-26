#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
IMAGE=${CLAUDECODEX_IMAGE:-localhost/claudecodex-podman:0.1.0}
suffix=$$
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
    "--userns=keep-id:uid=1000,gid=1000" \
    --read-only --read-only-tmpfs=false \
    --cap-drop=ALL --security-opt=no-new-privileges \
    --pids-limit=512 --memory=8g --cpus=4 --log-driver=none \
    --pid=private --ipc=private --uts=private \
    --network slirp4netns:allow_host_loopback=false \
    --tmpfs "/tmp:rw,nosuid,nodev,size=1g,mode=1777" \
    --tmpfs "/run:rw,nosuid,nodev,size=64m,mode=0755" \
    --tmpfs "/home/agent/.ssh:ro,nosuid,nodev,noexec,size=64k,mode=000" \
    --tmpfs "/home/agent/.aws:ro,nosuid,nodev,noexec,size=64k,mode=000" \
    --tmpfs "/home/agent/.config:ro,nosuid,nodev,noexec,size=64k,mode=000" \
    --volume "$state:/home/agent:Z,U" \
    --volume "$work:/workspace:Z,rw" \
    --workdir /workspace \
    "$IMAGE" shell -- sleep 60 >/dev/null
}

start_shell "$state_a"
inspect=$(podman inspect "$name")
assert_eq true "$(jq -r '.[0].HostConfig.ReadonlyRootfs' <<<"$inspect")" 'rootfs must be read-only'
assert_eq 1000 "$(podman exec "$name" id -u)" 'container uid must be 1000'
assert_eq 8589934592 "$(jq -r '.[0].HostConfig.Memory' <<<"$inspect")" 'memory limit must be 8 GiB'
assert_eq 4000000000 "$(jq -r '.[0].HostConfig.NanoCpus' <<<"$inspect")" 'CPU limit must be four CPUs'
assert_eq 512 "$(jq -r '.[0].HostConfig.PidsLimit' <<<"$inspect")" 'PID limit mismatch'
ports=$(jq -c '.[0].NetworkSettings.Ports // {}' <<<"$inspect")
assert_eq '{}' "$ports" 'no ports may be published'
mounts=$(jq -r '.[0].Mounts[] | select(.Type == "bind" or .Type == "volume") | .Destination' <<<"$inspect")
assert_contains "$mounts" '/workspace'
assert_contains "$mounts" '/home/agent'
assert_eq 2 "$(wc -l <<<"$mounts" | tr -d ' ')" 'only two persistent mounts are allowed'
security=$(jq -r '.[0].HostConfig.SecurityOpt[]?' <<<"$inspect")
assert_contains "$security" 'no-new-privileges'
cap_eff=$(podman exec "$name" sh -c "grep '^CapEff:' /proc/self/status | cut -f2")
assert_eq '0000000000000000' "$cap_eff" 'effective capabilities must be empty'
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
if podman volume exists "$state_b"; then
  fail 'reset left the selected state volume'
fi
assert_eq 'workspace-preserved' "$(<"$work/workspace-marker")" 'reset modified the checkout'
printf 'PASS: rootless runtime isolation\n'
