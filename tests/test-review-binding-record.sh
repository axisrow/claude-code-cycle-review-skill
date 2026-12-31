#!/usr/bin/env bash
source tests/binding-fixture.sh || exit 1

expect NO_RECORD binding verify
expect OK binding write
[[ $(ls -ld "$record" | cut -c1-10) == -rw------- ]]
jq -e 'length == 4 and .author == "alice" and .reviewed_head_sha == env.HEAD_SHA and
  .reviewed_base_ref == "main" and .reviewed_base_sha == env.BASE_SHA' "$record" >/dev/null
expect OK binding verify
VIEW_RC=1 expect 'ERROR PR lookup failed' binding verify
expect OK binding invalidate
[[ ! -e $record ]]
expect OK binding invalidate
for field in LIVE_AUTHOR LIVE_REF LIVE_BASE LIVE_HEAD; do
  expect OK binding write
  export "$field=3333333333333333333333333333333333333333"
  expect DRIFTED binding verify
  expect NO_RECORD binding verify
  expect DRIFTED binding write
  [[ ! -e $record ]]
  unset "$field"
done
AUTHOR='' expect 'ERROR invalid snapshot' binding write
PR=../1 expect 'ERROR invalid PR' binding invalidate
REPO=../bad expect 'ERROR invalid repository' binding write
echo '{}' > "$record"
expect 'ERROR invalid record' binding verify
expect OK binding invalidate
ln -s "$TMPDIR/target" "$record"
expect 'ERROR unsafe record' binding write
[[ ! -e $TMPDIR/target ]]
unlink "$record"
mkdir "$record.lock"
expect 'ERROR record locked or inaccessible' binding write
rmdir "$record.lock"
chmod o+w "${record%/*}"
expect 'ERROR writable state directory' binding verify

# Both edit paths must revoke authorization.
for step in 9 10; do
  sed -n "/^### $step\./,/^### $((step+1))\./p" skills/cycle-review/SKILL.md |
    grep 'CMD=invalidate .*review-binding-record.sh' >/dev/null
done
echo 'PASS: binding lifecycle and four-field drift'
