#!/usr/bin/env bash
# Local rounds only. Invoke with PR and CMD via env. Inspect stdout (always exit 0).
# write: ROUND + FINDINGS (array of objects) -> OK <path>, replacing this round.
# read-all: optional EXCLUDE_IDS (IDs or applied findings) -> compact deferred array.
# Errors -> ERROR <reason>. Triage, gist matching and checking later fixes stay
# with the caller. Keep the unfiltered records for the final summary.
set -uo pipefail
umask 077

error() { echo "ERROR $1"; exit 0; }
[[ ${PR:-} =~ ^[1-9][0-9]*$ ]] || error 'invalid PR'
dir="${TMPDIR:-/tmp}/cycle-review"
[[ ! -L "$dir" ]] || error 'unsafe directory'
if [[ -e "$dir" ]]; then
  [[ -d "$dir" && -O "$dir" && -r "$dir" && -x "$dir" ]] || error 'invalid directory'
fi

case ${CMD:-} in
  write)
    [[ ${ROUND:-} =~ ^[1-9][0-9]*$ ]] || error 'invalid round'
    path="$dir/$PR-round$ROUND.json"
    mkdir -p "$dir" || error 'cannot create directory'
    [[ ! -d "$path" ]] || error 'invalid destination'
    tmp=$(mktemp "$dir/.round.XXXXXXXX") || error 'cannot create temporary file'
    trap 'rm -f "$tmp"' EXIT
    jq -ecn '
      env.FINDINGS | fromjson
      | select(type == "array" and all(.[]; type == "object"))
      | {pr:(env.PR|tonumber), round:(env.ROUND|tonumber), timestamp:(now|todateiso8601), findings:.}
    ' >"$tmp" 2>/dev/null || error 'invalid findings'
    mv -f "$tmp" "$path" || error 'cannot save round'
    printf 'OK %s\n' "$path"
    ;;
  read-all)
    [[ -d "${TMPDIR:-/tmp}" && -x "${TMPDIR:-/tmp}" ]] || error 'invalid directory'
    shopt -s nullglob
    # Check each input separately so a truncated file cannot look like zero findings.
    gather() {
      local path n
      for path in "$dir/$PR"-round*.json; do
        n=${path#"$dir/$PR-round"}
        [[ ${n%.json} =~ ^[1-9][0-9]*$ ]] || continue
        [[ -f "$path" && ! -L "$path" ]] || return 1
        jq -ecs --argjson n "${n%.json}" '
          select(length == 1) | .[0]
          | select(.pr == (env.PR|tonumber) and .round == $n
                   and (.findings | type == "array" and all(.[]; type == "object")))
        ' <"$path" || return 1
      done
    }
    result=$(gather 2>/dev/null | jq -ecs '
      def location:
        if (.path | type == "string" and length > 0) and .line != null
        then [.path,.line] | tojson else null end;
      (env.EXCLUDE_IDS // "[]" | fromjson) as $exclude
      | select($exclude | type == "array" and all(.[]; type == "string" or type == "number" or type == "object"))
      | [$exclude[] | if type == "object" then .id else . end | select(. != null)] as $ids
      | [sort_by(.round)[].findings[] | select(.verdict == "SKIP" or .verdict == "NICE_TO_HAVE")] as $items
      | [($exclude[] | objects), ($items[] | select(.id as $id | $ids | index($id)))]
      | map(location | select(. != null)) as $applied
      | reduce $items[] as $f
          ({seen:{}, out:[]};
           ($f | location) as $key
           | if $key == null then
               if ($ids | index($f.id)) or ($exclude | index($f)) then .
               else .out += [$f] end
             elif .seen[$key] or ($applied | index($key)) then .
             else .seen[$key] = true | .out += [$f] end)
      | .out
    ' 2>/dev/null) || error 'invalid store or exclusions'
    printf '%s\n' "$result"
    ;;
  *) error 'invalid CMD' ;;
esac
exit 0
