#!/usr/bin/env bash
# CMD=write|verify|invalidate PR=123 bash review-binding-record.sh
# write requires the reviewed AUTHOR, HEAD_SHA, BASE_REF and BASE_SHA from step 4.
# Only call write after terminal success. This checks live identity, not verdicts
# or CI. Read one stdout line (exit 0): OK, NO_RECORD, DRIFTED or ERROR <reason>.
# merge-pr.sh sources the same functions to retain the exact verified SHA.
set -uo pipefail

finish() { printf '%s\n' "$1"; exit 0; }

# Group and other write bits must both be clear.
owner_controlled() {
  [[ $(LC_ALL=C ls -ld -- "$1" | cut -c6,9) == -- ]]
}

open_record() {
  umask 077
  [[ ${PR:-} =~ ^[1-9][0-9]*$ ]] || finish 'ERROR invalid PR'
  repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) || finish 'ERROR repository lookup failed'
  [[ $repo =~ ^[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+$ && $repo != */. && $repo != */.. ]] ||
    finish 'ERROR invalid repository'

  # Reject symlinks and foreign or externally writable state directories.
  local dir="${TMPDIR:-/tmp}" part
  for part in cycle-review "${repo%/*}" "${repo#*/}"; do
    dir="$dir/$part"
    mkdir -p -- "$dir" && [[ -O $dir && ! -L $dir && -r $dir && -x $dir ]] ||
      finish 'ERROR unsafe state directory'
    owner_controlled "$dir" || finish 'ERROR writable state directory'
  done
  record="$dir/$PR-verified.json"
  mkdir "$record.lock" || finish 'ERROR record locked or inaccessible'
  trap 'rm -f "$record.lock/new" && rmdir "$record.lock"' EXIT
  [[ ! -L $record && ( ! -e $record || ( -f $record && -O $record ) ) ]] ||
    finish 'ERROR unsafe record'
}

invalidate() {
  rm -f "$record" "$record.tmp" || finish 'ERROR invalidation failed'
}

check_live() {
  local live
  live=$(gh pr view "$PR" --repo "$repo" --json author,headRefOid,baseRefName,baseRefOid |
    jq -ces 'select(length == 1) | .[0] |
      {author:.author.login, reviewed_head_sha:.headRefOid,
       reviewed_base_ref:.baseRefName, reviewed_base_sha:.baseRefOid} |
      select(all(.[]; type == "string" and length > 0))') || finish 'ERROR PR lookup failed'
  if [[ $snapshot != "$live" ]]; then
    invalidate
    finish DRIFTED
  fi
}

write_record() {
  invalidate
  [[ -n ${AUTHOR:-} && $AUTHOR != null && -n ${BASE_REF:-} &&
     ${HEAD_SHA:-} =~ ^[0-9a-f]{40}$ && ${BASE_SHA:-} =~ ^[0-9a-f]{40}$ ]] ||
    finish 'ERROR invalid snapshot'
  snapshot=$(jq -cn --arg author "$AUTHOR" --arg head "$HEAD_SHA" --arg ref "$BASE_REF" --arg base "$BASE_SHA" \
    '{author:$author, reviewed_head_sha:$head, reviewed_base_ref:$ref, reviewed_base_sha:$base}') ||
    finish 'ERROR snapshot encoding failed'
  check_live
  printf '%s\n' "$snapshot" > "$record.lock/new" && mv "$record.lock/new" "$record" ||
    { invalidate; finish 'ERROR record write failed'; }
}

verify() {
  [[ -e $record ]] || finish NO_RECORD
  owner_controlled "$record" || finish 'ERROR writable record'
  snapshot=$(jq -ces 'select(length == 1) | .[0] |
    select(type == "object" and length == 4) |
    {author, reviewed_head_sha, reviewed_base_ref, reviewed_base_sha} |
    select(all(.[]; type == "string" and length > 0)) |
    select(all(.reviewed_head_sha, .reviewed_base_sha; test("^[0-9a-f]{40}\\z")))' "$record") ||
    finish 'ERROR invalid record'
  check_live
  VERIFIED_HEAD=$(jq -er '.reviewed_head_sha' <<<"$snapshot") || finish 'ERROR invalid record'
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  open_record
  case ${CMD:-} in
    write) write_record ;;
    invalidate) invalidate ;;
    verify) verify ;;
    *) finish 'ERROR invalid command' ;;
  esac
  finish OK
fi
