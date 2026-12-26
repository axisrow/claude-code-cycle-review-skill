#!/usr/bin/env bash
# Resolve ownership for one PR without checking out code or starting a review.
# PR=123 ACTIVE_MODE=local bash <path-to-skill-dir>/resolve-ownership.sh
# Run with dangerouslyDisableSandbox: true for gh. ACTIVE_MODE is local or cloud.
# One JSON line (own_pr, me, pr_author, effective_mode). Lookup failures
# return status 0 with an empty login, own_pr=false and effective_mode=cloud.
set -uo pipefail
: "${PR:?set PR}" "${ACTIVE_MODE:?set ACTIVE_MODE}"

me=$(gh api user --jq .login) || me=''
author=$(gh pr view "$PR" --json author -q .author.login) || author=''

own=false
mode=cloud
if [[ -n "$me" && -n "$author" && "$me" == "$author" ]]; then
  own=true
  if [[ "$ACTIVE_MODE" == local ]]; then mode=local; fi
fi

jq -cn --argjson own "$own" --arg me "$me" --arg author "$author" --arg mode "$mode" \
  '{own_pr:$own, me:$me, pr_author:$author, effective_mode:$mode}'
