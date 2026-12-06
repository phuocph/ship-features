#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
wait_sh="$scripts/wait.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  wait_test: $*" >&2; exit 1; }
mkdir -p "$tmp/repo"

(sleep 2; touch "$tmp/repo/turn.exit") &
sh "$wait_sh" "$tmp/repo/turn.exit" 20 "$tmp/repo/turn.heartbeat" > "$tmp/out" || fail "exit status of done is not 0"
[ "$(jq -r .result "$tmp/out")" = "done" ] || fail "result is not done"
[ -s "$tmp/repo/turn.heartbeat" ] || fail "no heartbeat line"

start=$(date +%s)
sh "$wait_sh" "$tmp/repo/never" 2 > "$tmp/out"
status=$?
elapsed=$(( $(date +%s) - start ))
[ "$status" -eq 1 ] || fail "exit status of timeout is $status"
[ "$(jq -r .result "$tmp/out")" = timeout ] || fail "result is not timeout"
if [ "$elapsed" -lt 2 ] || [ "$elapsed" -gt 5 ]; then fail "timeout after $elapsed seconds"; fi

for limit in 08 010; do
  start=$(date +%s)
  sh "$wait_sh" "$tmp/repo/never" "$limit" > "$tmp/out" 2> "$tmp/err"
  status=$?
  elapsed=$(( $(date +%s) - start ))
  [ "$status" -eq 1 ] || fail "limit $limit gives exit $status: $(cat "$tmp/err")"
  want=$(printf '%s' "$limit" | sed 's/^0*//')
  if [ "$elapsed" -lt "$want" ] || [ "$elapsed" -gt $((want + 3)) ]; then fail "limit $limit waited $elapsed seconds"; fi
done

sh -c 'exit 0' & dead=$!
wait "$dead"
printf '%s gone\n' "$dead" > "$tmp/repo/t2.claim"
sh "$wait_sh" "$tmp/repo/t2.exit" 20 > "$tmp/out"
expect $? 2 "$tmp/out" stopped "a dead adapter without an exit file is not stopped: $(cat "$tmp/out")"

sh "$wait_sh" "$tmp/repo/never" 2 "$tmp/no/such/dir/hb" > "$tmp/out" 2> /dev/null
[ $? -eq 70 ] || fail "a failed heartbeat write is not exit 70"

sh "$wait_sh" "$tmp/repo/never" > /dev/null 2>&1
[ $? -eq 64 ] || fail "missing limit is not a usage error"
sh "$wait_sh" "$tmp/repo/never" 1x > /dev/null 2>&1
[ $? -eq 64 ] || fail "a bad limit is not a usage error"
exit 0
