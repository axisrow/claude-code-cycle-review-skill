#!/usr/bin/env bash
# Detect Codex dev mode without resolving or executing the companion.
# COMPANION="$path" bash <path-to-skill-dir>/detect-codex-fork.sh
# Pass the resolved path, or an empty string if resolution failed.
# Print one JSON line {"is_fork":true|false,"version":"..."} and exit 0.
# A usable plugin version takes precedence over the cache directory name.

set -uo pipefail

version=""
is_fork=false
if [ -n "${COMPANION:-}" ]; then
  manifest="$(dirname "$(dirname "$COMPANION")")/.claude-plugin/plugin.json"
  if [ -f "$manifest" ]; then
    version=$(jq -rs 'select(length == 1) | .[0].version | strings' "$manifest" 2>/dev/null) || version=""
  fi
  case "$version" in
    *-fork*) is_fork=true ;;
    "") case "$COMPANION" in *-fork/*) is_fork=true ;; esac ;;
  esac
fi

jq -cn --argjson is_fork "$is_fork" --arg version "$version" '{is_fork: $is_fork, version: $version}'
exit 0
