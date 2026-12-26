#!/usr/bin/env bash
# post-summary.sh triage|final PR < findings.json
set -euo pipefail

mode=${1:-}
pr=${2:-}
: "${REPO_NWO:?set REPO_NWO}"
[[ $pr =~ ^[1-9][0-9]*$ ]] || exit 2
case "$mode" in
  triage) : "${ROUND_NONCE:?set ROUND_NONCE}" "${ROUND_START_TS:?set ROUND_START_TS}" ;;
  final) ;;
  *) exit 2 ;;
esac

# Finish validation and rendering before invoking gh. Never evaluate generated text.
body=$(jq -ers --arg mode "$mode" --arg nonce "${ROUND_NONCE:-}" '
  def required: if type == "string" and test("\\S") then . else error("missing summary field") end;
  def cycle: if . == 1 or . == 2 or . == 3 then tostring else error("invalid cycle") end;
  def row: "| " + join(" | ") + " |";
  def count($v): [.findings[] | select(.verdict == $v)] | length;
  if length != 1 or (.[0].findings | type) != "array" then error("expected one findings object") end
  | .[0]
  | if $mode == "triage" then
      if (.codex | type) != "boolean" then error("missing codex flag") end
      | .codex as $both
      | ["## 🔍 Local review (cycle \(.cycle | cycle)) — round \($nonce)",
         "Reviewed locally (`/review`\(if $both then " + Codex companion" else "" end)), no bots pinged.", "",
         (if $both then "| Verdict | Reviewer | Finding | Location |", "|---|---|---|---|"
          else "| Verdict | Finding | Location |", "|---|---|---|" end),
         (.findings[] | [(.verdict|required), (if $both then .reviewer|required else empty end),
                         (.public_summary|required), (.location|required)] | row)]
    else
      ["## 📋 Review summary — all cycles", "",
       "| Cycle | Reviewer | Finding | Verdict | Resolution |", "|---|---|---|---|---|",
       (.findings[] | [(.cycle|cycle), (.reviewer|required), (.public_summary|required),
                       (.verdict|required), (.resolution|required)] | row), "",
       "**Totals:** \(count("FIX")) FIX, \(count("SKIP")) SKIP, \(count("UNVERIFIED")) UNVERIFIED."]
    end | join("\n")
')

url=$(gh pr comment "$pr" --repo "$REPO_NWO" --body-file - <<<"$body")
if [[ $mode == final ]]; then
  printf '%s\n' "$url"
  exit 0
fi
[[ $url =~ \#issuecomment-([0-9]+)$ ]] || { echo "Missing comment id" >&2; exit 1; }
id=${BASH_REMATCH[1]}
result=$(COMMENT_ID="$id" NONCE="$ROUND_NONCE" SINCE="$ROUND_START_TS" \
  bash "$(dirname "$0")/verify-comment.sh")
printf '%s\n' "$result"
[[ $result == "VERIFIED $id" ]]
