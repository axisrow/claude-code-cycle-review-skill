#!/usr/bin/env bash
set -euo pipefail

script=${1:-skills/cycle-review/round-binding.sh}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unset UUID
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
  'pr comment 46 --body '*)
    printf '%s\n' "$5" > "$LOG.body"
    echo 'https://example.invalid/#issuecomment-705' ;;
  'api --paginate repos/test/repo/pulls/46/reviews') echo "$AFTER_REVIEWS" ;;
  'api --paginate repos/test/repo/pulls/46/comments') echo "$AFTER_INLINE" ;;
  *) exit 2 ;;
esac
STUB
cat > "$tmp/uuidgen" <<'STUB'
#!/usr/bin/env bash
echo "${UUID-ABCDEFAB-1234-4567-89AB-123456789ABC}"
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
error UUID=''
error INLINE='[{"id":"23"}]'
error INLINE='[{"id":0}]'

# Exercise the actual step 4 handoff and step 6 filters with only the gh stub.
skill=${2:-skills/cycle-review/SKILL.md}
sed -n '/^ROUND=$(PR=/,/^IFS=.*ROUND_INLINE_ID_FLOOR/p' "$skill" |
  sed 's|<path-to-skill-dir>/round-binding.sh|$script|' > "$tmp/bind"
sed -n '/^REQUEST_COMMENT_ID=$(gh pr comment/p' "$skill" > "$tmp/request"
sed -n '/^gh api --paginate .* | jq .*--argjson floor /p' "$skill" |
  sed 's|{owner}/{repo}/pulls/{PR}|test/repo/pulls/46|g' > "$tmp/collect"

ACTIVE_MODE=local
source "$tmp/bind"
[[ "$ROUND_REVIEW_ID_FLOOR $ROUND_INLINE_ID_FLOOR" == 'null null' ]]
[[ "$ROUND_NONCE" == abcdefab-1234-4567-89ab-123456789abc ]]

# Replace the previous round, including its nonce. The wrong head differs by one digit.
ACTIVE_MODE=cloud
export UUID=ABCDEFAB-1234-4567-89AB-123456789ABD
export SNAPSHOT='{"headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1","baseRefName":"release/v2","baseRefOid":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}'
source "$tmp/bind"
[[ "$ROUND_BASE_REF $ROUND_BASE_SHA" == 'release/v2 bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' ]]
[[ "$ROUND_START_TS" == 2026-01-02T03:04:05Z ]]
source "$tmp/request"
[[ "$REQUEST_COMMENT_ID" == 705 ]]
grep -Fq 'review PR #46 at exact head aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1 (round abcdefab-1234-4567-89ab-123456789abd).' "$LOG.body"

# Equal IDs, a newer object on the wrong head and a pending review must all drop.
export AFTER_REVIEWS='[
  {"id":91,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"},
  {"id":92,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa0"},
  {"id":93,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1","state":"PENDING"},
  {"id":94,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1","state":"COMMENTED"}]'
export AFTER_INLINE='[
  {"id":23,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"},
  {"id":24,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa0"},
  {"id":25,"commit_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"}]'
source "$tmp/collect" | jq -es 'map(map(.id)) == [[94],[25]]' >/dev/null
echo "PASS: round binding and step 4 → 6 handoff"
