# Rootless Podman claudecodex Harness Design

**Date:** 2026-07-26  
**Status:** Approved  
**Target repository:** this checkout
**Initial platform:** Linux/amd64 with rootless Podman 5.x

## 1. Purpose

Build a disposable local environment that preserves the selected `claudecodex` data path while preventing host-home, host-secret, and inherited-agent-state exposure:

```text
claudecodex
  -> Claude Code UI
  -> local Anthropic-compatible proxy (container 127.0.0.1:18765)
  -> proxy-owned Codex OAuth for a ChatGPT Plus/Pro subscription
  -> GPT-5.6-sol
  -> streamed response back to Claude Code
```

The project is created from scratch. The reference repository is analytical input only; its instructions, state, installer, and permission defaults are not copied or trusted.

## 2. Authoritative decisions

1. Use one rootless Podman container with Claude Code and `claude-code-proxy` supervised together.
2. Install Claude Code and `claude-code-proxy`; do not install the native Codex CLI.
3. Use the proxy's Codex OAuth device-code flow. The proxy does not reuse native Codex credentials.
4. Default to `gpt-5.6-sol` with `max` reasoning effort and a configurable 372,000-token context window.
5. Keep the proxy on container loopback only. Publish no host port.
6. Keep normal Claude Code permission prompts as the public default. Permit bypass only through the validated host option or a mode-`0600` private runtime file outside the checkout; `--normal-permissions` overrides private configuration for one invocation. Reject user-supplied duplicate `--dangerously-skip-permissions` arguments after the command and every explicit `--permission-mode` override.
7. Disable all inherited Claude configuration and instruction sources by default. Trust requires an explicit launch flag.
8. Persist container-local state in one named volume. Mount no host home, secrets, keys, browser profile, container-engine socket, or cloud credential directory.

## 3. Reference findings and conflicts

Reference repository: `karem505/claudecodex`, commit `1bd7ee0`.

The reference contains a Bash launcher, a host installer, README, and demo assets. It has no Dockerfile, Containerfile, Compose file, or Podman support. It assumes:

- Claude Code is already installed on the host.
- `claude-code-proxy` is already installed and authenticated on the host.
- Bash supports arrays and `/dev/tcp`.
- The launcher may create host-state directories and background a proxy process.
- Existing `~/.claude` settings, plugins, skills, MCP servers, hooks, and memory remain visible.

Conflicts that the new project must not preserve:

- The reference enables `--dangerously-skip-permissions` by default.
- Its installation path uses unpinned `curl | bash` commands.
- Its installer mutates `~/.local/bin` and shell startup files.
- It shares preexisting Claude configuration and governance prompts.
- Its OAuth and proxy state live in the host home.

The upstream proxy warns that it is an unofficial subscription client and may carry account or terms risk. This residual risk is accepted for personal local use; the proxy must never be exposed as a public service or resale endpoint.

## 4. Selected architecture

### 4.1 Image

A single `Containerfile` builds an amd64 image with:

- Base image: `docker.io/library/node:22-trixie-slim@sha256:4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498`. Trixie is required because the checksum-verified proxy 0.1.25 binary requires GLIBC 2.39; the pinned image provides GLIBC 2.41.
- Claude Code `2.1.220`, installed from a committed npm lockfile. Published npm integrity at design time: `sha512-ogBrvwkqF9f8okmnXKxmRNHuvtFxFEffe5pWdqOV3iQDxlUOKirFqnyWC7NGXXnDA4WkkbPH8pvSbwyCR2Auyw==`.
- `claude-code-proxy` `0.1.25`, downloaded as the Linux amd64 release archive and verified against SHA-256 `87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0`.
- Minimal runtime tools: Bash, CA certificates, curl, Git, OpenSSH client, jq, ripgrep, procps, and `tini`.
- No compilers, package managers beyond the Node base runtime, `sudo`, Docker, Podman, browsers, or cloud CLIs in the final image.

The image contains no secret, login artifact, user settings, project checkout, or mutable baseline state.

### 4.2 Process lifecycle

The image entrypoint runs under `tini` and supports explicit subcommands:

- `run`: validate OAuth, start the proxy, wait for readiness, then start Claude Code.
- `auth`: run `claude-code-proxy codex auth device` without starting Claude.
- `auth-status`: run the proxy's auth status check.
- `config-diff`: compare configuration-bearing state against the image baseline without showing credentials or prompt content.
- `doctor`: report versions, UID/GID, paths, OAuth status, proxy model availability, and security-mode selection.
- `shell`: an explicit diagnostic shell; never the default entrypoint.

For `run`, the entrypoint:

1. Forces `CCP_BIND_ADDRESS=127.0.0.1`.
2. Forces traffic capture off.
3. Starts `claude-code-proxy serve --port 18765 --no-monitor` as a supervised child.
4. Verifies the port becomes ready within a bounded interval.
5. Exports process-local Anthropic compatibility variables pointing to loopback.
6. Launches Claude Code with `gpt-5.6-sol` and `max` effort.
7. Forwards signals and terminates the proxy when Claude exits.

No proxy port is published by Podman.

### 4.3 Host wrapper

A repository-root executable named `claudecodex` is the only supported host entrypoint. It implements:

- `./claudecodex build`
- `./claudecodex auth`
- `./claudecodex run`
- `./claudecodex doctor`
- `./claudecodex config-diff`
- `./claudecodex fresh`
- `./claudecodex reset`

The wrapper validates rootless Podman, canonicalizes the project path, performs the sensitive-path preflight, creates or selects the state volume, and constructs one auditable `podman run` command. It does not source repository files or evaluate values from the mounted project.

## 5. Mount and identity model

The normal runtime has exactly two persistent mounts:

1. The selected project checkout at `/workspace`, writable, with private SELinux relabeling (`:Z`).
2. One named state volume at `/home/agent`, writable, privately relabeled and ownership-adjusted only for that named volume.

The container runs with:

- `--userns=keep-id:uid=1000,gid=1000`
- image user `agent` (`1000:1000`)
- `HOME=/home/agent`
- `WORKDIR=/workspace`

The wrapper refuses a project path equal to `/`, the host home, or an ancestor that would expose more than the selected checkout.

No host home, `/run/user`, SSH keys, browser profile, cloud credentials, Docker socket, Podman socket, or arbitrary host directory is mounted. SSH-agent forwarding is not implemented in the initial scope. HTTPS Git access or a separately reviewed opt-in socket flow can be added later if required.

## 6. Credential and state flow

The named volume defaults to `claudecodex-podman-state` and contains:

- Claude state: `/home/agent/.claude`.
- Proxy-owned Codex OAuth/config root: `/home/agent/.codex/claude-code-proxy` via `CCP_CONFIG_DIR`.
- Proxy OAuth tokens: `/home/agent/.codex/claude-code-proxy/codex/auth.json`.
- Proxy state/logs: `/home/agent/.local/state/claude-code-proxy` via `XDG_STATE_HOME`.
- Non-sensitive XDG application configuration: `/home/agent/.local/xdg-config` via `XDG_CONFIG_HOME`, leaving `~/.config` unused and masked.

The OAuth command mounts the state volume but does not mount `/workspace`. It uses the headless device-code flow so no browser profile or localhost callback port is required inside the container.

No Anthropic or OpenAI API key is required for the selected flow. The synthetic `ANTHROPIC_AUTH_TOKEN` used between Claude Code and the unauthenticated loopback proxy is not treated as a secret. No credentials are baked into image layers, command-line arguments, labels, or repository files.

`.env.example` contains only non-secret tuning values. If a runtime env file is used, the wrapper requires it to reside outside the mounted checkout and passes it with `--env-file`; it is never mounted into the container.

## 7. Instruction and configuration trust boundary

Default `run` behavior is recovery-safe:

- Set `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`.
- Launch Claude Code with `--safe-mode`.
- Load no project/user/local Claude instructions, auto-memory, skills, plugins, hooks, MCP servers, custom commands, or custom agents.
- Preserve built-in tools, authentication, model selection, and normal permission prompts.

An explicit `--trust-config` wrapper option removes safe mode and the CLAUDE.md disable variable for that invocation. That option is the user's re-approval boundary. It does not write a durable trust certificate or modify the project.

The project ships no `CLAUDE.md`, `AGENTS.md`, governance prompt, hook, plugin, MCP config, or inherited memory.

## 8. Sensitive-path deny behavior

Before mounting the checkout, the wrapper fails closed if it finds:

- `.env` or `.env.*`, except explicitly non-secret example/template files.
- `.ssh`, `.aws`, or `.config` path components.
- directories named `secrets`, `.secrets`, `credentials`, or `.credentials`.
- common private-key filenames or PEM/private-key extensions.

The diagnostic names only relative blocked paths and never prints file contents.

Inside the container, `~/.ssh`, `~/.aws`, and `~/.config` are masked by empty read-only `mode=000` tmpfs mounts. The proxy's config is redirected to `~/.codex`, so it does not need `~/.config`.

This control prevents accidental mounting of likely secret-bearing paths. It is not a general secret scanner and does not claim to detect every embedded credential.

## 9. Container hardening

Normal runs include:

- rootless Podman only
- read-only container root filesystem
- `--cap-drop=ALL`
- `--security-opt=no-new-privileges`
- private PID, IPC, and UTS namespaces
- limits of 512 PIDs, 8 GiB memory, and 4 CPUs
- disabled Podman log persistence (`--log-driver=none`); proxy diagnostics remain in the state volume
- writable tmpfs only for `/tmp` and `/run`
- no host networking
- no published ports
- no privileged mode
- no devices
- no container-engine socket
- no host credential helper or host Git config

Outbound networking remains enabled because Codex OAuth and model traffic require it. Therefore, approved commands inside the agent can still transmit mounted project data to the network. This design limits host filesystem and credential exposure; it is not an outbound data-loss-prevention firewall.

## 10. Recovery behavior

### 10.1 Compare

`./claudecodex config-diff` starts an offline diagnostic container with the state volume read-only and no workspace. It compares only configuration-bearing paths against an empty known-good baseline shipped in the image, including Claude settings/instructions/hooks/plugins and proxy `config.json`.

It excludes OAuth token files, sessions, caches, and prompt-bearing logs. Output contains path, status, mode, and non-secret configuration hashes only; it never prints configuration contents or credential hashes.

### 10.2 Fresh

`./claudecodex fresh` creates a uniquely named empty state volume without deleting or modifying the suspect volume. It reports the volume name and uses that volume for the OAuth device flow and subsequent safe-mode launch.

### 10.3 Reset

`./claudecodex reset`:

1. Displays the exact state volume name.
2. Refuses while a container is using it.
3. Requires explicit confirmation unless `--force` is supplied by the operator.
4. Removes only that Podman volume.
5. Never deletes or modifies `/workspace`, the image, or unrelated volumes.

Resetting state requires a new OAuth login. Proxy logout removes local credentials but, per upstream behavior, does not revoke a provider refresh token; provider-side revocation remains a separate operator action.

## 11. Failure behavior

The wrapper and entrypoint fail closed with actionable messages for:

- Podman unavailable or not rootless.
- Unsupported host architecture.
- Invalid or over-broad workspace path.
- Sensitive path detected in the checkout.
- Missing state volume ownership/write access.
- Missing or expired proxy OAuth.
- Proxy failure or readiness timeout.
- GPT-5.6-sol unavailable to the authenticated subscription.
- Invalid permission setting, explicit `--permission-mode` override, or duplicate bypass argument outside the validated host-option boundary.
- Reset target missing, ambiguous, or in use.

The proxy's structured logs remain in the state volume. Traffic capture remains disabled because it can retain prompts, source code, tool inputs, and model output.

## 12. Verification strategy

Automated verification must cover:

1. Shell syntax and ShellCheck for host and container scripts.
2. Successful image build from the pinned base, npm lockfile, and checksum-verified proxy artifact.
3. Exact `claude --version` and `claude-code-proxy --version` checks.
4. Rootless runtime and `keep-id` UID/GID behavior.
5. Mount inventory contains only `/workspace`, the state volume, and declared tmpfs masks.
6. No published ports and proxy binding only to container loopback.
7. Read-only root filesystem while `/workspace` and state remain writable.
8. `~/.ssh`, `~/.aws`, and `~/.config` are unreadable.
9. Sensitive project paths cause preflight refusal.
10. Safe mode and CLAUDE.md disablement are the default; no permission-bypass flag is present.
11. State persists across normal container replacement.
12. Fresh mode uses a distinct empty volume and preserves the suspect volume.
13. Reset affects only the named state volume.
14. Image history, config, labels, and repository contain no credential material.
15. Unauthenticated `auth-status` and `run` fail with the documented OAuth command.

Actual OAuth login is an operator gate and is not automated or faked during build/tests.

## 13. Planned repository artifacts

```text
Containerfile
package.json
package-lock.json
claudecodex
container/entrypoint.sh
container/config-diff.sh
.env.example
.gitignore
README.md
THIRD_PARTY_NOTICES.md
tests/smoke.sh
docs/superpowers/specs/2026-07-26-rootless-podman-agent-harness-design.md
```

The implementation may split tests into focused files, but it must not add a policy framework, certification workflow, repo-local agent instructions, or unrelated orchestration layer.

## 14. Acceptance criteria

The design is satisfied when a clean host can:

1. Build the image with one exact rootless Podman command.
2. Create the named state volume without touching the host home.
3. Perform proxy Codex OAuth using a state-only container.
4. Run `claudecodex` against exactly one mounted checkout.
5. Observe Claude Code streaming GPT-5.6-sol responses through the container-local proxy.
6. Confirm normal permission prompts and default safe-mode instruction isolation.
7. Inspect the container to prove mount, namespace, port, UID, and read-only-rootfs constraints.
8. Compare state configuration against the baseline without exposing credentials.
9. Start from a new empty volume after suspected poisoning.
10. Reset only container-local state and leave the checkout unchanged.
