#!/usr/bin/env bash
set -euo pipefail

SCRIPT="${1:-skills/cycle-review/resolve-mode-and-args.sh}"
check() {
  local actual
  actual=$(ARGUMENTS="$1" CONFIG_MODE="$2" bash "$SCRIPT")
  if [[ "$actual" == *$'\n'* ]] || ! jq -se --argjson expected "$3" '
    length == 1 and .[0] == ($expected | {onboard:.[0], mode:.[1], run_model:.[2], run_effort:.[3], remaining_args:.[4]})
  ' <<<"$actual" >/dev/null; then
    printf 'FAIL args=%q config=%q expected=%s got=%s\n' "$1" "$2" "$3" "$actual" >&2
    exit 1
  fi
}

check '' '' '[false,"cloud",null,null,""]'
check 'onboard' '' '[true,"cloud",null,null,""]'
check 'local' '' '[false,"local",null,null,""]'
check 'cloud' local '[false,"cloud",null,null,""]'
check '--local --model spark --effort high 12,13 --onboard' cloud '[true,"local","spark","high","12,13"]'
check '--cloud --reconfigure model=sol effort=max twenty, twenty-one' local '[true,"cloud","sol","max","twenty, twenty-one"]'
check '20 onboard 21' local '[true,"local",null,null,"20 21"]'
check '42 local --cloud onboarding' '' '[false,"cloud",null,null,"42 local --cloud onboarding"]'
check $'  local\t12\n--model terra effort=low 34' cloud '[false,"local","terra","low","12 34"]'
check 'model=first --model last --effort' invalid '[false,"cloud","last",null,"--effort"]'
check '$(false) * "quoted" --model --effort high' '' '[false,"cloud",null,"high","$(false) * \"quoted\" --model"]'
# A saved mode also applies to an implicit PR and to overrides without PR text.
check '' local '[false,"local",null,null,""]'
check '--model spark --effort high' local '[false,"local","spark","high",""]'
check 'model=sol effort=max' '' '[false,"cloud","sol","max",""]'

# Only the first token may select a mode, even when other options are stripped.
check '12 --local cloud --onboard' cloud '[true,"cloud",null,null,"12 --local cloud"]'
check 'onboard cloud 12, 14' local '[true,"local",null,null,"cloud 12, 14"]'
check 'locality clouded --reconfigure-now model= effort=' local '[false,"local",null,null,"locality clouded --reconfigure-now model= effort="]'

# Repeat the same raw invocation after onboarding saves a new mode.
args='--reconfigure twenty, twenty-one --effort low model=terra'
check "$args" '' '[true,"cloud","terra","low","twenty, twenty-one"]'
check "$args" local '[true,"local","terra","low","twenty, twenty-one"]'
check "--cloud $args" local '[true,"cloud","terra","low","twenty, twenty-one"]'
echo PASS
