#!/bin/sh
set -u

usage='usage: deploy.sh [--ci <expected head>] <ledger> <out prefix> <worktree> <limit seconds>'

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"
kind=deploy expected=''
if [ "${1:-}" = --ci ]; then
  [ "$#" -eq 6 ] || sf_usage "$usage"
  kind=ci expected=$2
  case $expected in ''|*[!0-9a-f]*) sf_usage "$usage" ;; esac
  [ "${#expected}" -eq 40 ] || sf_usage "$usage"
  shift 2
fi
[ $# -eq 4 ] || sf_usage "$usage"
ledger=$1 prefix=$(sf_abs "$2") worktree=$3 limit=$4
case $limit in ''|*[!0-9]*|0*) sf_usage "$usage" ;; esac
[ -d "$worktree" ] || sf_usage "$usage"
cmd=$(jq -er --arg kind "$kind" '.config[$kind].command | strings' "$ledger" 2> /dev/null) || sf_usage "$usage"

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
  cd "$worktree" || exit 1
  if [ "$kind" = ci ]; then
    head=$(git rev-parse --verify HEAD) || exit 1
    upstream=$(git rev-parse --verify '@{upstream}') || exit 1
    if [ "$head" != "$expected" ] || [ "$upstream" != "$expected" ]; then
      printf 'Expected CI head and upstream %s, got %s and %s.\n' "$expected" "$head" "$upstream" >&2
      exit 1
    fi
    tracked=$(git status --porcelain --untracked-files=no --ignore-submodules=untracked) || exit 1
    if [ -n "$tracked" ]; then
      printf '%s\n' 'CI worktree has tracked changes.' >&2
      exit 1
    fi
  fi
  exec sh -c "$cmd"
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
