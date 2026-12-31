#!/usr/bin/env bash
set -euo pipefail

script=${1:-skills/cycle-review/plan-multi-pr.sh}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" LOG="$tmp/log"
cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$LOG"
pr() {
  local base=trunk
  case "$CASE:$1" in
    stack:2) base=h1 ;;
    indirect:2) base=release ;;
  esac
  printf '{"number":%d,"title":"Title %d","createdAt":"2026-01-0%dT00:00:00Z","headRefName":"h%d","baseRefName":"%s"}\n' "$1" "$1" "$((4-$1))" "$1" "$base"
}
case "$1 $2" in
  'pr list')
    [[ "$*" == *'--author @me --state open --json number,title,createdAt,headRefName,baseRefName'* ]]
    case $CASE in
      none|lag_empty|no_branch_empty) echo '[]' ;;
      stale_closed|stale_merged) pr 2 | jq -s . ;;
      list_stack) { pr 1; pr 2; } | jq -s '.[1].baseRefName="h1"' ;;
      view_head) { pr 1; pr 2; } | jq -s '.[0].baseRefName="topic"' ;;
      stale_mixed|view_stack) { pr 1; pr 2; } | jq -s . ;;
      lag|foreign|closed) pr 1 | jq -s . ;;
      capped)
        pr 1 | jq --argjson limit "${!#}" '. as $pr | [range(1; ([$limit,1000]|min)+1) | $pr + {number:.}]' ;;
      outage|no_branch_outage) exit 1 ;;
      bad) echo '[{}]' ;;
      *) { pr 1; pr 2; pr 3; } | jq -s . ;;
    esac ;;
  'pr view')
    [[ $CASE != missing ]] || exit 1
    if [[ $3 == --json ]]; then
      case $CASE in
        no_branch|no_branch_empty|no_branch_outage)
          echo 'no pull requests found for branch "feature/demo"' >&2
          exit 1 ;;
        denied) echo 'HTTP 403: forbidden' >&2; exit 1 ;;
        ambiguous) echo 'no pull requests found for branch "main": timeout' >&2; exit 1 ;;
        invalid_view) echo null; exit 0 ;;
        unavailable) exit 1 ;;
      esac
      state=OPEN login=me
      case $CASE in
        none|closed|stale_closed) state=CLOSED ;;
        stale_merged|stale_mixed) state=MERGED ;;
        foreign|foreign_listed) login=other ;;
      esac
      pr 2 | jq --arg login "$login" --arg state "$state" --arg scenario "$CASE" '
        . + {author:{login:$login},state:$state}
        | if $scenario=="view_stack" then .baseRefName="h1"
          elif $scenario=="view_head" then .headRefName="topic"
          else . end'
    else
      pr "$3"
    fi ;;
  'api user') echo me ;;
  'pr diff')
    [[ $4 == --name-only && $CASE != single ]]
    echo "unique-$3"
    if [[ $CASE == files && $3 != 2 ]]; then echo 'shared file[*]'; fi
    if [[ $CASE == broken && $3 == 2 ]]; then exit 1; fi ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$tmp/gh"

check() {
  local out
  : > "$LOG"
  out=$(CASE=$1 EXPLICIT_PRS=$2 MERGED_PR=${4:-} bash "$script")
  if [[ -z $out || $out == *$'\n'* ]] || ! jq -e "$3" <<< "$out" >/dev/null; then
    echo "FAIL $1: $out"
    exit 1
  fi
}
check single '[2]' '.order==[2] and .overlaps==[] and .strategy=="independent"'
[[ $(wc -l < "$LOG") == 1 ]]
check auto '' '.order==[3,2,1] and .prs[0].title=="Title 3" and .strategy=="independent" and .overlaps==[]'
[[ $(grep -c "^pr diff " "$LOG") == 3 ]]
check files '[1,2,3,1]' '.order==[3,2,1] and .strategy=="sequential" and .overlaps==[{a:3,b:1,reason:"files"}] and (.note|contains("overlapping"))'
! grep -q '^pr list' "$LOG" || exit 1
check stack '[1,2]' '.overlaps==[{a:2,b:1,reason:"stack"}]'
check indirect '[1,2]' '.overlaps==[{a:2,b:1,reason:"indirect-stack"}]'
check files '[3,2,1]' '.order==[2,1] and .strategy=="independent" and .overlaps==[]' 3
if grep -Eq '^pr (view|diff) 3 ' "$LOG"; then exit 1; fi
check single '[1]' '.order==[]' 1
[[ ! -s $LOG ]]
check lag '' '.order==[2,1] and (.prs[0]|has("author")|not)'
check lag_empty '' '.order==[2]'
check foreign '' '.order==[1]'
check closed '' '.order==[1]'
check stale_closed '' '.order==[] and .prs==[]'
check stale_merged '' '.order==[] and .prs==[]'
check stale_mixed '' '.order==[1] and [.prs[].number]==[1]'
for scenario in view_stack list_stack view_head foreign_listed; do
  check "$scenario" '' '.error=="GH_ERROR"'
  if grep -q '^pr diff ' "$LOG"; then exit 1; fi
done
check no_branch '' '.order==[3,2,1] and .strategy=="independent"'
grep -q '^pr list --author @me --state open ' "$LOG"
check no_branch_empty '[]' '.order==[] and .prs==[]'
check no_branch_outage '' '.error=="GH_ERROR"'
for scenario in unavailable denied ambiguous invalid_view; do
  check "$scenario" '' '.error=="GH_ERROR"'
  if grep -q '^pr list ' "$LOG"; then exit 1; fi
done
check capped '' '.error=="GH_ERROR"'
if grep -q '^pr diff ' "$LOG"; then exit 1; fi
check none '' '.prs==[] and .order==[]'
for case_name in broken outage bad; do check "$case_name" '' '.error=="GH_ERROR"'; done
check missing '[1]' '.error=="GH_ERROR"'
check invalid '["--help"]' '.error=="INVALID_INPUT"'
[[ ! -s $LOG ]]
echo 'OK: multi-PR planning'
