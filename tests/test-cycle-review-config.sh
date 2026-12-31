#!/usr/bin/env bash
set -euo pipefail

script=${1:-skills/cycle-review/cycle-review-config.sh}
HOME=$(mktemp -d)
export HOME
trap 'rm -rf "$HOME"' EXIT
unset REVIEWERS MODE CODEX_MODEL CODEX_EFFORT
file=$HOME/.claude/cycle-review/config.json

expect() {
  local expected=$1 actual
  shift
  actual=$(env "$@" bash "$script")
  if [[ "$actual" != "$expected" ]]; then
    echo "FAIL $* expected $expected, got $actual" >&2
    exit 1
  fi
}

# Compare the helper with the four original step 0 queries on the same fixture.
check_read() {
  local actual query expected value
  actual=$(CMD=read bash "$script")
  for query in '.reviewers[]' '.mode // "cloud"' '.codex_model // empty' '.codex_effort // empty'; do
    expected=$(jq -r "$query" "$file")
    value=$(jq -r "${query%% //*}" <<<"$actual")
    if [[ "$value" != "$expected" ]]; then
      echo "FAIL read differs from jq for $query" >&2
      exit 1
    fi
  done
}

expect NEEDS_ONBOARDING CMD=check
expect '{"error":"invalid config"}' CMD=read
expect OK CMD=write REVIEWERS='["@claude","@codex"]' MODE=cloud
jq -e '. == {reviewers:["@claude","@codex"],mode:"cloud",version:3}' "$file" >/dev/null
expect '{"reviewers":["@claude","@codex"],"mode":"cloud","codex_model":"","codex_effort":""}' CMD=read

for invalid in '' '{' '{}' '{"reviewers":[]}' '{"reviewers":"@codex"}' '{} {"reviewers":["@codex"]}'; do
  printf '%s\n' "$invalid" > "$file"
  expect NEEDS_ONBOARDING CMD=check
  expect '{"error":"invalid config"}' CMD=read
done

for invalid in \
  '{"reviewers":["@other"]}' \
  '{"reviewers":["@codex"],"mode":"other"}' \
  '{"reviewers":["@codex"],"mode":""}' \
  '{"reviewers":["@codex"],"codex_model":42}' \
  '{"reviewers":["@codex"],"codex_effort":false}'; do
  printf '%s\n' "$invalid" > "$file"
  expect NEEDS_ONBOARDING CMD=check
  expect '{"error":"invalid config"}' CMD=read
done

printf '%s\n' '{"version":1,"reviewers":["@claude"]}' > "$file"
expect CONFIGURED CMD=check
check_read
expect '{"reviewers":["@claude"],"mode":"cloud","codex_model":"","codex_effort":""}' CMD=read
printf '%s\n' '{"version":2,"reviewers":["@codex"],"mode":"local"}' > "$file"
expect CONFIGURED CMD=check
check_read
expect '{"reviewers":["@codex"],"mode":"local","codex_model":"","codex_effort":""}' CMD=read

# Each dev setting is optional. Reconfiguring must also remove stale settings.
expect OK CMD=write REVIEWERS='["@codex"]' MODE=local CODEX_MODEL=sol
jq -e '.codex_model == "sol" and (has("codex_effort") | not)' "$file" >/dev/null
check_read
expect OK CMD=write REVIEWERS='["@codex"]' MODE=local CODEX_EFFORT=high
jq -e '.codex_effort == "high" and (has("codex_model") | not)' "$file" >/dev/null
check_read

expect OK CMD=write REVIEWERS='["@codex"]' MODE=local CODEX_MODEL=sol CODEX_EFFORT=xhigh
expect CONFIGURED CMD=check
check_read
full='{"reviewers":["@codex"],"mode":"local","codex_model":"sol","codex_effort":"xhigh"}'
expect "$full" CMD=read
jq -e --argjson full "$full" '. == ($full + {version:3})' "$file" >/dev/null

for reviewers in '' '[' '[]' '["@other"]' '["@claude"] []'; do
  expect 'ERROR invalid reviewers' CMD=write REVIEWERS="$reviewers" MODE=local
done
expect 'ERROR invalid mode' CMD=write REVIEWERS='["@codex"]' MODE=other
expect "$full" CMD=read
mkdir "$HOME/blocked"
touch "$HOME/blocked/.claude"
expect 'ERROR cannot create config directory' HOME="$HOME/blocked" CMD=write REVIEWERS='["@codex"]' MODE=local
echo 'PASS cycle-review-config'
