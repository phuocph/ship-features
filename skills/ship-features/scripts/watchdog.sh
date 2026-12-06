#!/bin/sh
set -u

usage='usage: watchdog.sh <run directory> [limit minutes] [interval seconds] [notify command]'

if [ $# -lt 1 ] || [ $# -gt 4 ]; then echo "$usage" >&2; exit 64; fi
run_dir=$1
limit=${2:-30}
interval=${3:-300}
notify=${4:-}
ledger="$run_dir/run.json"
case $limit$interval in *[!0-9]*) echo "$usage" >&2; exit 64 ;; esac
command -v jq > /dev/null || exit 69
set -f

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

recent() {
  [ -n "$(find "$@" -type f -mmin "-$limit" ! -name 'watchdog.*' ! -name '.stall-*' -print 2> /dev/null | head -n 1)" ]
}

stall() {
  key=$1
  text=$2
  marker="$run_dir/.stall-$key"
  [ -e "$marker" ] && return 0
  tmp="$run_dir/.stall-$key.$$"
  printf '%s\n' "$$" > "$tmp" 2> /dev/null || { echo "watchdog: cannot write $tmp" >&2; return 0; }
  if ! ln "$tmp" "$marker" 2> /dev/null; then rm -f "$tmp"; return 0; fi
  rm -f "$tmp"
  if ! printf '%s stall run=%s key=%s limit=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$run_id" "$key" "$limit" >> "$run_dir/watchdog.log"; then
    echo "watchdog: cannot write $run_dir/watchdog.log" >&2
    rm -f "$marker"
    return 0
  fi
  if [ -n "$notify" ] && ! sh -c "$(fill "$notify" "$text")" > /dev/null 2>&1; then
    printf '%s notify failed run=%s key=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$run_id" "$key" >> "$run_dir/watchdog.log"
    rm -f "$marker"
  fi
}

clear_stall() {
  rm -f "$run_dir/.stall-$1"
}

while :; do
  [ -f "$ledger" ] || exit 0
  state=$(jq -r 'if type != "object" then "unreadable" elif .ended_at != null then "ended" else "open" end' "$ledger" 2> /dev/null) || state=unreadable
  [ "$state" = ended ] && exit 0
  if [ "$state" = open ]; then
    run_id=$(jq -r '.run_id // "unknown"' "$ledger")
    if recent "$run_dir"; then clear_stall run; else
      stall run "ship-features run $run_id: no file of the run changed for $limit minutes. Call ship-features with --run $run_id to continue."
    fi
    jq -r '.slices // {} | to_entries[] | select(.value.status == "planning" or .value.status == "building" or .value.status == "reviewing") | select(.value.out_prefix != null) | [.key, .value.out_prefix, (.value.worktree // "")] | @tsv' "$ledger" 2> /dev/null |
      while IFS="$(printf '\t')" read -r slice prefix worktree; do
        out="$run_dir/$prefix"
        case $prefix in /*) out=$prefix ;; esac
        key="$slice-$(basename "$out")"
        if [ -e "$out.exit" ]; then clear_stall "$key"; continue; fi
        set -- "$(dirname "$out")" -maxdepth 1 -name "$(basename "$out").*"
        if [ -n "$(find "$@" -type f -mmin "-$limit" -print 2> /dev/null | head -n 1)" ]; then clear_stall "$key"; continue; fi
        if [ -n "$worktree" ] && [ -d "$worktree" ] && recent "$worktree"; then clear_stall "$key"; continue; fi
        stall "$key" "ship-features run $run_id: the turn $prefix of slice $slice has no heartbeat and no exit for $limit minutes. Call ship-features with --run $run_id to continue."
      done
  fi
  sleep "$interval"
done
