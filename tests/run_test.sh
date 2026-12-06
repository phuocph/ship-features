#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
run="$scripts/run.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  run_test: $*" >&2; exit 1; }
new_repo "$tmp/repo"
sd="$tmp/repo/tmp/ship-features"
mkdir -p "$sd"

i=0
while [ "$i" -lt 20 ]; do
  sh "$run" claim "$sd" "r$i" s1 > "$tmp/1.out" & p1=$!
  sh "$run" claim "$sd" "r$i" s2 > "$tmp/2.out" & p2=$!
  wait "$p1"; s1=$?
  wait "$p2"; s2=$?
  [ $((s1 + s2)) -eq 1 ] || fail "round $i: claims exit $s1 and $s2, one 0 expected"
  if [ "$s1" -eq 0 ]; then w=s1; else w=s2; fi
  [ "$(sh "$run" owner "$sd" "r$i" | jq -r .lease.session)" = "$w" ] || fail "round $i: the lease names the loser"
  i=$((i + 1))
done

mkdir -p "$sd/runs/old"
sh "$run" claim "$sd" old s1 > "$tmp/out"
expect $? 1 "$tmp/out" taken "claim of an existing run directory: $(cat "$tmp/out")"
sh "$run" owner "$sd" old > /dev/null && fail "a refused claim made a lease"
rmdir "$sd/runs/old"

sh "$run" claim "$sd" run-a sa > /dev/null || fail "claim run-a"
printf '{"run_id":"run-a","ended_at":null}\n' > "$sd/runs/run-a/next.json"
sh "$run" write "$sd" run-a sa "$sd/runs/run-a/next.json" > "$tmp/out" || fail "write: $(cat "$tmp/out")"
[ "$(jq -r .run_id "$sd/runs/run-a/run.json")" = run-a ] || fail "write did not move the ledger"
printf '[1]\n' > "$sd/runs/run-a/next.json"
sh "$run" write "$sd" run-a sa "$sd/runs/run-a/next.json" > /dev/null
[ $? -eq 65 ] || fail "write of a non object is not exit 65"
printf '{"x":1}\n' > "$tmp/outside.json"
sh "$run" write "$sd" run-a sa "$tmp/outside.json" > /dev/null
[ $? -eq 64 ] || fail "write of a file outside the run directory is not exit 64"
printf '{"x":1}\n' > "$sd/runs/run-a/next.json"
sh "$run" write "$sd" run-a other "$sd/runs/run-a/next.json" > /dev/null
[ $? -eq 3 ] || fail "write by another session is not fenced"

pause="$tmp/pause"
mkdir -p "$pause"
printf '{"run_id":"run-a","v":2}\n' > "$sd/runs/run-a/next.json"
: > "$pause/write.wait"
SHIP_FEATURES_TEST_PAUSE_DIR=$pause sh "$run" write "$sd" run-a sa "$sd/runs/run-a/next.json" > "$tmp/w.out" & pw=$!
wait_for "$pause/write.reached"
rm -f "$pause/write.wait"
sh "$run" takeover "$sd" run-a sb > "$tmp/t.out"
expect $? 1 "$tmp/t.out" busy "takeover during a ledger write: $(cat "$tmp/t.out")"
: > "$pause/write.go"
wait "$pw" || fail "the paused write failed: $(cat "$tmp/w.out")"
[ "$(jq -r .v "$sd/runs/run-a/run.json")" = 2 ] || fail "the paused write did not land"
rm -f "$pause"/*

: > "$pause/takeover.wait"
SHIP_FEATURES_TEST_PAUSE_DIR=$pause sh "$run" takeover "$sd" run-a sb > "$tmp/t.out" & pt=$!
wait_for "$pause/takeover.reached"
rm -f "$pause/takeover.wait"
printf '{"run_id":"run-a","v":3}\n' > "$sd/runs/run-a/next.json"
sh "$run" write "$sd" run-a sa "$sd/runs/run-a/next.json" > /dev/null || fail "write before the takeover lands"
: > "$pause/takeover.go"
wait "$pt" || fail "takeover: $(cat "$tmp/t.out")"
[ "$(sh "$run" owner "$sd" run-a | jq -r .lease.session)" = sb ] || fail "takeover did not move the lease"
printf '{"run_id":"run-a","v":4}\n' > "$sd/runs/run-a/next.json"
sh "$run" write "$sd" run-a sa "$sd/runs/run-a/next.json" > /dev/null
[ $? -eq 3 ] || fail "write by the old session after a takeover is not fenced"
[ "$(jq -r .v "$sd/runs/run-a/run.json")" = 3 ] || fail "a fenced write changed the ledger"
sh "$run" write "$sd" run-a sb "$sd/runs/run-a/next.json" > /dev/null || fail "write by the new session"
rm -f "$pause"/*

gd=$(git_dir)
dead=$(jq -nc '{pid: 999999, start: "x", session: "sb"}' | git --git-dir="$gd" hash-object -w --stdin)
git --git-dir="$gd" update-ref refs/ship-features/writing/run-a "$dead"
sh "$run" takeover "$sd" run-a sc > "$tmp/out" || fail "takeover with a dead writer record: $(cat "$tmp/out")"

git -C "$tmp/repo" worktree add -q "$tmp/wt" -b other 2> /dev/null || fail "worktree add"
sd2="$tmp/wt/tmp/ship-features"
sh "$run" claim "$sd2" run-w sw > /dev/null || fail "claim in the linked worktree"
printf '{"run_id":"run-w","ended_at":null}\n' > "$sd2/runs/run-w/run.json"
sh "$run" claim "$sd" run-w sx > "$tmp/out"
[ $? -eq 1 ] || fail "a run id of a linked worktree can be claimed again from the main checkout"
sh "$scripts/lock.sh" acquire "$sd" merge run-a sc > /dev/null || fail "lock from the main checkout"
sh "$scripts/lock.sh" acquire "$sd2" merge run-w sw > "$tmp/out"
expect $? 1 "$tmp/out" taken "the linked worktree did not see the lock of the main checkout: $(cat "$tmp/out")"
sd3="$tmp/repo/other-state"
sh "$run" claim "$sd3" run-o so > /dev/null || fail "claim in another state directory"
printf '{"run_id":"run-o","ended_at":null}\n' > "$sd3/runs/run-o/run.json"
sh "$scripts/lock.sh" acquire "$sd3" merge run-o so > "$tmp/out"
expect $? 1 "$tmp/out" taken "another state directory did not see the lock: $(cat "$tmp/out")"
sh "$run" list "$sd" > "$tmp/out" || fail "list"
[ "$(jq -r '.runs[] | select(.run_id == "run-w") | .state' "$tmp/out")" = open ] || fail "list does not show the run of the linked worktree"
exit 0
