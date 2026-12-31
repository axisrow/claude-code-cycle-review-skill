#!/usr/bin/env bash
# post-status.sh — create one GitHub commit status for the merge gate.
# The caller decides when to post and supplies the commit. This script neither
# reads the review-binding record nor decides whether a review passed.
#
# Run via Bash with dangerouslyDisableSandbox: true (gh api needs TLS to api.github.com).
#
#   REPO_NWO=acme/widgets SHA="$ROUND_HEAD_SHA" STATE=pending \
#     bash <path-to-skill-dir>/post-status.sh
#
#   REPO_NWO     required — owner/repo.
#   SHA          required — target commit SHA (7–40 hex digits).
#   STATE        required — pending, success, failure or error.
#   DESCRIPTION  optional — UI text, limited to the first 140 characters.
#   CONTEXT      optional — status name, defaults to cycle-review/verified.
#
# Output (one line, always exit 0 — the caller must read stdout):
#   POSTED <state> <sha7>   GitHub confirmed the requested status.
#   ERROR <reason>          Invalid input or unconfirmed POST. The caller must STOP.

set -uo pipefail

error() {
  echo "ERROR $1"
  exit 0
}

# Keep fatal Bash parameter expansion inside a subshell to preserve the output contract.
(
  : "${REPO_NWO:?set REPO_NWO}"
  : "${SHA:?set SHA}"
  : "${STATE:?set STATE}"
) 2>/dev/null || error "set REPO_NWO, SHA and STATE"

# An exported BASHOPTS can make case patterns accept uppercase states.
shopt -u nocasematch
case "$STATE" in
  pending|success|failure|error) ;;
  *) error "invalid STATE" ;;
esac
[[ "$REPO_NWO" =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ && "${REPO_NWO#*/}" != . && "${REPO_NWO#*/}" != .. ]] ||
  error "invalid REPO_NWO"
[[ "$SHA" =~ ^[a-fA-F0-9]{7,40}$ ]] || error "invalid SHA"
CONTEXT="${CONTEXT:-cycle-review/verified}"
# jq counts Unicode code points even under LC_ALL=C. Preserve trailing newlines
# through command substitution by appending and then removing a sentinel.
DESCRIPTION=$(jq -jn --arg text "${DESCRIPTION:-}" '$text[:140] + "."') ||
  error "could not prepare DESCRIPTION"
DESCRIPTION=${DESCRIPTION%.}
FAIL_MAX=3

# Only retry an empty response. A JSON error envelope is a real response,
# even when gh exits zero. Repeating a confirmed POST would create another status.
i=0
while [ "$i" -lt "$FAIL_MAX" ]; do
  RAW=$(gh api -X POST "repos/$REPO_NWO/statuses/$SHA" \
    -f state="$STATE" -f context="$CONTEXT" -f description="$DESCRIPTION" 2>/dev/null)
  rc=$?
  [ -n "$RAW" ] && break
  i=$(( i + 1 ))
  [ "$i" -lt "$FAIL_MAX" ] && sleep 5
done

[ -n "$RAW" ] || error "gh api empty output (check auth / network)"
[ "$rc" -eq 0 ] || error "gh api failed to post status"
jq -es --arg state "$STATE" --arg context "$CONTEXT" '
  length == 1 and (.[0] | (.id | type == "number") and .id > 0
    and .state == $state and .context == $context)
' <<<"$RAW" >/dev/null 2>&1 || error "API did not confirm status (check permissions / response)"

echo "POSTED $STATE ${SHA:0:7}"
exit 0
