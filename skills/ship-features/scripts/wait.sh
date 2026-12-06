#!/bin/sh
set -u

usage='usage: wait.sh <file> <limit seconds> [<heartbeat file>]'
[ $# -ge 2 ] || { echo "$usage" >&2; exit 64; }
file=$1
limit=$2
heartbeat=${3:-}
case $limit in ''|*[!0-9]*) echo "$usage" >&2; exit 64 ;; esac

start=$(date +%s)
end=$((start + limit))
beat=$start

while :; do
  now=$(date +%s)
  if [ -e "$file" ]; then
    jq -nc --arg f "$file" --argjson w $((now - start)) '{result: "done", file: $f, waited: $w}'
    exit 0
  fi
  if [ "$now" -ge "$end" ]; then
    jq -nc --arg f "$file" --argjson w $((now - start)) '{result: "timeout", file: $f, waited: $w}'
    exit 1
  fi
  if [ -n "$heartbeat" ] && [ "$now" -ge "$beat" ]; then
    date -u +%Y-%m-%dT%H:%M:%SZ >> "$heartbeat"
    beat=$((now + 20))
  fi
  sleep 1
done
