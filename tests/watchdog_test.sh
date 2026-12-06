#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
watchdog="$root/skills/ship-features/scripts/watchdog.sh"
tmp=$(mktemp -d)
pid=''
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$tmp"' EXIT
fail() { echo "  watchdog_test: $*" >&2; exit 1; }
git init -q "$tmp/repo"
run_dir="$tmp/repo/tmp/ship-features/runs/20261206-0930-a3f1"
worktree="$tmp/work tree"
mkdir -p "$run_dir/slice-one" "$worktree"
jq -n --arg w "$worktree" '{run_id: "20261206-0930-a3f1", ended_at: null, slices: {one: {status: "building", worktree: $w}}}' > "$run_dir/run.json"
echo note > "$run_dir/slice-one/turn-1.log"
echo code > "$worktree/app.rb"
find "$run_dir" "$worktree" -type f -exec touch -t 202601010000 {} +

sh "$watchdog" "$run_dir" 1 1 "printf '%s\\n' '{text}' >> '$tmp/notices'" &
pid=$!
sleep 4
[ -f "$run_dir/watchdog.log" ] || fail "no stall line"
[ "$(wc -l < "$run_dir/watchdog.log" | tr -d ' ')" -eq 1 ] || fail "stall lines: $(wc -l < "$run_dir/watchdog.log")"
grep -q 'run=20261206-0930-a3f1' "$run_dir/watchdog.log" || fail "stall line has no run id"
[ "$(wc -l < "$tmp/notices" | tr -d ' ')" -eq 1 ] || fail "notify command did not run one time"
grep -q '20261206-0930-a3f1' "$tmp/notices" || fail "notice has no run id"

echo change > "$worktree/app.rb"
touch -t 202601010000 "$run_dir/run.json"
sleep 2
rm -f "$run_dir/watchdog.log"
touch -t 202601010000 "$worktree/app.rb"
sleep 3
[ "$(wc -l < "$run_dir/watchdog.log" | tr -d ' ')" -eq 1 ] || fail "no new stall line after a change and a new stall"

jq '.ended_at = "2026-12-06T10:00:00Z"' "$run_dir/run.json" > "$run_dir/run.json.tmp" && mv "$run_dir/run.json.tmp" "$run_dir/run.json"
i=0
while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 5 ]; do sleep 1; i=$((i + 1)); done
kill -0 "$pid" 2>/dev/null && fail "watchdog runs after ended_at"
pid=''
exit 0
