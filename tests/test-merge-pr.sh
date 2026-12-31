#!/usr/bin/env bash
source tests/binding-fixture.sh || exit 1
merge() { bash skills/cycle-review/merge-pr.sh; }
actions="$TMPDIR/actions"
command_line="pr merge 17 --repo example/project --squash --delete-branch --match-head-commit $HEAD_SHA"
expect NO_RECORD merge
expect OK binding write
# Only owner-controlled records can authorize a merge, even with matching fields.
for mode in 620 602; do
  chmod "$mode" "$record"
  expect 'ERROR writable record' merge
  [[ ! -e $actions ]]
  expect OK binding invalidate
  [[ ! -e $record ]]
  expect OK binding write
done
LIVE_HEAD="$BASE_SHA" expect DRIFTED merge
expect OK binding write
HELP_TEXT='--match-head-commit-unsafe' expect GH_TOO_OLD merge
HELP_RC=1 expect 'ERROR capability probe failed' merge
VIEW_RC=1 expect 'ERROR PR lookup failed' merge
[[ ! -e $actions ]]
MERGE_RC=1 expect 'ERROR merge failed' merge
[[ $(cat "$actions") == "$command_line" && -f $record ]]
: > "$actions"
RESULT='{"state":"OPEN","mergeCommit":null}' expect 'ERROR merge unconfirmed' merge
[[ $(cat "$actions") == "$command_line" ]]
: > "$actions"
expect OK binding write
export RESULT='{"state":"MERGED","mergeCommit":{"oid":"4444444444444444444444444444444444444444"}}'
expect 'MERGED 4444444444444444444444444444444444444444' merge
[[ $(cat "$actions") == "$command_line"$'\ncheckout main\npull' && ! -e $record ]]
expect NO_RECORD merge
: > "$actions"
expect OK binding write
GIT_RC=1 expect 'ERROR merged 4444444444444444444444444444444444444444 but local update failed' merge
[[ $(cat "$actions") == "$command_line"$'\ncheckout main' && ! -e $record ]]
echo 'PASS: guarded merge, failure paths and cleanup'
