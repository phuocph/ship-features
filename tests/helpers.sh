#!/bin/sh

skill="${root:?}/skills/ship-features"
export scripts="$skill/scripts"

wait_for() {
  i=0
  while [ ! -s "$1" ] && [ "$i" -lt 20 ]; do sleep 1; i=$((i + 1)); done
  [ -s "$1" ] || fail "timeout while waiting for $1"
}

start_of() { TZ=UTC0 LC_ALL=C ps -o lstart= -p "$1" | tr -s ' ' '_' | sed 's/^_//; s/_$//'; }

gone() { ! kill -0 "$1" 2> /dev/null; }

expect() {
  _got=$1
  _want=$2
  _file=$3
  _result=$4
  shift 4
  [ "$_got" -eq "$_want" ] || fail "$* (exit $_got, $_want expected): $(cat "$_file")"
  [ -z "$_result" ] || [ "$(jq -r .result "$_file")" = "$_result" ] || fail "$* (result is not $_result): $(cat "$_file")"
}
