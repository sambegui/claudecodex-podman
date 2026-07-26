# claudecodex on rootless Podman

[![CI](https://github.com/sambegui/claudecodex-podman/actions/workflows/ci.yml/badge.svg)](https://github.com/sambegui/claudecodex-podman/actions/workflows/ci.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE) ![Shell: Bash](https://img.shields.io/badge/shell-bash-0b4f6c?logo=gnubash&logoColor=white) ![Platform: Linux/amd64](https://img.shields.io/badge/platform-Linux%2Famd64-lightgrey?logo=linux&logoColor=black) ![Model: GPT-5.6 Sol](https://img.shields.io/badge/model-GPT--5.6%20Sol-f97316)

- A newly built, digest/checksum-pinned image runs Claude Code and `claude-code-proxy`; it imports no prior agent state or governance instructions.
- `claudecodex` launches the real Claude Code UI, which talks to the proxy only on container loopback `127.0.0.1:18765` and streams GPT-5.6-sol responses back.
- Rootless Podman mounts exactly one selected checkout at `/workspace` plus one named state volume at `/home/agent`; it never mounts the host home, private keys, cloud credentials, browser profile, or container-engine socket.
- Proxy-owned Codex OAuth lives in the named volume, safe mode disables inherited Claude instructions, and normal permission prompts are the public default.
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

Optional Zsh alias:

```zsh
alias claudecodex-podman='/path/to/claudecodex-podman/claudecodex'
```

With that alias installed:

```zsh
cd /path/to/your-project
claudecodex-podman run
```

Without the alias, invoke `/path/to/claudecodex-podman/claudecodex` directly from the project checkout.

Without a private runtime file, the wrapper emits this runtime shape (the process-derived container-name suffix changes per invocation):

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
  --volume /absolute/path/to/your-project:/workspace:Z,rw \
  --env CLAUDECODEX_TRUST_CONFIG=0 \
  --env CLAUDECODEX_SKIP_PERMISSIONS=0 \
  localhost/claudecodex-podman:0.1.0 run
```

No host port is published. The unauthenticated proxy binds only to `127.0.0.1` inside the container and is reachable only by Claude Code in that container.

Print the exact command for the current checkout without launching it:

```bash
claudecodex-podman --dry-run run
```

Pass normal Claude arguments after `--`:

```bash
claudecodex-podman run -- -p "explain this repository"
```

Normal permission prompts are the public default. Enable bypass explicitly for one invocation with:

```bash
claudecodex-podman --dangerously-skip-permissions run
```

The wrapper rejects `--permission-mode` overrides and duplicate bypass flags supplied after the command. Permission behavior is selected only by the validated host option or `CLAUDECODEX_SKIP_PERMISSIONS=0|1`.

To preserve bypass as a personal default without changing the public repository, create a private runtime file outside the checkout. The wrapper automatically loads this exact path when it exists:

```bash
install -d -m 0700 "$HOME/.local/share/claudecodex-podman"
printf 'CLAUDECODEX_SKIP_PERMISSIONS=1\n' \
  >"$HOME/.local/share/claudecodex-podman/runtime.env"
chmod 0600 "$HOME/.local/share/claudecodex-podman/runtime.env"
claudecodex-podman run
```

Force normal prompts for one invocation even when that private file enables bypass:

```bash
claudecodex-podman --normal-permissions run
```

## Non-secret tuning

`.env.example` contains model, effort, context, proxy-port, and default permission-bypass settings. If you use an env file, keep it outside the mounted checkout and restrict its mode:

```bash
install -d -m 0700 "$HOME/.local/share/claudecodex-podman"
cp .env.example "$HOME/.local/share/claudecodex-podman/runtime.env"
chmod 0600 "$HOME/.local/share/claudecodex-podman/runtime.env"
claudecodex-podman \
  --env-file "$HOME/.local/share/claudecodex-podman/runtime.env" \
  run
```

The wrapper requires a readable regular env file owned by the current user, refuses one inside `/workspace`, and rejects group/other permissions.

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
claudecodex-podman --trust-config run
```

That flag is the re-approval boundary; it does not persist a trust certificate or modify the checkout. Safe mode controls configuration loading, not tool approvals. Normal prompts remain the public default; `--normal-permissions` overrides a private bypass setting.

The host preflight refuses `.env` files, private-key patterns, `.ssh`, `.aws`, `.config`, and secret/credential directory names in the selected checkout. `.env.example`, `.env.sample`, and `.env.template` remain allowed.

## Poisoning recovery

Compare configuration-bearing state offline. OAuth, sessions, caches, and logs are excluded, and no file contents or credential hashes are printed:

```bash
claudecodex-podman config-diff
```

Exit status `2` means drift was found and listed by relative path/mode.

Create a distinct empty state volume, perform device OAuth, and launch safely while preserving the suspect volume:

```bash
claudecodex-podman fresh
```

Delete only the selected state volume after confirming its exact name:

```bash
claudecodex-podman reset
```

For noninteractive deletion after independently verifying the name:

```bash
claudecodex-podman \
  --state-volume claudecodex-podman-state \
  --force reset
```

Reset never changes `/workspace`, images, or unrelated volumes. It requires a new OAuth login.

## Podman responsiveness

The wrapper bounds its rootless and architecture preflight probes to 15 seconds so an engine/API lockup fails with a named timeout instead of hanging indefinitely. A known-slow but healthy host can set `CLAUDECODEX_PODMAN_TIMEOUT` to an integer from 1 through 120. Do not work around a timeout with rootful Podman, `sudo`, weaker isolation, or broad cleanup; diagnose the rootless user service and preserve unrelated containers.

## Isolation checklist

1. Confirm the execution boundary:

   ```bash
   podman info --format 'rootless={{.Host.Security.Rootless}} cgroups={{.Host.CgroupsVersion}} manager={{.Host.CgroupManager}} network={{.Host.NetworkBackend}}'
   podman system connection list
   ```

2. Preview the generated command:

   ```bash
   claudecodex-podman --dry-run run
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
   claudecodex-podman config-diff
   ```

The workspace uses `:Z` for private SELinux relabeling when SELinux is enabled. Relabeling changes the checkout's host SELinux label; review that effect before using the harness on a shared-labeled path. `:U` applies ownership adjustment only to the Podman-owned state volume, never to the checkout.

## Limits and account risk

This combines a reviewed loopback service with a private writable project mount; it is not the hostile-workload profile. Rootless containers share the host kernel. Kernel-hostile, multi-tenant, or high-value-secret workloads require a VM or microVM.

Permission bypass is opt-in because Podman does not protect the two writable mounts from the agent. When enabled, commands can modify/delete the checkout, rewrite its Git history, alter the state volume, or use outbound networking without per-command approval. Unmounted host paths remain outside the container boundary.

Outbound networking is required for OAuth and Codex traffic. An approved command can therefore transmit mounted project data. The harness limits host filesystem and credential exposure but is not an outbound data-loss-prevention firewall.

`claude-code-proxy` is an **unofficial subscription client**. Its upstream project warns that provider terms, account access, and enforcement remain under the provider's control. Use only with your own ChatGPT Plus/Pro subscription for personal local work; do not expose the proxy publicly or resell access.

This harness requires no Docker Desktop, host-home mount, API key, native Codex CLI, cloud-managed enterprise feature, or browser-profile artifact.

## Security

Report security issues through the process in [`SECURITY.md`](SECURITY.md). Never attach OAuth state, private source, runtime environment files, exported volumes, or prompt/traffic logs to an issue.

## Acknowledgments

Inspired by [`karem505/claudecodex`](https://github.com/karem505/claudecodex), which is distributed under the MIT License. This is an independent rootless-Podman implementation and is not affiliated with or endorsed by the original project or its maintainer.

The runtime proxy is the separate [`raine/claude-code-proxy`](https://github.com/raine/claude-code-proxy) project. Exact dependency, integrity, license, and trademark notices are recorded in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). This repository's own code is available under the [`MIT License`](LICENSE).
