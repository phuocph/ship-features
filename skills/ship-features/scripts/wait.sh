#!/bin/sh
set -u

usage='usage: wait.sh <file> <limit seconds> [<heartbeat file>]'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/coord.sh"

if [ $# -lt 2 ] || [ $# -gt 3 ]; then sf_usage "$usage"; fi
file=$1
limit=$2
heartbeat=${3:-}
case $limit in ''|*[!0-9]*) sf_usage "$usage" ;; esac
limit=$(printf '%s' "$limit" | sed 's/^0*//')
limit=${limit:-0}
[ "${#limit}" -le 9 ] || sf_usage "$usage"
claim=''
case $file in *.exit) claim=${file%.exit}.claim ;; esac

start=$(date +%s)
end=$((start + limit))
beat=$start

report() {
  jq -nc --arg r "$1" --arg f "$file" --argjson w $(($(date +%s) - start)) '{result: $r, file: $f, waited: $w}'
}

adapter_ended() {
  [ -n "$claim" ] && [ -s "$claim" ] || return 1
  read -r pid pstart < "$claim" || return 1
  ! sf_alive "$pid" "$pstart"
}

while :; do
  if [ -e "$file" ]; then report "done"; exit 0; fi
  if adapter_ended; then
    [ -e "$file" ] && { report "done"; exit 0; }
    report stopped
    exit 2
  fi
  now=$(date +%s)
  if [ "$now" -ge "$end" ]; then report timeout; exit 1; fi
  if [ -n "$heartbeat" ] && [ "$now" -ge "$beat" ]; then
    sf_now >> "$heartbeat" || { jq -nc --arg h "$heartbeat" '{result: "error", problem: ("cannot write " + $h)}'; exit 70; }
    beat=$((now + 20))
  fi
  sleep 1
done
