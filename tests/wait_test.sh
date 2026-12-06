#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
wait_sh="$scripts/wait.sh"
fake="$skill/adapters/fake.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
pids=''
trap 'exec 2> /dev/null; for p in $pids; do kill "$p" 2> /dev/null; done; rm -rf "$tmp"' EXIT
fail() { echo "  wait_test: $*" >&2; exit 1; }
mkdir -p "$tmp/run" "$tmp/my wt"
now=$(date +%s)
old=$((now - 3600))

sleep 600 & live=$!
pids="$pids $live"
live_line="$live $(start_of "$live")"
sh -c 'exit 0' & dead=$!
wait "$dead"
dead_line="$dead Mon_Jan_1_00:00:00_2001"

p="$tmp/run/t1"
(sleep 2; echo 0 > "$p.exit") &
sh "$wait_sh" "$p" "$now" 20 0 > "$tmp/out"
expect $? 0 "$tmp/out" "done" "an exit file of 0"
[ "$(jq -r .exit "$tmp/out")" = 0 ] || fail "done does not carry the exit status"

p="$tmp/run/t2"
echo 1 > "$p.exit"
sh "$wait_sh" "$p" "$now" 1 0 > "$tmp/out"
expect $? 0 "$tmp/out" "done" "an exit file of 1"
[ "$(jq -r .exit "$tmp/out")" = 1 ] || fail "done does not carry the exit status 1: $(cat "$tmp/out")"

for bad in directory empty word; do
  p="$tmp/run/t2-$bad"
  case $bad in directory) mkdir "$p.exit" ;; empty) printf '' > "$p.exit" ;; word) echo x > "$p.exit" ;; esac
  printf '%s %s\n' "$dead_line" "$dead_line" > "$p.pid"
  sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
  expect $? 2 "$tmp/out" dead "an exit file that is a $bad"
done

(cd "$root" && CDPATH="$root" sh skills/ship-features/scripts/wait.sh "$tmp/run/t2" "$now" 1 0 > "$tmp/out")
expect $? 0 "$tmp/out" "done" "a relative script path with CDPATH"

p="$tmp/run/t3"
echo 143 > "$p.exit"
sh "$wait_sh" "$p" "$now" 1 0 > "$tmp/out"
expect $? 0 "$tmp/out" stopped "an exit file of 143"

p="$tmp/run/t4"
printf '%s %s\n' "$dead_line" "$dead_line" > "$p.pid"
sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
expect $? 2 "$tmp/out" dead "an agent and an adapter that both ended"

p="$tmp/run/t5"
printf '%s %s\n' "$dead_line" "$live_line" > "$p.pid"
sh "$wait_sh" "$p" "$now" 1 0 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a live adapter after its agent ended"

p="$tmp/run/t6"
printf '%s %s\n' "$live" "Mon_Jan_1_00:00:00_2001" > "$p.pid"
sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
expect $? 2 "$tmp/out" dead "a pid whose start time is of another process"

p="$tmp/run/t7"
sh "$wait_sh" "$p" "$now" 1 0 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a new turn without a pid file"
sh "$wait_sh" "$p" $((now - 121)) 5 0 > "$tmp/out"
expect $? 2 "$tmp/out" not_started "no pid file 121 seconds after the start"

p="$tmp/run/t8"
printf 'Continue.\n' > "$tmp/message.md"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send s-1 "$tmp/my wt" "$tmp/message.md" "$p" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait_for "$p.pid"
read -r agent _ < "$p.pid"
pids="$pids $agent"
kill -9 "$adapter"
wait "$adapter" 2> /dev/null
sh "$wait_sh" "$p" "$now" 1 0 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a live agent after its adapter shell died"
kill "$agent"
i=0
while ! gone "$agent" && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
expect $? 2 "$tmp/out" dead "an agent that ended without an exit file"

p="$tmp/run/t9"
printf '%s\n' "$live_line" > "$p.pid"
mkdir -p "$tmp/my wt/sub"
echo x > "$tmp/my wt/sub/file"
find "$tmp/run" "$tmp/my wt" -exec touch -t 202001010000 {} +
sh "$wait_sh" "$p" "$old" 5 1 "$tmp/my wt" > "$tmp/out"
expect $? 2 "$tmp/out" stalled "no change in the worktree and the out files"
sh "$wait_sh" "$p" "$old" 1 0 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "stall minutes 0"
TZ=JST-9 sh "$wait_sh" "$p" "$old" 1 0 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a pid file read under TZ=JST-9"
sh "$wait_sh" "$p" $((now - 30)) 1 1 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a turn younger than the stall minutes"
echo y > "$tmp/my wt/sub/file"
sh "$wait_sh" "$p" "$old" 1 1 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a file of the worktree changed"
find "$tmp/my wt" -exec touch -t 202001010000 {} +
echo line >> "$p.log"
sh "$wait_sh" "$p" "$old" 1 1 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "an out file changed"
find "$tmp/run" -exec touch -t 202001010000 {} +
sh "$wait_sh" "$p" "$old" 1 1 > "$tmp/out"
expect $? 2 "$tmp/out" stalled "no worktree argument"
p="$tmp/run/t[1]"
printf '%s\n' "$live_line" > "$p.pid"
touch -t 202001010000 "$p.pid"
echo line >> "$p.log"
sh "$wait_sh" "$p" "$old" 1 1 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "an out file of a prefix with brackets changed"
p="$tmp/run/t10"
printf '%s\n' "$live_line" > "$p.pid"
echo line > "$p.log"
find "$tmp/run" -exec touch -t 202001010000 {} +
echo '{}' > "$p.review.json"
sh "$wait_sh" "$p" "$old" 1 1 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a new out file with another suffix"

sh -c 'sleep 2 & echo $! > "$1"; exec sleep 600' sh "$tmp/zombie" & parent=$!
pids="$pids $parent"
wait_for "$tmp/zombie"
z=$(cat "$tmp/zombie")
p="$tmp/run/t11"
printf '%s %s %s\n' "$z" "$(start_of "$z")" "$dead_line" > "$p.pid"
sleep 3
sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
expect $? 2 "$tmp/out" dead "an agent that ended and is not reaped"

mkdir -p "$tmp/nops"
printf '#!/bin/sh\nexit 1\n' > "$tmp/nops/ps"
chmod +x "$tmp/nops/ps"
p="$tmp/run/t12"
printf '%s\n' "$live_line" > "$p.pid"
PATH="$tmp/nops:$PATH" sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
expect $? 3 "$tmp/out" unknown "a live agent whose start ps cannot read"
printf '#!/bin/sh\necho S\n' > "$tmp/nops/ps"
PATH="$tmp/nops:$PATH" sh "$wait_sh" "$p" "$now" 5 0 > "$tmp/out"
expect $? 3 "$tmp/out" unknown "a live agent whose state ps reads and whose start it cannot read"

p="$tmp/run/t13" r="$tmp/my wt/report-r1-s1.md"
printf 'REPORT: 3\nSTATUS: pr_open\n' > "$r"
sh "$wait_sh" --report "$r" 2 "$p" "$old" 5 0 "$tmp/my wt" > "$tmp/out"
expect $? 0 "$tmp/out" "done" "a report number above report_seen"
sh "$wait_sh" --report "$r" 3 "$p" "$old" 1 0 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a seen report and no pid file after the start grace"
find "$tmp/my wt" -exec touch -t 202001010000 {} +
sh "$wait_sh" --report "$r" 3 "$p" "$old" 5 1 "$tmp/my wt" > "$tmp/out"
expect $? 2 "$tmp/out" stalled "a seen report and no change in the worktree"
sh "$wait_sh" --report "$r" 3 "$p" "$old" 10 0 "$tmp/my wt" > "$tmp/out" & waiter=$!
sleep 2
printf 'REPORT: 4\n' > "$r"
wait "$waiter"
expect $? 0 "$tmp/out" "done" "a new report while wait.sh runs"
rm "$r"
sh "$wait_sh" --report "$r" 0 "$p" "$old" 1 0 "$tmp/my wt" > "$tmp/out"
expect $? 1 "$tmp/out" timeout "no report file yet"
echo 143 > "$p.exit"
sh "$wait_sh" --report "$r" 0 "$p" "$old" 1 0 "$tmp/my wt" > "$tmp/out"
expect $? 0 "$tmp/out" stopped "a Desktop turn that the stop step ended"

start=$(date +%s)
sh "$wait_sh" "$tmp/run/never" "$start" 2 0 > "$tmp/out"
status=$?
elapsed=$(( $(date +%s) - start ))
expect "$status" 1 "$tmp/out" timeout "a limit of 2 seconds"
if [ "$elapsed" -lt 2 ] || [ "$elapsed" -gt 5 ]; then fail "timeout after $elapsed seconds"; fi

usage_error() {
  sh "$wait_sh" "$@" > /dev/null 2>&1
  [ $? -eq 64 ] || fail "wait.sh $* is not a usage error"
}
usage_error "$p"
usage_error "$p" x 1 0
usage_error "$p" "$now" 1
usage_error "$p" "$now" 1 0 "$tmp/no-such-dir"
usage_error "$p" "$now" 1 0 "$tmp/my wt" extra
usage_error "$p" "$now" 08 0
usage_error --report "$r"
usage_error --report "$r" x "$p" "$now" 1 0
exit 0
