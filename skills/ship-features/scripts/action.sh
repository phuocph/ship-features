#!/bin/sh
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"
[ $# -ge 5 ] || sf_usage 'usage: action.sh <run directory> <name> merge|hammer <action number> <command> [args ...]'
run=$1 name=$2 needs=$3 id=$4
shift 4
case $id in ''|*[!0-9]*) sf_usage "bad action id $id" ;; esac
case $name:$needs in */*|:*|*:*[!a-z]*) sf_usage "bad name $name" ;; *:merge|*:hammer) ;; *) sf_usage "bad mode $needs" ;; esac
say() { jq -nc --arg r "$1" --arg n "$name" --arg p "${2:-}" '{result: $r, action: $n} + (if $p == "" then {} else {problem: $p} end)'; }
start=$(sf_start_of $$)
{ [ "$start" != - ] && [ "$start" != '?' ] && sf_put "$run/action-$name-$id.pid" "$$ $start"; } || { say error "cannot write $run/action-$name-$id.pid"; exit 70; }
m=$(jq -r --arg n "$needs" --arg i "$id" --arg a "$name" 'if ([.slices[]?.next? | strings | split(" ") as $w | range(0; ($w | length) - 2) as $k | $w[$k:$k + 3] == ["issued", $i, $a]] | any | not) then "superseded" elif .merge == true and ($n == "merge" or .hammer == true) then "on" else "off" end' "$run/run.json" 2> /dev/null)
case $m in
  on) exec "$@" ;;
  off|superseded) say "$m"; exit 3 ;;
  *) say error "cannot read $run/run.json"; exit 70 ;;
esac
