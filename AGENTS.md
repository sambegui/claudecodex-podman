# AGENTS.md

## Project overview

Rootless Podman harness that runs Claude Code against `claude-code-proxy`
inside a digest/checksum-pinned image. The host wrapper `claudecodex` builds
the image, manages a named state volume, and mounts exactly one checkout at
`/workspace`; the proxy listens only on container loopback `127.0.0.1:18765`.
Tests are Bash contract tests plus a secret scanner and a bounded
rootless-Podman smoke test in CI.

## Commands

```bash
./claudecodex build            # build pinned image (podman build --pull=always --tag localhost/claudecodex-podman:0.1.0 .)
./claudecodex auth             # proxy-owned Codex OAuth device flow (no checkout mount)
./claudecodex auth-status
./claudecodex run              # launch Claude Code in the current checkout
./claudecodex --dry-run run    # print the exact podman command
./claudecodex config-diff      # compare configuration-bearing state offline (exit 2 = drift)
./claudecodex fresh            # new empty state volume + OAuth
./claudecodex reset            # delete the selected state volume (requires new OAuth)
```

Lint and tests (from `.github/workflows/ci.yml`):

```bash
bash -n claudecodex container/*.sh tests/*.sh
shellcheck -x claudecodex container/*.sh tests/*.sh
for test in tests/test_*.sh; do bash "$test"; done
python3 tests/scan_secrets.py --working-tree
python3 tests/scan_secrets.py --history
npm audit --omit=dev --audit-level=high
```

The CI rootless job additionally builds the image and runs `bash tests/smoke.sh`
with rootless Podman. Local contract tests require bash, python3, `jq`, and git.

## Project structure

- `claudecodex` — host wrapper: preflight, runtime env validation, podman invocation, state/config-diff/fresh/reset commands.
- `Containerfile`, `.containerignore`, `package.json`/`package-lock.json` — pinned image definition (Claude Code pinned to 2.1.220; proxy 0.1.25).
- `container/entrypoint.sh`, `container/config-diff.sh` — in-container entrypoint and config comparison.
- `tests/` — `test_*.sh` contract tests, `smoke.sh`, `scan_secrets.py`.
- `docs/superpowers/{plans,specs}` — design/spec docs.
- `SECURITY.md`, `THIRD_PARTY_NOTICES.md` — reporting and attribution.

## Conventions

- Security posture is part of the contract: rootless Podman only, `--userns=keep-id`, read-only rootfs, `--cap-drop=ALL`, `--security-opt=no-new-privileges`, no host-home/socket/credential mounts, one `/workspace` bind and one named state volume (`claudecodex-podman-state` at `/home/agent`), no published ports.
- Safe mode is the default (`CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`, `--trust-config` opt-in); normal permission prompts are the default (`--dangerously-skip-permissions` is opt-in).
- Image versions/digests are pinned in `Containerfile` and `package.json`; update them together and keep `tests/test_metadata.sh` and `tests/test_containerfile.sh` passing.
- Keep the private runtime env file outside the checkout (`$HOME/.local/share/claudecodex-podman/runtime.env`, mode 0600).

## Guardrails

- Do not weaken or bypass the isolation boundary, add host-home/socket mounts, publish ports, or switch to rootful Podman; diagnose rootless issues instead of using `sudo` as a workaround.
- Never commit OAuth state, runtime env files, tokens, or credential hashes; `config-diff` must keep excluding secrets and printing only relative paths/modes.
- `reset` deletes the selected state volume; non-interactive deletion requires explicit `--state-volume` and `--force` after verifying the name.
- Report security issues through `SECURITY.md`; never attach OAuth state, source, runtime env files, exported volumes, or prompt/traffic logs.
- `claude-code-proxy` is an unofficial subscription client: keep it loopback-only and for personal use, never expose or resell access.
