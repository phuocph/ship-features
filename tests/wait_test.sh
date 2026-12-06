#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
wait_sh="$root/skills/ship-features/scripts/wait.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  wait_test: $*" >&2; exit 1; }
git init -q "$tmp/repo"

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

sh "$wait_sh" "$tmp/repo/never" > /dev/null 2>&1
[ $? -eq 64 ] || fail "missing limit is not a usage error"
exit 0
