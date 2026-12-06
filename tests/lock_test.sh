#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
lock="$root/skills/ship-features/scripts/lock.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  lock_test: $*" >&2; exit 1; }
git init -q "$tmp/repo"
sd="$tmp/repo/tmp/ship-features"
mkdir -p "$sd"

i=0
while [ "$i" -lt 50 ]; do
  sh "$lock" acquire "$sd" merge run-a > "$tmp/a.out" & pa=$!
  sh "$lock" acquire "$sd" merge run-b > "$tmp/b.out" & pb=$!
  wait "$pa"; sa=$?
  wait "$pb"; sb=$?
  [ $((sa + sb)) -eq 1 ] || fail "round $i: exit statuses $sa and $sb, one 0 expected. run-a printed $(cat "$tmp/a.out"). run-b printed $(cat "$tmp/b.out")"
  if [ "$sa" -eq 0 ]; then winner=run-a; else winner=run-b; fi
  [ "$(jq -r .run_id "$sd/locks/merge/owner.json")" = "$winner" ] || fail "round $i: owner.json names another run"
  rm -rf "$sd/locks/merge"
  i=$((i + 1))
done

sh "$lock" acquire "$sd" merge run-a > /dev/null || fail "acquire of a free lock"
sh "$lock" acquire "$sd" merge run-a > "$tmp/out" || fail "acquire of an own lock"
[ "$(jq -r .result "$tmp/out")" = held ] || fail "own lock is not held"
sh "$lock" acquire "$sd" merge run-b > "$tmp/out" && fail "acquire of a taken lock passed"
[ "$(jq -r .owner.run_id "$tmp/out")" = run-a ] || fail "taken lock does not name its owner"
sh "$lock" release "$sd" merge run-b > /dev/null && fail "release by another run passed"
[ -d "$sd/locks/merge" ] || fail "release by another run removed the lock"

mkdir -p "$sd/runs/run-a"
printf '{"run_id":"run-a","ended_at":null}\n' > "$sd/runs/run-a/run.json"
sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .stale "$tmp/out")" = false ] || fail "lock of an open run is stale"
sh "$lock" break "$sd" merge > "$tmp/out" && fail "break of a lock of an open run passed"
[ "$(jq -r .result "$tmp/out")" = refused ] || fail "break did not refuse"
[ -d "$sd/locks/merge" ] || fail "break removed the lock of an open run"

printf '{"run_id":"run-a","ended_at":"2026-12-06T10:00:00Z"}\n' > "$sd/runs/run-a/run.json"
sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .stale "$tmp/out")" = true ] || fail "lock of an ended run is not stale"
sh "$lock" break "$sd" merge > /dev/null || fail "break of a stale lock failed"
[ -d "$sd/locks/merge" ] && fail "break left the stale lock"

sh "$lock" acquire "$sd" merge run-c > /dev/null || fail "acquire after break"
rm -rf "$sd/runs/run-c"
sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .stale "$tmp/out")" = true ] || fail "lock of a run without a ledger is not stale"
sh "$lock" release "$sd" merge run-c > /dev/null || fail "release by the owner"
[ -d "$sd/locks/merge" ] && fail "release left the lock"
sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .locked "$tmp/out")" = false ] || fail "status of a free lock"
exit 0
