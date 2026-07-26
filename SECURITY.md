# Security Policy

## Supported versions

Security fixes target the latest release and the current `main` branch. Older revisions may not receive backports.

## Reporting a vulnerability

Use GitHub private vulnerability reporting for this repository. Do not open a public issue containing exploit details, sensitive project data, or account information. If private reporting is unavailable, open a minimal issue asking the maintainer to enable a private channel; include no vulnerability details.

Never include OAuth credentials, access or refresh tokens, exported Podman volumes, runtime environment files, proxy traffic, prompts, source code from private projects, or logs containing any of those items.

Vulnerabilities in Claude Code, `claude-code-proxy`, Podman, Node.js, or provider services should also be reported to the relevant upstream project through its security process.

## Security boundary

The public default retains normal permission prompts. Permission bypass is an explicit local opt-in and allows the agent to modify the writable checkout and state volume or transmit mounted project data over the required outbound network path without per-command approval.

Rootless Podman limits access to unmounted host paths; it is not a VM boundary. This project is unsuitable for kernel-hostile, multi-tenant, or high-value-secret workloads. Do not mount the host home, credential stores, browser profiles, private keys, devices, or a container-engine socket.

## Credential incident response

If proxy OAuth state may be exposed, stop using the affected state volume, revoke provider access through the provider account, and create a fresh harness state volume. Proxy logout alone may remove the local credential without revoking a provider refresh token. Never attach suspect state to a bug report.
