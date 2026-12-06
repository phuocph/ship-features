#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
lock="$scripts/lock.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  lock_test: $*" >&2; exit 1; }
new_repo "$tmp/repo"
sd="$tmp/repo/tmp/ship-features"
mkdir -p "$sd"
claim run-a sa
claim run-b sb
claim run-c sc

owner() { sh "$lock" status "$sd" merge | jq -r '.owner.run_id // "none"'; }

i=0
while [ "$i" -lt 50 ]; do
  sh "$lock" acquire "$sd" merge run-a sa > "$tmp/a.out" & pa=$!
  sh "$lock" acquire "$sd" merge run-b sb > "$tmp/b.out" & pb=$!
  wait "$pa"; sa=$?
  wait "$pb"; sb=$?
  [ $((sa + sb)) -eq 1 ] || fail "round $i: exit statuses $sa and $sb, one 0 expected. run-a printed $(cat "$tmp/a.out"). run-b printed $(cat "$tmp/b.out")"
  if [ "$sa" -eq 0 ]; then winner=run-a; s=sa; else winner=run-b; s=sb; fi
  [ "$(owner)" = "$winner" ] || fail "round $i: the lock names another run"
  sh "$lock" release "$sd" merge "$winner" "$s" > /dev/null || fail "round $i: release"
  i=$((i + 1))
done

sh "$lock" acquire "$sd" merge run-a sa > /dev/null || fail "acquire of a free lock"
sh "$lock" acquire "$sd" merge run-a sa > "$tmp/out" || fail "acquire of an own lock"
[ "$(jq -r .result "$tmp/out")" = held ] || fail "own lock is not held"
sh "$lock" acquire "$sd" merge run-b sb > "$tmp/out"
[ $? -eq 1 ] || fail "acquire of a taken lock is not exit 1"
[ "$(jq -r .owner.run_id "$tmp/out")" = run-a ] || fail "taken lock does not name its owner"
sh "$lock" release "$sd" merge run-b sb > "$tmp/out"
expect $? 1 "$tmp/out" not_owner "release by another run"
[ "$(owner)" = run-a ] || fail "release by another run removed the lock"

sh "$lock" release "$sd" merge run-a wrong-session > "$tmp/out"
expect $? 3 "$tmp/out" fenced "release with another session is not fenced"
sh "$scripts/run.sh" takeover "$sd" run-a sa2 > /dev/null || fail "takeover"
sh "$lock" release "$sd" merge run-a sa > "$tmp/out"
[ $? -eq 3 ] || fail "release by the old session after a takeover is not fenced"
[ "$(owner)" = run-a ] || fail "a fenced release removed the lock"
sh "$lock" acquire "$sd" merge run-a sa > /dev/null
[ $? -eq 3 ] || fail "acquire by the old session after a takeover is not fenced"

sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .state "$tmp/out")" = live ] || fail "lock of an open run is not live"
sh "$lock" break "$sd" merge > "$tmp/out" && fail "break of a lock of an open run passed"
[ "$(jq -r .result "$tmp/out")" = refused ] || fail "break did not refuse"

printf '{"run_id":' > "$sd/runs/run-a/run.json"
sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .state "$tmp/out")" = unknown ] || fail "lock with an unreadable ledger is not unknown"
sh "$lock" break "$sd" merge > /dev/null && fail "break with an unreadable ledger passed"
[ "$(owner)" = run-a ] || fail "break with an unreadable ledger removed the lock"

end_run run-a
sh "$lock" status "$sd" merge > "$tmp/out"
[ "$(jq -r .stale "$tmp/out")" = true ] || fail "lock of an ended run is not stale"
sh "$lock" break "$sd" merge > "$tmp/out" || fail "break of a stale lock failed"
[ "$(jq -r .result "$tmp/out")" = broken ] || fail "break result"
[ "$(owner)" = none ] || fail "break left the stale lock"

gd=$(git_dir)
bad=$(printf 'not json\n' | git --git-dir="$gd" hash-object -w --stdin)
git --git-dir="$gd" update-ref refs/ship-features/locks/merge "$bad"
sh "$lock" break "$sd" merge > "$tmp/out" && fail "break of a lock with an unreadable owner passed"
[ "$(jq -r .state "$tmp/out")" = unknown ] || fail "a lock with an unreadable owner is not unknown"
git --git-dir="$gd" update-ref -d refs/ship-features/locks/merge

sh "$lock" acquire "$sd" merge run-c sc > /dev/null || fail "acquire by run-c"
rm -rf "$sd/runs/run-c"
[ "$(sh "$lock" status "$sd" merge | jq -r .stale)" = true ] || fail "lock of a run without a ledger is not stale"
mkdir -p "$sd/runs/run-c"
printf '{"run_id":"run-c","ended_at":null,"slices":{}}\n' > "$sd/runs/run-c/run.json"
sh "$lock" release "$sd" merge run-c sc > /dev/null || fail "release by the owner"
[ "$(owner)" = none ] || fail "release left the lock"

sh "$scripts/run.sh" claim "$sd" run-p sp > /dev/null || fail "claim run-p"
sh "$lock" acquire "$sd" merge run-p sp > /dev/null || fail "acquire in preflight"
[ "$(sh "$lock" status "$sd" merge | jq -r .state)" = unknown ] || fail "a lock of a run without a ledger yet is not unknown"
sh "$lock" break "$sd" merge > /dev/null && fail "break of a lock of a run in preflight passed"
sh "$lock" release "$sd" merge run-p sp > /dev/null || fail "release by run-p"

claim run-d sd1
claim run-e se
sh "$lock" acquire "$sd" merge run-d sd1 > /dev/null || fail "acquire by run-d"
end_run run-d
pause="$tmp/pause"
mkdir -p "$pause"
: > "$pause/release.wait"
SHIP_FEATURES_TEST_PAUSE_DIR=$pause sh "$lock" release "$sd" merge run-d sd1 > "$tmp/release.out" & pr=$!
wait_for "$pause/release.reached"
rm -f "$pause/release.wait"
sh "$lock" break "$sd" merge > /dev/null || fail "break during a paused release"
sh "$lock" acquire "$sd" merge run-e se > /dev/null || fail "acquire during a paused release"
: > "$pause/release.go"
wait "$pr"
[ "$(owner)" = run-e ] || fail "a paused release removed the lock of the next owner. It printed $(cat "$tmp/release.out")"
sh "$lock" release "$sd" merge run-e se > /dev/null || fail "release by run-e"

claim run-f sf
i=0
while [ "$i" -lt 30 ]; do
  sh "$scripts/run.sh" claim "$sd" "old-$i" "so$i" > /dev/null || fail "claim old-$i"
  printf '{"ended_at":null,"slices":{}}\n' > "$sd/runs/old-$i/run.json"
  sh "$lock" acquire "$sd" merge "old-$i" "so$i" > /dev/null || fail "round $i: acquire of the old lock"
  end_run "old-$i"
  sh "$lock" break "$sd" merge > "$tmp/b1.out" & p1=$!
  sh "$lock" break "$sd" merge > "$tmp/b2.out" & p2=$!
  sh "$lock" acquire "$sd" merge run-f sf > "$tmp/new.out" & p3=$!
  wait "$p1"
  wait "$p2"
  wait "$p3"; s3=$?
  broken=$(cat "$tmp/b1.out" "$tmp/b2.out" | jq -s 'map(select(.result == "broken")) | length')
  [ "$broken" -eq 1 ] || fail "round $i: $broken breaks removed the stale lock, 1 expected. $(cat "$tmp/b1.out" "$tmp/b2.out")"
  if [ "$s3" -eq 0 ]; then
    [ "$(owner)" = run-f ] || fail "round $i: a break removed the new lock. $(cat "$tmp/b1.out" "$tmp/b2.out")"
    sh "$lock" release "$sd" merge run-f sf > /dev/null || fail "round $i: release"
  fi
  i=$((i + 1))
done

mkdir -p "$gd/refs/ship-features/locks"
: > "$gd/refs/ship-features/locks/merge.lock"
sh "$lock" acquire "$sd" merge run-f sf > "$tmp/out"
expect $? 70 "$tmp/out" error "a storage failure of acquire is not exit 70: $(cat "$tmp/out")"
rm -f "$gd/refs/ship-features/locks/merge.lock"
sh "$lock" acquire "$sd" merge run-f sf > /dev/null || fail "acquire after the storage failure"
: > "$gd/refs/ship-features/locks/merge.lock"
sh "$lock" release "$sd" merge run-f sf > "$tmp/out"
[ $? -eq 70 ] || fail "a storage failure of release is not exit 70: $(cat "$tmp/out")"
rm -f "$gd/refs/ship-features/locks/merge.lock"
[ "$(owner)" = run-f ] || fail "a failed release removed the lock"
exit 0
