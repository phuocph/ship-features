#!/bin/sh
set -u

usage='usage: watchdog.sh <run directory> [limit minutes] [interval seconds] [notify command]'

[ $# -ge 1 ] || { echo "$usage" >&2; exit 64; }
run_dir=$1
limit=${2:-30}
interval=${3:-300}
notify=${4:-}
ledger="$run_dir/run.json"
notified=0

command -v jq > /dev/null || exit 69

fill() {
  cmd=$1
  text=$2
  while :; do
    case $cmd in
      *'{text}'*) cmd="${cmd%%\{text\}*}$text${cmd#*\{text\}}" ;;
      *) break ;;
    esac
  done
  printf '%s' "$cmd"
}

while :; do
  [ -f "$ledger" ] || exit 0
  ended=$(jq -r '.ended_at // empty' "$ledger" 2>/dev/null)
  [ -n "$ended" ] && exit 0
  run_id=$(jq -r '.run_id // "unknown"' "$ledger" 2>/dev/null)

  set -- "$run_dir"
  worktrees=$(jq -r '.slices // {} | .[] | select(.status == "planning" or .status == "building" or .status == "reviewing") | .worktree // empty' "$ledger" 2>/dev/null)
  old_ifs=$IFS
  IFS='
'
  for worktree in $worktrees; do
    [ -d "$worktree" ] && set -- "$@" "$worktree"
  done
  IFS=$old_ifs

  recent=$(find "$@" -type f -mmin "-$limit" ! -name 'watchdog.*' -print -quit 2>/dev/null)
  if [ -n "$recent" ]; then
    notified=0
  elif [ "$notified" -eq 0 ]; then
    text="ship-features run $run_id: no file changed for $limit minutes. Call ship-features with --run $run_id to continue."
    printf '%s stall run=%s limit=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$run_id" "$limit" >> "$run_dir/watchdog.log"
    if [ -n "$notify" ]; then
      sh -c "$(fill "$notify" "$text")" > /dev/null 2>&1
    fi
    notified=1
  fi

  sleep "$interval"
done
