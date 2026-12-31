#!/usr/bin/env bash
set -euo pipefail

script=${1:-skills/cycle-review/map-codex-findings.sh}
export REVIEW_FILE
REVIEW_FILE=$(mktemp)
trap 'rm -f "$REVIEW_FILE"' EXIT

check() {
  local actual
  actual=$(bash "$script" <<<"$2")
  if ! jq -es "length == 1 and (.[0] | ($3))" <<<"$actual" >/dev/null; then
    echo "FAIL $1: $actual" >&2
    exit 1
  fi
}

echo '[{"reviewer":"claude","title":"original","path":"a","line":2,"severity":"minor"}]' > "$REVIEW_FILE"
check mapping '{"result":{"findings":[
  {"title":"A","file":"a","line_start":1,"line_end":8,"severity":"critical","body":"problem","recommendation":"fix"},
  {"title":"B","severity":"high","body":"b"},
  {"title":"C","severity":"medium","body":"c"},
  {"title":"D","severity":"low","body":"d"}
]}}' '
  map(.severity) == ["minor","critical","critical","minor","minor"] and
  .[0].title == "original" and .[2].claim == "b" and
  .[1] == {reviewer:"codex",title:"A",path:"a",line:1,severity:"critical",
           claim:"problem\nfix",evidence:"Codex-reported; re-verify in triage"}'
for input in '{"parseError":"bad"}' '{"result":{"findings":[]}}' '{"findings":[{"title":"ignore"}]}'; do
  check unchanged "$input" '. == [{"reviewer":"claude","title":"original","path":"a","line":2,"severity":"minor"}]'
done

echo '[{"reviewer":"claude","path":"a","line":2,"severity":"minor"},
       {"reviewer":"claude","path":"b","line":2,"severity":"critical"}]' > "$REVIEW_FILE"
check duplicates '{"result":{"findings":[
  {"title":"A","file":"a","line_start":2,"severity":"high","body":"a"},
  {"title":"B","file":"b","line_start":2,"severity":"low","body":"b"},
  {"title":"C","file":"a","line_start":2,"severity":"critical","body":"c"}
]}}' 'length == 2 and .[0].title == "A" and .[1].reviewer == "claude" and
      all(.[]; .severity == "critical" and .reviewers == ["claude","codex"])'

echo '[]' > "$REVIEW_FILE"
check empty '{"result":{"findings":[]}}' '. == []'
check incomplete '{"result":{"findings":[
  {"file":"a","title":"A","severity":"low","body":"a"},
  {"file":"a","title":"A","severity":"low","body":"a"}
]}}' 'length == 2'
check nullable '{"result":{"findings":[
  {"title":"A","body":"b","severity":"low","recommendation":null,"file":null,"line_start":null}
]}}' 'length == 1 and .[0].claim == "b" and .[0].path == null and .[0].line == null'

# jq join would otherwise turn a boolean into reviewer prose.
for fields in '{"recommendation":true}' '{"file":{}}' '{"line_start":[]}' '{"line_start":1.5}' '{"line_start":0}' '{"line_start":-1}'; do
  input=$(jq -cn --argjson fields "$fields"     '{result:{findings:[({title:"A",body:"b",severity:"high"} + $fields)]}}')
  actual=$(bash "$script" <<<"$input" 2>/dev/null)
  if [[ $actual != ERROR ]]; then
    echo "FAIL invalid fields $fields: $actual" >&2
    exit 1
  fi
done
for bad in '' 'invalid' '{} {}' '{"result":{"findings":[{}]}}' '{"result":{}}'; do
  [[ $(bash "$script" <<<"$bad" 2>/dev/null) == ERROR ]]
done
echo '{}' > "$REVIEW_FILE"
[[ $(bash "$script" <<<'{"result":{"findings":[]}}' 2>/dev/null) == ERROR ]]
echo "PASS map-codex-findings"
