#!/usr/bin/env bash
set -euo pipefail

SCRIPT="${1:-skills/cycle-review/post-status.sh}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LOG="$tmp/log"
export REPO_NWO=o/r SHA=abcdef1234567890abcdef1234567890abcdef12 STATE=pending
unset CONTEXT DESCRIPTION

cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
printf 'post\n' >> "$LOG"
printf '%s\0' "$@" > "$LOG.args"
case "$MODE" in
  offline) exit 1 ;;
  empty) exit 0 ;;
  recover) [[ $(wc -l < "$LOG") -gt 1 ]] || exit 1 ;;
  denied) echo '{"message":"Forbidden","status":"403"}'; exit 0 ;;
  malformed) echo 'oops'; exit 0 ;;
  mismatch) echo '{"id":7,"state":"error","context":"other"}'; exit 0 ;;
esac
jq -nc --arg state "$STATE" --arg context "${CONTEXT:-cycle-review/verified}" \
  '{id:123,state:$state,context:$context}'
STUB
cat > "$tmp/sleep" <<'STUB'
#!/usr/bin/env bash
echo "sleep $*" >> "$LOG"
STUB
chmod +x "$tmp/gh" "$tmp/sleep"
export PATH="$tmp:$PATH"

check() {
  local mode=$1 expected=$2 calls=$3 out
  : > "$LOG"
  MODE="$mode" bash "$SCRIPT" > "$tmp/out"
  out=$(cat "$tmp/out")
  if [[ $(wc -l < "$tmp/out") != 1 || "$out" == *$'\n'* ||
        ( "$out" != "$expected" && ! ( "$expected" == ERROR && "$out" == ERROR\ ?* ) ) ||
        $(paste -sd, "$LOG") != "$calls" ]]; then
    echo "FAIL $mode/$STATE: got '$out' with calls $(paste -sd, "$LOG")"
    exit 1
  fi
}

check_args() {
  printf '%s\0' api -X POST "repos/o/r/statuses/$SHA" -f "state=$STATE" \
    -f "context=$1" -f "description=$2" | cmp - "$LOG.args"
}

for STATE in pending success failure error; do
  check ok "POSTED $STATE abcdef1" post
  check_args cycle-review/verified ""
done
STATE=success
check recover "POSTED success abcdef1" 'post,sleep 5,post'
for mode in offline empty; do
  check "$mode" ERROR 'post,sleep 5,post,sleep 5,post'
done
for mode in denied malformed mismatch; do
  check "$mode" ERROR post
done
STATE=sucess check invalid ERROR ""
(
  shopt -s nocasematch
  export BASHOPTS
  STATE=SUCCESS check invalid ERROR ""
)
REPO_NWO=o/.. check invalid ERROR ""
REPO_NWO="" check missing ERROR ""
SHA="" check missing ERROR ""
STATE="" check missing ERROR ""
SHA=../main check invalid ERROR ""
DESCRIPTION=$'a b\n' check ok "POSTED success abcdef1" post
check_args cycle-review/verified $'a b\n'
long=$(printf 'Я%.0s' {1..140})
CONTEXT='custom check' DESCRIPTION="${long}extra" check ok "POSTED success abcdef1" post
check_args 'custom check' "$long"
echo "PASS: post-status.sh arguments, validation, responses and retries"
