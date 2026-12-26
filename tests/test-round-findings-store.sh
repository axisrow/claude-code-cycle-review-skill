#!/usr/bin/env bash
set -euo pipefail

script="${1:-skills/cycle-review/round-findings-store.sh}"
export TMPDIR
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
dir="$TMPDIR/cycle-review"
file="$dir/48-round1.json"
unset EXCLUDE_IDS

check() {
  local expected="$1" actual
  shift
  actual=$(env PR=48 "$@" bash "$script")
  [[ "$actual" == "$expected" ]] || {
    echo "FAIL $*: expected $expected, got $actual" >&2
    exit 1
  }
}

check '[]' CMD=read-all
check "OK $file" CMD=write ROUND=1 FINDINGS='[{"id":"old","verdict":"SKIP"}]'
jq -e '.pr == 48 and .round == 1 and (.timestamp | endswith("Z")) and .findings[0].id == "old"' "$file" >/dev/null
a='{"id":1,"path":"a","line":2,"verdict":"SKIP"}'
b='{"id":2,"path":"b","line":2,"verdict":"NICE_TO_HAVE"}'
c='{"id":"c","title":"same","verdict":"SKIP"}'
d='{"title":"same","verdict":"SKIP"}'
check "OK $file" CMD=write ROUND=1 FINDINGS="[$a,$c]"
check 'ERROR invalid findings' CMD=write ROUND=1 FINDINGS='{}'
check "[$a,$c]" CMD=read-all
blocked=$(jq -cn '["FIX","HALLUCINATION","IRRELEVANT","CONFLICTING","ALREADY_FIXED","UNVERIFIED","UNKNOWN",null] | map({verdict:.})')
check "OK $dir/48-round2.json" CMD=write ROUND=2 FINDINGS="${blocked%?},$b,$d,{\"id\":3,\"path\":\"a\",\"line\":2,\"verdict\":\"SKIP\"}]"
check "OK $dir/480-round1.json" CMD=write PR=480 ROUND=1 FINDINGS="[$d]"
# A filename with a second round suffix is not a round record.
printf '%s\n' '{"pr":48,"round":2,"findings":[{"id":"stray","verdict":"SKIP"}]}' > "$dir/48-round1-round2.json"
check "[$a,$c,$b,$d]" CMD=read-all
check 'ERROR invalid directory' CMD=read-all TMPDIR="$file"
check "[$b,$d]" CMD=read-all EXCLUDE_IDS='[1,"c"]'
check "[$c,$b,$d]" CMD=read-all EXCLUDE_IDS='[3]'
check "[$a,$c,$d]" CMD=read-all EXCLUDE_IDS="[$b]"
check 'ERROR invalid store or exclusions' CMD=read-all EXCLUDE_IDS='{}'
check 'ERROR invalid PR' CMD=read-all PR='../48'
check 'ERROR invalid round' CMD=write ROUND='*' FINDINGS='[]'
# Local workflow: persist before triage, replace with verdicts, then subtract
# the step 7 selection at step 9. Read round 2 before round 10.
raw='{"id":"r2","reviewer":"codex","path":"lib/test","line":4}'
triaged=$(jq -c '.verdict = "SKIP"' <<<"$raw")
blocked_item='{"id":"hold","verdict":"UNVERIFIED"}'
check "OK $dir/49-round2.json" PR=49 CMD=write ROUND=2 FINDINGS="[$raw]"
check '[]' PR=49 CMD=read-all
check "OK $dir/49-round2.json" PR=49 CMD=write ROUND=2 FINDINGS="[$triaged,$blocked_item]"
jq -e '.findings[1].verdict == "UNVERIFIED"' "$dir/49-round2.json" >/dev/null
check "OK $dir/49-round10.json" PR=49 CMD=write ROUND=10 FINDINGS="[${triaged/r2/r10},$c]"
check "[$triaged,$c]" PR=49 CMD=read-all
check "[$c]" PR=49 CMD=read-all EXCLUDE_IDS='["r2"]'
: > "$file"
check 'ERROR invalid store or exclusions' CMD=read-all
echo PASS
