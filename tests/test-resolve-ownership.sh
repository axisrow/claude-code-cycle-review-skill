#!/usr/bin/env bash
set -euo pipefail

SCRIPT="${1:-skills/cycle-review/resolve-ownership.sh}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  'api user --jq .login') printf '%s\n' "$USER_LOGIN"; exit "$USER_STATUS" ;;
  'pr view 123 --json author -q .author.login') printf '%s\n' "$AUTHOR_LOGIN"; exit "$AUTHOR_STATUS" ;;
  *) exit 99 ;;
esac
STUB
chmod +x "$tmp/gh"

check() {
  local desc=$1 mode=$2 user=$3 author=$4 own=$5 effective=$6
  local user_status=${7:-0} author_status=${8:-0} out
  out=$(PATH="$tmp:$PATH" PR=123 ACTIVE_MODE="$mode" \
    USER_LOGIN="$user" AUTHOR_LOGIN="$author" USER_STATUS="$user_status" AUTHOR_STATUS="$author_status" \
    bash "$SCRIPT")
  if (( user_status )); then user=''; fi
  if (( author_status )); then author=''; fi
  if [[ -z "$out" || "$out" == *$'\n'* ]] ||
     ! jq -se --arg me "$user" --arg author "$author" --argjson own "$own" --arg mode "$effective" \
       '. == [{own_pr:$own, me:$me, pr_author:$author, effective_mode:$mode}]' <<<"$out" >/dev/null; then
    echo "FAIL: $desc — got $out" >&2
    exit 1
  fi
}

check 'own cloud' cloud alice alice true cloud
check 'foreign cloud' cloud alice bob false cloud
check 'own local' local alice alice true local
check 'foreign local' local alice bob false cloud
check 'user lookup failed' local '' alice false cloud 1
check 'author lookup failed' local alice '' false cloud 0 1
check 'both empty on success' local '' '' false cloud
check 'user failed after output' local alice alice false cloud 1
check 'author failed after output' local alice alice false cloud 0 1
echo 'Ownership tests passed'
