#!/bin/sh
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"
[ $# -ge 5 ] || sf_usage 'usage: action.sh <run directory> <name> merge|hammer <action id> <command> [args ...]'
run=$1 name=$2 needs=$3 id=$4
shift 4
case $id in ''|*[!a-z0-9-]*) sf_usage "bad action id $id" ;; esac
case $name:$needs in */*|:*|*:*[!a-z]*) sf_usage "bad name $name" ;; *:merge|*:hammer) ;; *) sf_usage "bad mode $needs" ;; esac
say() { jq -nc --arg r "$1" --arg n "$name" --arg p "${2:-}" '{result: $r, action: $n} + (if $p == "" then {} else {problem: $p} end)'; }
start=$(sf_start_of $$)
{ [ "$start" != - ] && [ "$start" != '?' ] && sf_put "$run/action-$name.pid" "$$ $start"; } || { say error "cannot write $run/action-$name.pid"; exit 70; }
m=$(jq -r --arg n "$needs" --arg i "$id" 'if ([.slices[]?.next? | strings | test("(^| )issued \($i)( |$)")] | any | not) then "superseded" elif .merge == true and ($n == "merge" or .hammer == true) then "on" else "off" end' "$run/run.json" 2> /dev/null)
case $m in
  on) exec "$@" ;;
  off|superseded) say "$m"; exit 3 ;;
  *) say error "cannot read $run/run.json"; exit 70 ;;
esac
