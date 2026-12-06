#!/bin/sh
set -u

usage='usage: wait.sh <out prefix> <started at> <limit seconds> <stall minutes> [<worktree>]'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/../adapters/lib.sh"

[ $# -eq 4 ] || [ $# -eq 5 ] || sf_usage "$usage"
prefix=$1 started=$2 limit=$3 stall=$4 worktree=${5:-}
for n in "$started" "$limit" "$stall"; do
  case $n in ''|*[!0-9]*) sf_usage "$usage" ;; esac
  [ "${#n}" -le 10 ] || sf_usage "$usage"
done
[ -z "$worktree" ] || [ -d "$worktree" ] || sf_usage "$usage"
grace=${SHIP_FEATURES_START_GRACE:-120}
begin=$(date +%s)
next_stall=0

report() {
  jq -nc --arg r "$1" --arg p "$prefix" --argjson w $(($(date +%s) - begin)) --arg x "${3:-}" \
    '{result: $r, out_prefix: $p, waited: $w} + (if $x == "" then {} else {exit: ($x | tonumber? // $x)} end)'
  exit "$2"
}

live() {
  read -r _agent _agent_start _adapter _adapter_start < "$prefix.pid" 2> /dev/null || return 1
  sf_alive "$_agent" "$_agent_start" || sf_alive "${_adapter:-}" "${_adapter_start:-}"
}

active() {
  find "$(dirname "$prefix")" -name "$(basename "$prefix").*" -mmin "-$stall" 2> /dev/null | grep -q . && return 0
  [ -n "$worktree" ] && find "$worktree" -mmin "-$stall" 2> /dev/null | head -n 1 | grep -q .
}

while :; do
  if [ -e "$prefix.exit" ]; then
    x=$(cat "$prefix.exit" 2> /dev/null)
    [ "$x" = 143 ] && report stopped 0 "$x"
    report "done" 0 "$x"
  fi
  now=$(date +%s)
  if [ -s "$prefix.pid" ]; then
    live || { [ -e "$prefix.exit" ] && continue; report dead 2; }
  elif [ $((now - started)) -ge "$grace" ]; then
    [ -e "$prefix.exit" ] && continue
    report not_started 2
  fi
  if [ "$stall" -gt 0 ] && [ $((now - started)) -ge $((stall * 60)) ] && [ "$now" -ge "$next_stall" ]; then
    next_stall=$((now + 60))
    active || report stalled 2
  fi
  [ "$now" -lt $((begin + limit)) ] || report timeout 1
  sleep 1
done
