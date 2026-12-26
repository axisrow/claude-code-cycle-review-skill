# Shared isolated fixture. Neither gh nor git may reach a real repository.
set -euo pipefail
export TMPDIR
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
export PATH="$TMPDIR:$PATH" PR=17 AUTHOR=alice BASE_REF=main
export HEAD_SHA=1111111111111111111111111111111111111111 BASE_SHA=2222222222222222222222222222222222222222
record="$TMPDIR/cycle-review/example/project/17-verified.json"
cat > "$TMPDIR/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  'repo view --json nameWithOwner -q .nameWithOwner') echo "${REPO:-example/project}" ;;
  'pr view 17 --repo example/project --json author,headRefOid,baseRefName,baseRefOid')
    jq -n --arg a "${LIVE_AUTHOR-alice}" --arg h "${LIVE_HEAD-$HEAD_SHA}" \
      --arg b "${LIVE_REF-main}" --arg s "${LIVE_BASE-$BASE_SHA}" \
      '{author:{login:$a}, headRefOid:$h, baseRefName:$b, baseRefOid:$s}'
    exit "${VIEW_RC:-0}" ;;
  'pr merge --help') echo "${HELP_TEXT-  --match-head-commit SHA}"; exit "${HELP_RC:-0}" ;;
  'pr merge '*) echo "$*" >> "$TMPDIR/actions"; exit "${MERGE_RC:-0}" ;;
  'pr view 17 --repo example/project --json state,mergeCommit')
    echo "${RESULT-}" ;;
  *) exit 99 ;;
esac
STUB
cat > "$TMPDIR/git" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$TMPDIR/actions"
exit "${GIT_RC:-0}"
STUB
chmod +x "$TMPDIR/gh" "$TMPDIR/git"
binding() { CMD="$1" bash skills/cycle-review/review-binding-record.sh; }
expect() {
  local actual
  actual=$("${@:2}")
  [[ $actual == "$1" ]] || { echo "Expected $1, got $actual for ${*:2}"; exit 1; }
}
