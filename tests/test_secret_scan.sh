#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/assert.sh
source "$ROOT/tests/assert.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

python3 "$ROOT/tests/scan_secrets.py" --working-tree
python3 "$ROOT/tests/scan_secrets.py" --history

mkdir -p "$TMP/fixture"
printf 'token=ghp_%036d\n' 0 >"$TMP/fixture/example.txt"
if python3 "$ROOT/tests/scan_secrets.py" --path "$TMP/fixture" >"$TMP/out" 2>"$TMP/err"; then
  fail 'secret scanner accepted a synthetic token fixture'
fi
scan_error=$(<"$TMP/err")
assert_contains "$scan_error" 'github-token'
assert_not_contains "$scan_error" 'ghp_'

mkdir -p "$TMP/symlink-fixture"
printf 'token=ghp_%036d\n' 0 >"$TMP/outside-secret"
ln -s "$TMP/outside-secret" "$TMP/symlink-fixture/external"
if ! python3 "$ROOT/tests/scan_secrets.py" --path "$TMP/symlink-fixture" >"$TMP/out" 2>"$TMP/err"; then
  fail 'secret scanner followed a symlink outside the scan root'
fi
printf 'PASS: local secret scan\n'
