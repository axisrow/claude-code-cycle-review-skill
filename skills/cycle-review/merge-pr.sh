#!/usr/bin/env bash
# PR=123 bash merge-pr.sh — explicit user request after green CI only.
# Does not decide consent or CI readiness. Read stdout (exit 0): MERGED <squash SHA>,
# DRIFTED, NO_RECORD, GH_TOO_OLD or ERROR <reason>. Never retry blindly on error.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/review-binding-record.sh" ||
  { echo 'ERROR missing binding helper'; exit 0; }

open_record
verify
help=$(gh pr merge --help) || finish 'ERROR capability probe failed'
grep -Eq '(^|[[:space:]])--match-head-commit([[:space:]=]|$)' <<<"$help" || finish GH_TOO_OLD
gh pr merge "$PR" --repo "$repo" --squash --delete-branch --match-head-commit "$VERIFIED_HEAD" >&2 ||
  finish 'ERROR merge failed'

# A successful CLI exit can mean queued. Consume the authorization and check
# GitHub before reporting success or updating the local checkout.
invalidate
merged=$(gh pr view "$PR" --repo "$repo" --json state,mergeCommit |
  jq -ers 'select(length == 1) | .[0] | select(.state == "MERGED") |
    .mergeCommit.oid | select(type == "string" and test("^[0-9a-f]{40}\\z"))') ||
  finish 'ERROR merge unconfirmed'
git checkout main >&2 && git pull >&2 || finish "ERROR merged $merged but local update failed"
finish "MERGED $merged"
