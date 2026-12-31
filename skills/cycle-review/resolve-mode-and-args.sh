#!/usr/bin/env bash
# ARGUMENTS='local 12 onboard' CONFIG_MODE=cloud bash resolve-mode-and-args.sh
# Read optional raw arguments and saved mode. No config access or PR inference.
# Emit one JSON line with onboard, mode, run_model, run_effort and remaining_args.
# On serialization failure emit ERROR instead. Inspect stdout, exit status is 0.
set -uo pipefail

mode=cloud
[[ ${CONFIG_MODE:-} == local ]] && mode=local
onboard=false
model=''
effort=''
remaining=''

# Split whitespace without evaluating shell syntax or expanding globs.
raw=${ARGUMENTS:-}
raw=${raw//$'\r'/ }
read -r -a tokens <<< "${raw//$'\n'/ }"
set -- "${tokens[@]+"${tokens[@]}"}"
case ${1:-} in
  local|cloud|--local|--cloud) mode=${1#--}; shift ;;
esac

# Last complete override wins. Keep incomplete options in the free-form text.
while (( $# )); do
  token=$1
  shift
  case $token in
    onboard|--onboard|--reconfigure) onboard=true; continue ;;
    model=?*) model=${token#model=}; continue ;;
    effort=?*) effort=${token#effort=}; continue ;;
    --model|--effort)
      case ${1:-} in
        ''|--*|onboard|model=*|effort=*) ;;
        *)
          if [[ $token == --model ]]; then model=$1; else effort=$1; fi
          shift
          continue ;;
      esac ;;
  esac
  remaining="${remaining:+$remaining }$token"
done

jq -cn --argjson onboard "$onboard" --arg mode "$mode" \
  --arg model "$model" --arg effort "$effort" --arg remaining_args "$remaining" '
  def optional_value: if . == "" then null else . end;
  {onboard: $onboard, mode: $mode, run_model: ($model | optional_value),
   run_effort: ($effort | optional_value), remaining_args: $remaining_args}
' || echo ERROR
exit 0
