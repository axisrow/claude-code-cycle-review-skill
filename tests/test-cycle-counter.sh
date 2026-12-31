#!/usr/bin/env bash
set -euo pipefail

SCRIPT="${1:-skills/cycle-review/cycle-counter.sh}"
export TMPDIR
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
export PR=41
file="$TMPDIR/cycle-review/41-counters.json"

check() {
  local expected="$1" actual
  shift
  actual=$(env "$@" bash "$SCRIPT")
  if [[ "$actual" != "$expected" ]]; then
    echo "FAIL $* expected $expected, got $actual" >&2
    exit 1
  fi
}

state() {
  local cycle=$1 repeats=$2
  shift 2
  check "$(jq -cn --argjson c "$cycle" --argjson r "$repeats" \
    '{cycle:$c,rereview_in_cycle:$r,cycle_cap_hit:($c==3),rereview_cap_hit:($r==2)}')" "$@"
}

state 0 0 CMD=read
[[ ! -e "$file" ]]
state 1 0 CMD=increment-cycle
state 1 1 CMD=increment-rereview REASON=step9
state 1 2 CMD=increment-rereview REASON=step10
state 1 2 CMD=increment-rereview REASON=step9
state 1 2 CMD=read
state 2 0 CMD=increment-cycle
state 3 0 CMD=increment-cycle
state 3 0 CMD=increment-cycle
# PR 42 has stale state when the queue advances from PR 41. Follow the
# documented handoff: only step 3 initializes a fresh run before review.
state 1 0 PR=42 CMD=increment-cycle
state 2 0 PR=42 CMD=increment-cycle
skill="$(dirname "$SCRIPT")/SKILL.md"
if sed -n '/^If a multi-PR queue/,/^$/p' "$skill" | grep -q 'return to step 3 with the next PR'; then
  sed -n '/^### 3[.]/,/^### 4[.]/p' "$skill" | grep -q 'CMD=reset'
  state 0 0 PR=42 CMD=reset
fi
state 1 0 PR=42 CMD=increment-cycle
state 3 0 CMD=read
state 0 0 CMD=reset
state 0 0 CMD=read
# A clean first round reaches step 9 without spending a cycle.
if sed -n '/^### 9[.]/,/^### 10[.]/p' "$skill" | grep -Eiq '(last|final) cycle'; then
  echo 'FAIL step 9 counts a clean round as a cycle' >&2
  exit 1
fi
state 0 1 CMD=increment-rereview REASON=step10
check INVALID_INPUT CMD=increment-rereview REASON=
check INVALID_INPUT CMD=increment-rereview REASON=step8
check INVALID_INPUT CMD=reset PR=../41
check INVALID_INPUT CMD=read PR=
check INVALID_INPUT CMD=unknown
state 0 1 CMD=read
mkdir "$file.lock"
check STATE_ERROR CMD=increment-cycle
rmdir "$file.lock"
state 0 1 CMD=read
for bad in '' broken '{}' '{"cycle":4,"rereview_in_cycle":0}'; do
  echo "$bad" > "$file"
  check STATE_ERROR CMD=increment-cycle
  [[ $(cat "$file") == "$bad" ]]
done
state 0 0 CMD=reset
echo 'cycle-counter tests passed'
