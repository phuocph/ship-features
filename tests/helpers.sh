#!/bin/sh

skill="${root:?}/skills/ship-features"
scripts="$skill/scripts"

new_repo() {
  git init -q -b main "$1"
  git -C "$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
}

claim() {
  sh "$scripts/run.sh" claim "${sd:?}" "$1" "$2" > /dev/null || fail "claim $1"
  printf '{"run_id":"%s","ended_at":null,"slices":{}}\n' "$1" > "$sd/runs/$1/run.json"
}

end_run() {
  printf '{"run_id":"%s","ended_at":"2026-12-06T10:00:00Z","slices":{}}\n' "$1" > "$sd/runs/$1/run.json"
}

wait_for() {
  i=0
  while [ ! -e "$1" ] && [ "$i" -lt 20 ]; do sleep 1; i=$((i + 1)); done
  [ -e "$1" ] || fail "timeout while waiting for $1"
}

git_dir() { git -C "$sd" rev-parse --path-format=absolute --git-common-dir; }

expect() {
  _got=$1
  _want=$2
  _file=$3
  _result=$4
  shift 4
  [ "$_got" -eq "$_want" ] || fail "$* (exit $_got, $_want expected): $(cat "$_file")"
  [ -z "$_result" ] || [ "$(jq -r .result "$_file")" = "$_result" ] || fail "$* (result is not $_result): $(cat "$_file")"
}
