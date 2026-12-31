#!/usr/bin/env bash
# Step 0, global cycle-review config. Invoke with CMD=check|read|write bash <script>.
# check: CONFIGURED or NEEDS_ONBOARDING. read: normalized JSON or {"error":...}.
# write: REVIEWERS (JSON), MODE and optional CODEX_MODEL / CODEX_EFFORT -> OK or ERROR reason.
# Caller handles onboarding and fork detection. Read stdout (one line), always exit 0.
set -uo pipefail

fail() {
  echo "ERROR $1"
  exit 0
}

[[ -n ${HOME:-} ]] || fail 'missing HOME'
command -v jq >/dev/null || fail "jq unavailable"
dir="$HOME/.claude/cycle-review"
file="$dir/config.json"

case ${CMD:-} in
  check|read)
    # Keep the original non-empty array probe for legacy configs. Require one document.
    if [[ -f "$file" ]] && config=$(jq -ces '
      select(length == 1) | .[0] |
      select(type == "object") |
      select(.reviewers | type == "array" and length > 0) |
      select(all(.reviewers[]; . == "@claude" or . == "@codex")) |
      select((.mode // "cloud") == "cloud" or (.mode // "cloud") == "local") |
      select((has("codex_model") | not) or (.codex_model | type == "string")) |
      select((has("codex_effort") | not) or (.codex_effort | type == "string")) |
      {reviewers, mode: (.mode // "cloud"),
       codex_model: (.codex_model // ""), codex_effort: (.codex_effort // "")}
    ' "$file" 2>/dev/null); then
      [[ $CMD == check ]] && echo CONFIGURED || printf '%s\n' "$config"
    else
      [[ $CMD == check ]] && echo NEEDS_ONBOARDING || echo '{"error":"invalid config"}'
    fi
    ;;
  write)
    [[ ${MODE:-} == cloud || ${MODE:-} == local ]] || fail 'invalid mode'
    config=$(jq -cn --arg reviewers "${REVIEWERS:-}" --arg mode "$MODE" \
      --arg model "${CODEX_MODEL:-}" --arg effort "${CODEX_EFFORT:-}" '
      ($reviewers | fromjson) as $list |
      if ($list | type == "array" and length > 0 and all(. == "@claude" or . == "@codex"))
      then {reviewers: $list, mode: $mode, version: 3}
        + (if $model == "" then {} else {codex_model: $model} end)
        + (if $effort == "" then {} else {codex_effort: $effort} end)
      else error("invalid reviewers") end
    ' 2>/dev/null) || fail 'invalid reviewers'

    # Stage beside the destination so a failed write preserves the previous config.
    umask 077
    mkdir -p "$dir" 2>/dev/null || fail 'cannot create config directory'
    [[ ! -d "$file" ]] || fail 'config path is a directory'
    tmp=$(mktemp "$dir/config.json.XXXXXX") || fail 'cannot create temporary file'
    trap 'rm -f "$tmp"' EXIT
    printf '%s\n' "$config" > "$tmp" && mv -f "$tmp" "$file" || fail 'cannot save config'
    echo OK
    ;;
  *) fail 'expected CMD=check, read or write' ;;
esac
exit 0
