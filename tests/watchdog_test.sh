#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
watchdog="$scripts/watchdog.sh"
tmp=$(mktemp -d)
pids=''
trap 'for p in $pids; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"' EXIT
fail() { echo "  watchdog_test: $*" >&2; exit 1; }
run_dir="$tmp/repo/tmp/ship-features/runs/20261206-0930-a3f1"
plain="$tmp/plain"
worktree="$tmp/work [tree]*"
mkdir -p "$run_dir/slice-one" "$run_dir/slice-two" "$plain" "$worktree"
ledger() {
  jq -n --arg p "$plain" --arg w "$worktree" --arg e "$1" '{run_id: "20261206-0930-a3f1", ended_at: (if $e == "" then null else $e end), slices: {
    one: {status: "building", worktree: $p, out_prefix: "slice-one/turn-1"},
    two: {status: "reviewing", worktree: $w, out_prefix: "slice-two/turn-1"}}}' > "$run_dir/run.json.tmp" && mv "$run_dir/run.json.tmp" "$run_dir/run.json"
}
old() { find "$run_dir" "$plain" "$worktree" -type f ! -name 'watchdog.*' ! -name '.stall-*' -exec touch -t 202601010000 {} +; }
lines() { if [ -f "$run_dir/watchdog.log" ]; then grep -c "$1" "$run_dir/watchdog.log"; else echo 0; fi; }
ledger ''
echo hb > "$run_dir/slice-one/turn-1.heartbeat"
echo hb > "$run_dir/slice-two/turn-1.heartbeat"
echo code > "$plain/app.rb"
echo code > "$worktree/app.rb"
old
echo fresh > "$worktree/app.rb"

sh "$watchdog" "$run_dir" 1 1 "printf '%s\\n' '{text}' >> '$tmp/notices'" & pids="$pids $!"
sh "$watchdog" "$run_dir" 1 1 "printf '%s\\n' '{text}' >> '$tmp/notices'" & pids="$pids $!"
wait_for "$run_dir/.stall-one-turn-1"
sleep 3
[ "$(lines 'key=one-turn-1')" -eq 1 ] || fail "two watchdogs gave $(lines 'key=one-turn-1') stall lines for one turn"
[ "$(lines 'key=two-turn-1')" -eq 0 ] || fail "a turn with a fresh file in its worktree has a stall line"
[ "$(lines 'key=run')" -eq 1 ] || fail "two watchdogs gave $(lines 'key=run') run stall lines"
[ "$(grep -c 'slice-one/turn-1' "$tmp/notices")" -eq 1 ] || fail "notify did not run one time for the stalled turn"
for p in $pids; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
pids=''
rm -f "$run_dir"/.stall-* "$run_dir/watchdog.log" "$tmp/notices"

old
sh "$watchdog" "$run_dir" 1 1 "false" & pids=$!
wait_for "$run_dir/watchdog.log"
sleep 3
[ "$(lines 'notify failed.*key=one-turn-1')" -ge 2 ] || fail "a failed notify is not retried: $(cat "$run_dir/watchdog.log")"
kill "$pids"; wait "$pids" 2>/dev/null
pids=''
rm -f "$run_dir"/.stall-* "$run_dir/watchdog.log"

old
sh "$watchdog" "$run_dir" 1 1 "" & pids=$!
wait_for "$run_dir/.stall-run"
sleep 2
kill -0 "$pids" 2>/dev/null || fail "watchdog ended before ended_at"
ledger 2026-12-06T10:00:00Z
i=0
while kill -0 "$pids" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
kill -0 "$pids" 2>/dev/null && fail "watchdog runs after ended_at"
wait "$pids"
status=$?
pids=''
[ "$status" -eq 0 ] || fail "watchdog ended with $status after ended_at"
exit 0
