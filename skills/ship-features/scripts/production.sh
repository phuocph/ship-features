#!/bin/sh
set -u
LC_ALL=C
export LC_ALL

usage='usage: production.sh <main checkout> <tip> <exit> < <stdout of deploy.version_command>'

problem() {
  jq -nc --arg u "$1" '{result: "error", problem: $u}'
  exit 64
}

[ $# -eq 3 ] || problem "$usage"
main=$1 tip=$2 code=$3
case $code in ''|*[!0-9]*) problem "$usage" ;; esac
case $tip in *[!0-9a-f]*) problem "$usage" ;; esac
[ "${#tip}" -eq 40 ] || problem "$usage"
[ -d "$main" ] || problem "$usage"
out=$(cat)
sha=''

say() {
  jq -nc --arg r "$1" --arg s "$sha" --arg t "$tip" --argjson x "$code" --arg o "$out" \
    '{result: $r, sha: (if $s == "" then null else $s end), tip: $t, exit: $x, output: $o}'
  exit "$2"
}

[ "$code" -eq 0 ] || say unreadable 3
case $out in ''|*[!0-9a-f]*) say unreadable 3 ;; esac
[ "${#out}" -eq 40 ] || say unreadable 3
sha=$out
[ "$sha" = "$tip" ] && say current 0
git -C "$main" merge-base --is-ancestor "$sha" "$tip" > /dev/null 2>&1 && say behind 1
say off_base 2
