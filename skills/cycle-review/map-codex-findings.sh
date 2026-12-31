#!/usr/bin/env bash
# REVIEW_FILE=review.json bash map-codex-findings.sh < companion.json
# Merge the agent's structured /review array with companion stdout. Never
# parse prose, infer gist or decide reviewer availability (step 4.4).
# A missing result contributes nothing. Print one compact array or ERROR
# for unusable input. Callers must inspect stdout, not the exit status.
set -uo pipefail

if [[ -z ${REVIEW_FILE:-} ]]; then
  echo ERROR
  exit 0
fi

jq -cs --slurpfile review "$REVIEW_FILE" '
  def codex:
    if (.title | type) != "string" or (.body | type) != "string" or
       (.recommendation | . != null and type != "string") or
       (.file | . != null and type != "string") or
       (.line_start | . != null and
         (type != "number" or . != floor or . <= 0)) or
       (.title + .body | test("\\S") | not)
    then error("invalid Codex finding") else
      {reviewer: "codex", title, path: .file, line: .line_start,
       severity: (if .severity == "critical" or .severity == "high" then "critical"
                  elif .severity == "medium" or .severity == "low" then "minor"
                  else error("invalid severity") end),
       claim: ([.body, .recommendation] | map(select(. != null and . != "")) | join("\n")),
       evidence: "Codex-reported; re-verify in triage"}
    end;

  # Give every unlocated finding its own key. Preserve first-seen order
  # and keep the first finding on ties, including critical/critical.
  def location:
    .value as $f |
    if ($f.path | type == "string" and test("\\S")) and
       ($f.line | type == "number" and . > 0 and . == floor)
    then [$f.path, $f.line] else .key end;
  def merge:
    map(.value) as $items |
    ($items | map(.reviewer) | unique) as $sources |
    ($items | map(select(.severity == "critical")) | first) // $items[0]
    | if ($sources | length) > 1 then .reviewers = $sources else . end;

  if length != 1 or (.[0] | type) != "object" or
     ($review | length) != 1 or ($review[0] | type) != "array" or
     any($review[0][]; type != "object" or .reviewer != "claude")
  then error("expected companion object and review array") end |
  .[0] |
  (if .result == null then []
   elif (.result.findings | type) == "array" then .result.findings | map(codex)
   else error("expected findings array") end) as $mapped |
  ($review[0] + $mapped) | to_entries | group_by(location) | sort_by(.[0].key) | map(merge)
' || echo ERROR
