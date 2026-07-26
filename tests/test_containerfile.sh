#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
assert_file "$ROOT/Containerfile"
assert_file "$ROOT/.containerignore"
assert_file "$ROOT/.gitignore"
text=$(<"$ROOT/Containerfile")
assert_contains "$text" 'docker.io/library/node:22-trixie-slim@sha256:4653dc205e772d0200f195ff333fe45157c5aa19385eab098f2af0517f982498'
assert_not_contains "$text" '8607a9064d4a571140998ae9e52a3b3fcf9cff361d04642d5971e6cd76d39e27'
assert_contains "$text" 'CLAUDE_CODE_PROXY_VERSION=0.1.25'
assert_contains "$text" '87d07bd4d993e6ee0f353b3489fb88cff646c44b139fd2af327226bdfe15f4e0'
assert_contains "$text" 'npm ci --omit=dev'
assert_contains "$text" 'shellcheck -x'
assert_contains "$text" 'cd /src'
assert_contains "$text" 'USER 1000:1000'
assert_contains "$text" 'ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/container-entrypoint"]'
assert_not_contains "$text" 'curl | sh'
assert_not_contains "$text" 'ADD https://'
assert_not_contains "$text" 'COPY . .'
ignore=$(<"$ROOT/.containerignore")
assert_contains "$ignore" '.git'
assert_contains "$ignore" '.env*'
assert_contains "$ignore" '**/*.env'
assert_contains "$ignore" '**/*.pem'
assert_contains "$ignore" '**/*.key'
assert_contains "$ignore" '*.log'
assert_contains "$ignore" 'id_ed25519'
assert_contains "$ignore" '.claude'
assert_contains "$ignore" '.codex'
assert_contains "$ignore" '.secrets'
assert_contains "$ignore" 'credentials'
assert_contains "$ignore" 'node_modules'
gitignore=$(<"$ROOT/.gitignore")
assert_contains "$gitignore" '*.env'
assert_contains "$gitignore" '*.pem'
assert_contains "$gitignore" '*.key'
assert_contains "$gitignore" '*.log'
assert_contains "$gitignore" 'id_ed25519'
assert_contains "$gitignore" '.claude/'
assert_contains "$gitignore" '.codex/'
assert_contains "$gitignore" '.secrets/'
assert_contains "$gitignore" 'credentials/'
printf 'PASS: Containerfile contract\n'
