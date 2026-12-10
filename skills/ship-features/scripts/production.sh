#!/bin/sh
set -u
LC_ALL=C
export LC_ALL

usage='usage: production.sh <main checkout> <tip> <out prefix> < <deploy.version_command>'

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"
[ $# -eq 3 ] || sf_usage "$usage"
main=$1 tip=$2 prefix=$3
case $tip in *[!0-9a-f]*) sf_usage "$usage" ;; esac
[ "${#tip}" -eq 40 ] || sf_usage "$usage"
[ -d "$main" ] || sf_usage "$usage"
cmd=$(cat)
[ -n "$cmd" ] || sf_usage "$usage"

(cd "$main" && exec sh -c "$cmd") < /dev/null > "$prefix.out" 2> "$prefix.err" &
child=$!
timed=false
sf_deadline "$child" "$(sf_start_of "$child")" "${SHIP_FEATURES_READ_LIMIT:-120}" || timed=true
wait "$child" 2> /dev/null
code=$?
out=$(cat "$prefix.out" 2> /dev/null)
errors=$(cat "$prefix.err" 2> /dev/null)
sha=''

say() {
  jq -nc --arg r "$1" --arg s "$sha" --arg t "$tip" --argjson x "$code" --argjson l "$timed" --arg o "$out" --arg e "$errors" \
    '{result: $r, sha: (if $s == "" then null else $s end), tip: $t, exit: $x, time_limit: $l, output: $o, errors: $e}'
  exit "$2"
}

[ "$timed" = false ] || say unreadable 3
[ "$code" -eq 0 ] || say unreadable 3
case $out in ''|*[!0-9a-f]*) say unreadable 3 ;; esac
[ "${#out}" -eq 40 ] || say unreadable 3
sha=$out
[ "$sha" = "$tip" ] && say current 0
git -C "$main" merge-base --is-ancestor "$sha" "$tip" > /dev/null 2>&1 && say behind 1
say off_base 2
