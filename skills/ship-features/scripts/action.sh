#!/bin/sh
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"
[ $# -ge 4 ] || sf_usage 'usage: action.sh <run directory> <name> merge|hammer <command> [args ...]'
run=$1 name=$2 needs=$3
shift 3
case $name:$needs in */*|:*|*:*[!a-z]*) sf_usage "bad name $name" ;; *:merge|*:hammer) ;; *) sf_usage "bad mode $needs" ;; esac
say() { jq -nc --arg r "$1" --arg n "$name" --arg p "${2:-}" '{result: $r, action: $n} + (if $p == "" then {} else {problem: $p} end)'; }
start=$(sf_start_of $$)
{ [ "$start" != - ] && [ "$start" != '?' ] && sf_put "$run/action-$name.pid" "$$ $start"; } || { say error "cannot write $run/action-$name.pid"; exit 70; }
case $(jq -r --arg n "$needs" 'if .merge == true and ($n == "merge" or .hammer == true) then "on" else "off" end' "$run/run.json" 2> /dev/null) in
  on) exec "$@" ;;
  off) say off; exit 3 ;;
  *) say error "cannot read $run/run.json"; exit 70 ;;
esac
