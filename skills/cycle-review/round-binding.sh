#!/usr/bin/env bash
# Capture one review round before launching reviewers. Read-only: never ping,
# persist a binding, or authorize a merge. PR=123 MODE=local|cloud bash round-binding.sh
# Read stdout (exit 0): one JSON snapshot with nonce, UTC start and ID floors
# (null locally), or ERROR <reason>. Stop on error; never reuse an old snapshot.
set -uo pipefail

fail() { printf 'ERROR %s\n' "$1"; exit 0; }
[[ ${PR:-} =~ ^[1-9][0-9]*$ ]] || fail 'expected a PR number'
[[ ${MODE:-} == local || ${MODE:-} == cloud ]] || fail 'expected local or cloud mode'

snapshot=$(gh pr view "$PR" --json headRefOid,baseRefName,baseRefOid |
  jq -ces 'select(length == 1) | .[0] |
    select(all(.headRefOid, .baseRefName, .baseRefOid; type == "string" and length > 0)) |
    {round_head_sha:.headRefOid, round_base_ref:.baseRefName, round_base_sha:.baseRefOid}') ||
  fail 'could not resolve PR head/base'

# pipefail rejects partial pagination. Only valid empty arrays mean floor zero.
id_floor() {
  gh api --paginate "repos/$repo/pulls/$PR/$1?per_page=100" |
    jq -es 'select(length > 0 and all(.[]; type == "array")) |
      [ .[][] | .id ] | select(all(.[]; type == "number" and . > 0 and . == floor)) |
      max // 0'
}

reviews=null
inline=null
if [[ $MODE == cloud ]]; then
  repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) || fail 'repository lookup failed'
  [[ -n $repo ]] || fail 'missing repository'
  reviews=$(id_floor reviews) || fail 'review floor unavailable'
  inline=$(id_floor comments) || fail 'inline floor unavailable'
fi

if command -v uuidgen >/dev/null; then
  nonce=$(uuidgen | tr 'A-Z' 'a-z') || fail 'uuidgen failed'
else
  # Minimal Linux installations may lack uuidgen.
  read -r nonce < /proc/sys/kernel/random/uuid || fail 'UUID unavailable'
fi
[[ -n $nonce ]] || fail 'missing nonce'
start=$(date -u +%Y-%m-%dT%H:%M:%SZ) || fail 'UTC clock unavailable'
[[ -n $start ]] || fail 'missing timestamp'

jq -c --arg nonce "$nonce" --arg start "$start" --argjson reviews "$reviews" --argjson inline "$inline" \
  '. + {round_nonce:$nonce, round_start_ts:$start, review_id_floor:$reviews, inline_id_floor:$inline}' \
  <<<"$snapshot" || fail 'could not encode round'
