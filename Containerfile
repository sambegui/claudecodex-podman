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
RUN cd /src \
    && shellcheck -x claudecodex container/*.sh tests/*.sh \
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
