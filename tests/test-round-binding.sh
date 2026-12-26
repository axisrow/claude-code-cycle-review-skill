#!/usr/bin/env bash
set -euo pipefail

script=${1:-skills/cycle-review/round-binding.sh}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" LOG="$tmp/gh.log" PR=46
export SNAPSHOT='{"headRefOid":"abc","baseRefName":"release/v1","baseRefOid":"def"}'
export REVIEWS='[{"id":91},{"id":3}]' INLINE='[{"id":23}]' FAIL=''
cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$LOG"
case "$*" in
  'pr view 46 --json headRefOid,baseRefName,baseRefOid')
    echo "$SNAPSHOT" ;;
  'repo view --json nameWithOwner -q .nameWithOwner') echo test/repo ;;
  'api --paginate repos/test/repo/pulls/46/reviews?per_page=100')
    echo "$REVIEWS"
    [[ ${FAIL-} != reviews ]] || exit 1
    echo '[{"id":8}]' ;;
  'api --paginate repos/test/repo/pulls/46/comments?per_page=100')
    echo '[]'
    [[ ${FAIL-} != comments ]] || exit 1
    echo "$INLINE" ;;
  *) exit 2 ;;
esac
STUB
cat > "$tmp/uuidgen" <<'STUB'
#!/usr/bin/env bash
echo ABCDEFAB-1234-4567-89AB-123456789ABC
[[ ${FAIL-} != uuid ]]
STUB
cat > "$tmp/date" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == '-u +%Y-%m-%dT%H:%M:%SZ' ]] || exit 1
echo 2026-01-02T03:04:05Z
STUB
chmod +x "$tmp"/{gh,date,uuidgen}

check() {
  local result
  result=$(MODE="$1" bash "$script")
  [[ "$result" != *$'\n'* ]]
  jq -e --argjson reviews "$2" --argjson inline "$3" '. == {
    round_head_sha:"abc", round_base_ref:"release/v1", round_base_sha:"def",
    round_nonce:"abcdefab-1234-4567-89ab-123456789abc", round_start_ts:"2026-01-02T03:04:05Z",
    review_id_floor:$reviews, inline_id_floor:$inline
  }' <<<"$result" >/dev/null
}
error() {
  local result
  result=$(MODE=cloud env "$@" bash "$script")
  [[ "$result" == ERROR\ ?* && "$result" != *$'\n'* ]] || { echo "Expected ERROR for $*, got $result"; exit 1; }
}

check local null null
[[ $(wc -l < "$LOG") == 1 ]]
check cloud 91 23
INLINE='[]' check cloud 91 0
error FAIL=reviews
error FAIL=comments
error FAIL=uuid
error MODE=other
error REVIEWS='[{}]'
error SNAPSHOT='{"headRefOid":"","baseRefName":"main","baseRefOid":"def"}'
error SNAPSHOT='{"headRefOid":"abc","baseRefName":"main","baseRefOid":""}'
error SNAPSHOT='{"headRefOid":"abc","baseRefName":null,"baseRefOid":"def"}'
echo "PASS: round binding"
