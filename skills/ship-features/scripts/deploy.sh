#!/bin/sh
set -u

usage='usage: deploy.sh <ledger> <out prefix> <worktree> <limit seconds>'

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"
[ $# -eq 4 ] || sf_usage "$usage"
ledger=$1 prefix=$(sf_abs "$2") worktree=$3 limit=$4
case $limit in ''|*[!0-9]*|0*) sf_usage "$usage" ;; esac
[ -d "$worktree" ] || sf_usage "$usage"
cmd=$(jq -er '.config.deploy.command | strings' "$ledger" 2> /dev/null) || sf_usage "$usage"

finish() {
  [ -z "$sf_failed" ] || set -- 70 "$2" "$3"
  _r=$(jq -nc --argjson x "$2" --argjson t "$3" --arg l "$prefix.log" --arg p "$prefix" --arg f "$sf_failed" '
    {exit: $x, time_limit: $t, log: $l, out_prefix: $p, failed: ($f | split("\n") | map(select(. != "")))}')
  sf_put "$prefix.result.json" "$_r" || set -- 70 "$2" "$3"
  sf_put "$prefix.exit" "$1" || set -- 70 "$2" "$3"
  printf '%s\n' "$_r"
  exit "$1"
}

mkdir -p "$(dirname "$prefix")" 2> /dev/null || sf_lost "$(dirname "$prefix")"
{ printf '' > "$prefix.log"; } 2> /dev/null || sf_lost "$prefix.log"
[ -z "$sf_failed" ] || finish 70 null false
(
  _i=0
  until [ -s "$prefix.pid" ]; do [ "$_i" -lt 30 ] || exit 70; sleep 1; _i=$((_i + 1)); done
  cd "$worktree" && exec sh -c "$cmd"
) < /dev/null > "$prefix.log" 2>&1 &
child=$!
start=$(sf_start_of "$child")
ids="$child $start $$ $(sf_start_of $$)"
case "$ids " in *" - "*|*" ? "*) ids='' ;; esac
if [ -z "$ids" ] || ! sf_put "$prefix.pid" "$ids"; then
  [ -n "$ids" ] || sf_lost "$prefix.pid"
  kill "$child" 2> /dev/null
  wait "$child"
  finish 70 null false
fi
timed=false
sf_deadline "$child" "$start" "$limit" || timed=true
wait "$child" 2> /dev/null
status=$?
[ "$timed" = false ] || finish 124 "$status" true
finish "$status" "$status" false
