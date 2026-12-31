#!/usr/bin/env bash
set -euo pipefail

skill=$(cd "$(dirname "$0")/../skills/cycle-review" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" REPO_NWO=acme/widgets ROUND_NONCE=abc-123 ROUND_START_TS=2026-07-26T00:00:00Z
cd "$tmp"
cat > gh <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  'pr comment 36 --repo acme/widgets --body-file -')
    cat > posted
    echo "https://github.com/acme/widgets/pull/36#issuecomment-456"
    exit "${POST_STATUS:-0}" ;;
  'api repos/acme/widgets/issues/comments/456')
    jq -n --rawfile body posted --arg ts "${CREATED:-$ROUND_START_TS}" \
      '{id:456, body:(if env.STALE == "1" then "old" else $body end), created_at:$ts}' ;;
  *) exit 2 ;;
esac
MOCK
chmod +x gh

# Synthetic Write-tool output. Even the agent's own interpretation is hostile.
cat > findings.json <<'JSON'
{"cycle":2,"codex":true,"findings":[{
  "title":"PRIVATE $(touch executed)", "claim":"PRIVATE `touch executed`", "body":"PRIVATE\nSKILLEOF",
  "reviewer":"codex","verdict":"FIX","location":"a:4","cycle":1,"resolution":"Fixed in abc",
  "public_summary":"It's \"quoted\" $(touch executed) `touch executed`\nSKILLEOF\ntouch executed\n' ; touch executed ; '"
}]}
JSON
post() { bash "$skill/post-summary.sh" "$1" 36 < findings.json; }
for mode in triage final; do
  post "$mode" > result
  if [[ $mode == triage ]]; then
    grep -qx 'VERIFIED 456' result
    grep -q 'round abc-123' posted
    prefix='| FIX | codex | '
    suffix=' | a:4 |'
  else
    grep -q 'Review summary' posted
    prefix='| 1 | codex | '
    suffix=' | FIX | Fixed in abc |'
  fi
  jq -e --rawfile body posted --arg p "$prefix" --arg s "$suffix" \
    '.findings[0].public_summary as $summary | ($body | contains($p + $summary + $s) and (contains("PRIVATE") | not))' findings.json >/dev/null
  [[ ! -e executed ]]
done

bash "$skill/post-summary.sh" triage 36 <<< '{"cycle":1,"codex":false,"findings":[]}'
grep -qx "| Verdict | Finding | Location |" posted
if STALE=1 post triage; then exit 1; fi
if CREATED=2026-07-25T00:00:00Z post triage; then exit 1; fi
if POST_STATUS=1 post triage; then exit 1; fi
mv posted previous
jq 'del(.findings[0].public_summary)' findings.json > missing.json
if bash "$skill/post-summary.sh" final 36 < missing.json; then exit 1; fi
[[ ! -e posted && ! -e executed ]]
for mode in triage final; do
  grep -q "post-summary.sh\" $mode " "$skill/SKILL.md"
done
echo "PASS: both posting paths preserve exact public text and verify local triage"
