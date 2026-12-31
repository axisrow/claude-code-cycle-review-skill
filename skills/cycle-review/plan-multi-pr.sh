#!/usr/bin/env bash
# Read-only step 2 planner. Never merges, authorizes execution or runs PR code.
# EXPLICIT_PRS='[12,34]' bash plan-multi-pr.sh (empty or [] lists my open PRs).
# Auto mode includes the current open PR only if its author matches @me.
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
    # Author search may lag behind a branch lookup. Never add a foreign PR
    # implicitly, even when it is checked out locally.
    local current me='' no_pr='^no pull requests found for branch "[^"[:cntrl:]]+"$'
    if current=$(gh pr view --json "$fields,state,author" 2>&1); then
      current=$(jq -ces 'select(length==1 and (.[0]|type=="object")) | .[0]' <<< "$current") || return 1
      me=$(gh api user --jq .login) || return 1
      [[ -n $me ]] || return 1
    else
      # Only gh's specific no-PR diagnostic permits list-only discovery.
      [[ $? == 1 && $current =~ $no_pr ]] || return 1
      current=null
    fi

    # Author search caps results at 1000. A full response cannot prove
    # completeness, so stop before fetching diffs and require explicit IDs.
    gh pr list --author @me --state open --json "$fields" --jq 'sort_by(.createdAt)' --limit 1000 |
      jq -ces --argjson current "$current" --arg me "$me" '
        select(length==1) | .[0] | select(type=="array" and length<1000)
        | if $current==null then .
          elif $current.state=="OPEN" then
            select($current.author.login | type=="string" and length>0)
            # An @me result must agree with the branch lookup on author and stack refs.
            | select(all(.[] | select(.number==$current.number);
                $current.author.login==$me and
                .baseRefName==$current.baseRefName and .headRefName==$current.headRefName))
            | if $current.author.login==$me and all(.[]; .number!=$current.number)
              then . + [($current | del(.state,.author))] else . end
          elif $current.state=="CLOSED" or $current.state=="MERGED" then
            # Search may still list a current PR that has already closed or merged.
            select($current.number | type=="number" and .>0 and floor==.)
            | map(select(.number!=$current.number))
          else empty end'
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
