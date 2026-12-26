#!/usr/bin/env bash
# PR=123 CMD=read bash cycle-counter.sh
# CMD=reset starts a fresh run. The caller chooses increment-cycle for a
# FIX-bearing ordinary round or increment-rereview REASON=step9|step10
# when dispatching a re-review. This script never triages findings.
# Read one stdout line (exit 0): JSON counters and cap flags, INVALID_INPUT
# or STATE_ERROR. Increments saturate. Check the cap before dispatch.
set -uo pipefail

stop() { echo "$1"; exit 0; }
[[ ${PR:-} =~ ^[1-9][0-9]*$ ]] || stop INVALID_INPUT
case ${CMD:-} in
  read|reset|increment-cycle) ;;
  increment-rereview) [[ ${REASON:-} == step9 || ${REASON:-} == step10 ]] || stop INVALID_INPUT ;;
  *) stop INVALID_INPUT ;;
esac

umask 077
dir="${TMPDIR:-/tmp}/cycle-review"
file="$dir/$PR-counters.json"
mkdir -p "$dir" || stop STATE_ERROR
[[ -O "$dir" && ! -L "$dir" ]] || stop STATE_ERROR
# Serialize read-modify-write without requiring flock on macOS.
mkdir "$file.lock" 2>/dev/null || stop STATE_ERROR
tmp=''
trap '[[ -z "$tmp" ]] || rm -f "$tmp"; rmdir "$file.lock"' EXIT
[[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || stop STATE_ERROR

state='{"cycle":0,"rereview_in_cycle":0}'
if [[ $CMD != reset && -e "$file" ]]; then
  state=$(cat "$file") || stop STATE_ERROR
fi
result=$(jq -ces --arg cmd "$CMD" '
  select(length == 1) | .[0] |
  select((.cycle | IN(0,1,2,3)) and (.rereview_in_cycle | IN(0,1,2))) |
  if $cmd == "increment-cycle" and .cycle < 3 then
    .cycle += 1 | .rereview_in_cycle = 0
  elif $cmd == "increment-rereview" and .rereview_in_cycle < 2 then
    .rereview_in_cycle += 1
  else . end |
  {cycle, rereview_in_cycle, cycle_cap_hit:(.cycle == 3),
   rereview_cap_hit:(.rereview_in_cycle == 2)}
' <<<"$state" 2>/dev/null) || stop STATE_ERROR

if [[ $CMD != read ]]; then
  tmp=$(mktemp "$file.XXXXXX") || stop STATE_ERROR
  printf '%s\n' "$result" > "$tmp" && mv -f "$tmp" "$file" || stop STATE_ERROR
fi
printf '%s\n' "$result"
