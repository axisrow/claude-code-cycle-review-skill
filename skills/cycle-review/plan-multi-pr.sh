#!/usr/bin/env bash
# Read-only step 2 planner. Never merges, checks ownership or executes PR code.
# EXPLICIT_PRS='[12,34]' bash plan-multi-pr.sh (empty or [] lists my open PRs).
# After a user merge pass the previous order as EXPLICIT_PRS and MERGED_PR=12.
# Read one JSON line (exit 0): prs, overlaps, strategy, order, note, or error.
# Empty queue is success. Failed/incomplete lookups never produce a partial plan.
set -uo pipefail

fail() {
  printf '{"error":"%s"}\n' "$1"
  exit 0
}

fields=number,title,createdAt,headRefName,baseRefName
ids=$(jq -ces --arg merged "${MERGED_PR:-}" '
  def id_ok: type=="number" and .>0 and .<=9007199254740991 and floor==.;
  select(length==1) | .[0] | select(type=="array" and all(.[]; id_ok)) | unique
  | if $merged=="" then .
    else ($merged | tonumber) as $n | select(index($n)!=null) | . - [$n] end
' <<< "${EXPLICIT_PRS:-[]}") || fail INVALID_INPUT

fetch_prs() {
  if [[ $ids == '[]' && -z ${MERGED_PR:-} ]]; then
    # Avoid silently planning only gh's first page. Retry a full result with
    # a larger limit until we know the entire set was returned.
    local limit=100 result count
    while true; do
      result=$(gh pr list --author @me --state open --json "$fields" --jq 'sort_by(.createdAt)' --limit "$limit") || return 1
      count=$(jq -er 'select(type=="array") | length' <<< "$result") || return 1
      if (( count < limit )); then
        printf '%s\n' "$result"
        return
      fi
      limit=$((limit * 2))
    done
  else
    local n
    for n in $(jq -r '.[]' <<< "$ids"); do
      gh pr view "$n" --json "$fields" || return 1
      echo
    done | jq -sc .
  fi
}

prs=$(fetch_prs | jq -ces --argjson ids "$ids" '
  def nonempty_string: type=="string" and length>0;
  select(length==1) | .[0] | select(type=="array")
  | select(all(.[];
      (.number | type=="number" and .>0 and floor==.) and
      (.title | type=="string") and (.createdAt | fromdateiso8601 | type=="number")
      and (.headRefName | nonempty_string) and (.baseRefName | nonempty_string)))
  | select((map(.number)|unique|length)==length)
  | select($ids==[] or (map(.number)|sort)==$ids)
  | sort_by(.createdAt,.number)
') || fail GH_ERROR

# Stream one path index per PR in queue order. Skip diffs for a singleton.
fetch_files() {
  local n
  for n in $(jq -r 'select(length>1) | .[].number' <<< "$prs"); do
    gh pr diff "$n" --name-only |
      jq -Rn 'reduce inputs as $path ({}; .[$path]=true)' || return 1
  done
}

# The indirect-stack rule applies in both directions. For distinct bases at
# least one must be non-default, so no default-branch lookup is necessary.
plan=$({ printf '%s\n' "$prs"; fetch_files; } | jq -cs '
  .[0] as $prs | .[1:] | . as $files | ($prs|length) as $count
  | select($count<2 or length==$count)
  | [range($count) as $i | range($i+1;$count) as $j
     | $prs[$i] as $a | $prs[$j] as $b
     | (if $a.baseRefName==$b.headRefName or $b.baseRefName==$a.headRefName then "stack"
        elif $a.baseRefName!=$b.baseRefName then "indirect-stack"
        elif any($files[$i]|keys_unsorted[]; $files[$j][.]) then "files"
        else empty end) as $reason
     | {a:$a.number,b:$b.number,reason:$reason}] as $pairs
  | {prs:$prs, overlaps:$pairs, order:($prs|map(.number)),
     strategy:(if $pairs==[] then "independent" else "sequential" end),
     note:"When in doubt, mark the pair as overlapping."}
') || fail GH_ERROR
[[ -n $plan ]] || fail GH_ERROR
printf '%s\n' "$plan"
