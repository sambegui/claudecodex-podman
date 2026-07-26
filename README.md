# claudecodex on rootless Podman

- A newly built, digest/checksum-pinned image runs Claude Code and `claude-code-proxy`; it imports no prior agent state or governance instructions.
- `claudecodex` launches the real Claude Code UI, which talks to the proxy only on container loopback `127.0.0.1:18765` and streams GPT-5.6-sol responses back.
- Rootless Podman mounts exactly one selected checkout at `/workspace` plus one named state volume at `/home/agent`; it never mounts the host home, private keys, cloud credentials, browser profile, or container-engine socket.
- Proxy-owned Codex OAuth lives in the named volume, while safe mode disables inherited Claude instructions and normal permission prompts remain enabled.
- Fresh-volume, metadata-only config comparison, and scoped reset commands recover from suspected instruction poisoning without changing the checkout.

## Build

```bash
cd /home/samuel/projects/claudecodex-podman
./claudecodex build
```

Equivalent image build:

```bash
podman build --pull=always --tag localhost/claudecodex-podman:0.1.0 .
```

The image is initially pinned for Linux/amd64. It installs Claude Code 2.1.220 and `claude-code-proxy` 0.1.25. No secret is accepted during the build.

## Authenticate with Codex OAuth

Run the proxy-owned headless device flow. This mounts the state volume but **does not mount the checkout**:

```bash
./claudecodex auth
```

Follow the displayed ChatGPT Plus/Pro device instructions. No Anthropic or OpenAI API key is used. The proxy owns an independent OAuth credential and does not reuse native Codex CLI credentials.

Check status without mounting the checkout:

```bash
./claudecodex auth-status
```

## Run

```bash
cd /home/samuel/projects/claudecodex-podman
./claudecodex run
```

The wrapper currently emits this runtime shape (the process-derived container-name suffix changes per invocation):

```bash
podman run --rm \
  --name claudecodex-run-$PID \
  --hostname claudecodex \
  --userns=keep-id:uid=1000,gid=1000 \
  --read-only --read-only-tmpfs=false \
  --cap-drop=ALL --security-opt=no-new-privileges \
  --pids-limit=512 --memory=8g --cpus=4 --log-driver=none \
  --pid=private --ipc=private --uts=private \
  --network slirp4netns:allow_host_loopback=false \
  --tmpfs /tmp:rw,nosuid,nodev,size=1g,mode=1777 \
  --tmpfs /run:rw,nosuid,nodev,size=64m,mode=0755 \
  --tmpfs /home/agent/.ssh:ro,nosuid,nodev,noexec,size=64k,mode=000 \
  --tmpfs /home/agent/.aws:ro,nosuid,nodev,noexec,size=64k,mode=000 \
  --tmpfs /home/agent/.config:ro,nosuid,nodev,noexec,size=64k,mode=000 \
  --workdir /workspace \
  --volume claudecodex-podman-state:/home/agent:Z,U \
  --volume /home/samuel/projects/claudecodex-podman:/workspace:Z,rw \
  --env CLAUDECODEX_TRUST_CONFIG=0 \
  localhost/claudecodex-podman:0.1.0 run
```

No host port is published. The unauthenticated proxy binds only to `127.0.0.1` inside the container and is reachable only by Claude Code in that container.

Print the exact command for the current checkout without launching it:

```bash
./claudecodex --dry-run run
```

Pass normal Claude arguments after `--`:

```bash
./claudecodex run -- -p "explain this repository"
```

The wrapper forbids every `--permission-mode` override and rejects `--dangerously-skip-permissions`. Samuel explicitly allowed `--allow-dangerously-skip-permissions`; that option makes bypass available but does not enable it by default, so normal prompts remain the launch default.

## Non-secret tuning

`.env.example` contains only model, effort, context, and proxy-port defaults. If you use an env file, keep it outside the mounted checkout and restrict its mode:

```bash
install -d -m 0700 "$HOME/.local/share/claudecodex-podman"
cp .env.example "$HOME/.local/share/claudecodex-podman/runtime.env"
chmod 0600 "$HOME/.local/share/claudecodex-podman/runtime.env"
./claudecodex \
  --env-file "$HOME/.local/share/claudecodex-podman/runtime.env" \
  run
```

The wrapper rejects an env file located within `/workspace` or readable by group/other users.

## Credential and state flow

The default Podman volume is `claudecodex-podman-state` and is mounted at `/home/agent`.

- Claude state: `/home/agent/.claude`.
- Proxy configuration root: `/home/agent/.codex/claude-code-proxy`.
- Proxy-owned Codex OAuth: `/home/agent/.codex/claude-code-proxy/codex/auth.json`.
- Proxy logs: `/home/agent/.local/state/claude-code-proxy`.
- Non-sensitive XDG config: `/home/agent/.local/xdg-config`.

Nothing is baked into image layers or copied from host credential stores. `claude-code-proxy codex auth logout` removes the local credential but does not revoke a provider refresh token; revoke provider access separately when required.

Traffic capture is forced off because captures can retain prompts, source, tools, and model responses.

## Instruction trust

Normal runs set `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` and use Claude Code safe mode. This disables filesystem CLAUDE.md files, auto-memory, skills, plugins, hooks, MCP servers, custom commands, and custom agents.

To explicitly re-enable active project/user configuration for one invocation:

```bash
./claudecodex --trust-config run
```

That flag is the re-approval boundary; it does not persist a trust certificate or modify the checkout.

The host preflight refuses `.env` files, private-key patterns, `.ssh`, `.aws`, `.config`, and secret/credential directory names in the selected checkout. `.env.example`, `.env.sample`, and `.env.template` remain allowed.

## Poisoning recovery

Compare configuration-bearing state offline. OAuth, sessions, caches, and logs are excluded, and no file contents or credential hashes are printed:

```bash
./claudecodex config-diff
```

Exit status `2` means drift was found and listed by relative path/mode.

Create a distinct empty state volume, perform device OAuth, and launch safely while preserving the suspect volume:

```bash
./claudecodex fresh
```

Delete only the selected state volume after confirming its exact name:

```bash
./claudecodex reset
```

For noninteractive deletion after independently verifying the name:

```bash
./claudecodex \
  --state-volume claudecodex-podman-state \
  --force reset
```

Reset never changes `/workspace`, images, or unrelated volumes. It requires a new OAuth login.

## Isolation checklist

1. Confirm the execution boundary:

   ```bash
   podman info --format 'rootless={{.Host.Security.Rootless}} cgroups={{.Host.CgroupsVersion}} manager={{.Host.CgroupManager}} network={{.Host.NetworkBackend}}'
   podman system connection list
   ```

2. Preview the generated command:

   ```bash
   ./claudecodex --dry-run run
   ```

   Confirm one `/workspace` bind, one `/home/agent` volume, no host-home source, no socket/device mount, no privileged flag, no published port, and `--userns=keep-id:uid=1000,gid=1000`.

3. Inspect a running diagnostic container:

   ```bash
   podman inspect CONTAINER \
     | jq '.[0] | {mounts: .Mounts, ports: .NetworkSettings.Ports, readOnly: .HostConfig.ReadonlyRootfs, pids: .HostConfig.PidsLimit, memory: .HostConfig.Memory, cpus: .HostConfig.NanoCpus, capDrop: .HostConfig.CapDrop, security: .HostConfig.SecurityOpt}'
   podman exec CONTAINER id
   podman exec CONTAINER grep '^CapEff:' /proc/self/status
   ```

   `CapEff` must be `0000000000000000`.

4. Confirm image identity and numeric user:

   ```bash
   podman image inspect \
     --format 'id={{.Id}} user={{.Config.User}} digest={{.Digest}}' \
     localhost/claudecodex-podman:0.1.0
   ```

5. Inspect state independently:

   ```bash
   podman volume inspect claudecodex-podman-state
   ./claudecodex config-diff
   ```

The workspace uses `:Z` for private SELinux relabeling when SELinux is enabled. Relabeling changes the checkout's host SELinux label; review that effect before using the harness on a shared-labeled path. `:U` applies ownership adjustment only to the Podman-owned state volume, never to the checkout.

## Limits and account risk

This combines a reviewed loopback service with a private writable project mount; it is not the hostile-workload profile. Rootless containers share the host kernel. Kernel-hostile, multi-tenant, or high-value-secret workloads require a VM or microVM.

Outbound networking is required for OAuth and Codex traffic. An approved command can therefore transmit mounted project data. The harness limits host filesystem and credential exposure but is not an outbound data-loss-prevention firewall.

`claude-code-proxy` is an **unofficial subscription client**. Its upstream project warns that provider terms, account access, and enforcement remain under the provider's control. Use only with your own ChatGPT Plus/Pro subscription for personal local work; do not expose the proxy publicly or resell access.

This harness requires no Docker Desktop, host-home mount, API key, native Codex CLI, cloud-managed enterprise feature, or browser-profile artifact.
