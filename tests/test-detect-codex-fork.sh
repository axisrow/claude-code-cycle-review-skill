#!/usr/bin/env bash
set -euo pipefail

skill="$(cd "$(dirname "$0")/../skills/cycle-review" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

check() {
  local result
  result=$(COMPANION="$1" bash "$skill/detect-codex-fork.sh")
  if [[ "$result" == *$'\n'* ]] || ! jq -es --argjson fork "$2" --arg version "$3" \
      '. == [{is_fork: $fork, version: $version}]' <<<"$result" >/dev/null; then
    echo "FAIL: $1 expected $2 / $3, got $result" >&2
    exit 1
  fi
}

# A dev symlink can hide the fork name from the resolver.
root="$tmp/dev checkout/plugins/codex"
mkdir -p "$root/scripts" "$root/.claude-plugin"
touch "$root/scripts/codex-companion.mjs"
ln -s "$root" "$tmp/dev link"
echo '{"version":"1.0.6-fork.7"}' > "$root/.claude-plugin/plugin.json"
resolved=$(CODEX_COMPANION_PATH="$tmp/dev link/scripts/codex-companion.mjs" bash "$skill/resolve-companion.sh")
check "$resolved" true 1.0.6-fork.7

root="$tmp/codex-fork/1.0.6"
path="$root/scripts/codex-companion.mjs"
mkdir -p "$root/scripts" "$root/.claude-plugin"
touch "$path"
check "$path" true ""
echo '{' > "$root/.claude-plugin/plugin.json"
check "$path" true ""
# An upstream version overrides even a fork-looking cache path.
echo '{"version":"1.0.6"}' > "$root/.claude-plugin/plugin.json"
check "$path" false 1.0.6
check "$tmp/codex/scripts/codex-companion.mjs" false ""
check "" false ""
echo 'PASS: detect-codex-fork.sh'
