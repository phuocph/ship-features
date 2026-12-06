#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
slot="$scripts/slot.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  slot_test: $*" >&2; exit 1; }
new_repo "$tmp/repo"
sd="$tmp/repo/tmp/ship-features"
mkdir -p "$sd"
gd=$(git_dir)
claim run-a sa
claim run-b sb
claim run-c sc

slot_refs() { git --git-dir="$gd" for-each-ref --format='%(refname)' refs/ship-features/slots/; }
slot_owner() { git --git-dir="$gd" cat-file blob "refs/ship-features/slots/$1" | jq -r '.run_id + "/" + .slice_id'; }
clear_slots() { slot_refs | while read -r r; do git --git-dir="$gd" update-ref -d "$r"; done; }
age_slots() {
  slot_refs | while read -r r; do
    o=$(git --git-dir="$gd" cat-file blob "$r" | jq -c '.since_epoch = 0' | git --git-dir="$gd" hash-object -w --stdin)
    git --git-dir="$gd" update-ref "$r" "$o"
  done
}
slices() { printf '{"run_id":"%s","ended_at":null,"slices":%s}\n' "$1" "$2" > "$sd/runs/$1/run.json"; }

i=0
while [ "$i" -lt 20 ]; do
  sh "$slot" acquire "$sd" 2 run-a one sa > "$tmp/1.out" & p1=$!
  sh "$slot" acquire "$sd" 2 run-b two sb > "$tmp/2.out" & p2=$!
  sh "$slot" acquire "$sd" 2 run-c three sc > "$tmp/3.out" & p3=$!
  wait "$p1"; s1=$?
  wait "$p2"; s2=$?
  wait "$p3"; s3=$?
  [ $((s1 + s2 + s3)) -eq 1 ] || fail "round $i: exit statuses $s1 $s2 $s3, two 0 expected"
  [ "$(slot_refs | wc -l | tr -d ' ')" -eq 2 ] || fail "round $i: slot count is not 2"
  seen=''
  for k in 1 2 3; do
    case $k in 1) s=$s1 ;; 2) s=$s2 ;; *) s=$s3 ;; esac
    [ "$s" -eq 0 ] || { [ "$(jq -r .result "$tmp/$k.out")" = full ] || fail "round $i: the loser did not get full"; continue; }
    n=$(jq -r .slot "$tmp/$k.out")
    case " $seen " in *" $n "*) fail "round $i: two acquires returned slot $n" ;; esac
    seen="$seen $n"
    case $k in 1) want=run-a/one ;; 2) want=run-b/two ;; 3) want=run-c/three ;; esac
    [ "$(slot_owner "$n")" = "$want" ] || fail "round $i: slot $n is not owned by $want"
  done
  clear_slots
  i=$((i + 1))
done

i=0
while [ "$i" -lt 20 ]; do
  sh "$slot" acquire "$sd" 3 run-a one sa > "$tmp/1.out" & p1=$!
  sh "$slot" acquire "$sd" 3 run-a one sa > "$tmp/2.out" & p2=$!
  wait "$p1"; s1=$?
  wait "$p2"; s2=$?
  if [ "$s1" -ne 0 ] || [ "$s2" -ne 0 ]; then fail "round $i: same slice acquires exit $s1 and $s2"; fi
  n1=$(jq -r .slot "$tmp/1.out")
  n2=$(jq -r .slot "$tmp/2.out")
  [ "$n1" = "$n2" ] || fail "round $i: one slice got slots $n1 and $n2"
  [ "$(slot_refs | wc -l | tr -d ' ')" -eq 1 ] || fail "round $i: one slice holds $(slot_refs | wc -l | tr -d ' ') slots"
  clear_slots
  i=$((i + 1))
done

sh "$slot" acquire "$sd" 02 run-a one sa > "$tmp/out" || fail "acquire of a free slot"
n=$(jq -r .slot "$tmp/out")
sh "$slot" acquire "$sd" 2 run-a one sa > "$tmp/out" || fail "acquire of an own slot"
[ "$(jq -r .result "$tmp/out")" = held ] || fail "own slot is not held"
[ "$(jq -r .slot "$tmp/out")" = "$n" ] || fail "own slot has another number"
sh "$slot" release "$sd" run-a one other > "$tmp/out"
[ $? -eq 3 ] || fail "release by another session is not fenced"
sh "$slot" release "$sd" run-a one sa > /dev/null || fail "release"
[ -z "$(slot_refs)" ] || fail "release left the slot"

claim run-ended se
claim run-open so
claim run-bad sx
slices run-ended '{"one":{"status":"building"}}'
end_run run-ended
slices run-open '{"two":{"status":"reviewing"},"three":{"status":"approved"}}'
slices run-bad '{"four":{"status":"building"}}'
sh "$slot" acquire "$sd" 4 run-ended one se > /dev/null || fail "acquire for the ended run"
sh "$slot" acquire "$sd" 4 run-open two so > /dev/null || fail "acquire for the slice in flight"
sh "$slot" acquire "$sd" 4 run-open three so > /dev/null || fail "acquire for the approved slice"
sh "$slot" acquire "$sd" 4 run-bad four sx > /dev/null || fail "acquire for the run with a bad ledger"
printf '{"slices":' > "$sd/runs/run-bad/run.json"
sh "$slot" sweep "$sd" > "$tmp/out" || fail "sweep of new slots"
[ "$(jq '[.slots[] | select(.action == "removed")] | length' "$tmp/out")" -eq 0 ] || fail "sweep removed a slot younger than a minute"
age_slots
sh "$slot" sweep "$sd" --check > "$tmp/out" || fail "sweep --check"
[ "$(jq '[.slots[] | select(.action == "would_remove")] | length' "$tmp/out")" -eq 2 ] || fail "sweep --check: $(cat "$tmp/out")"
[ "$(slot_refs | wc -l | tr -d ' ')" -eq 4 ] || fail "sweep --check removed a slot"
sh "$slot" sweep "$sd" > "$tmp/out" || fail "sweep"
[ "$(jq '[.slots[] | select(.action == "removed")] | length' "$tmp/out")" -eq 2 ] || fail "sweep removed the wrong count: $(cat "$tmp/out")"
[ "$(jq -r '.slots[] | select(.owner.run_id == "run-bad") | .state' "$tmp/out")" = unknown ] || fail "a slot with an unreadable ledger is not unknown"
remaining=$(slot_refs | while read -r r; do slot_owner "${r##*/}"; done | sort | tr '\n' ' ')
[ "$remaining" = "run-bad/four run-open/two " ] || fail "sweep kept $remaining"
clear_slots

bad=$(printf 'not json\n' | git --git-dir="$gd" hash-object -w --stdin)
git --git-dir="$gd" update-ref refs/ship-features/slots/1 "$bad"
sh "$slot" sweep "$sd" > "$tmp/out" || fail "sweep with an unreadable owner"
[ "$(jq -r '.slots[0].action' "$tmp/out")" = kept ] || fail "sweep removed a slot with an unreadable owner"
[ -n "$(slot_refs)" ] || fail "the slot with an unreadable owner is gone"
clear_slots

pause="$tmp/pause"
mkdir -p "$pause"
slices run-open '{"two":{"status":"approved"},"three":{"status":"building"}}'
sh "$slot" acquire "$sd" 1 run-open two so > /dev/null || fail "acquire before the paused sweep"
age_slots
: > "$pause/sweep.wait"
SHIP_FEATURES_TEST_PAUSE_DIR=$pause sh "$slot" sweep "$sd" > "$tmp/sweep.out" & ps=$!
wait_for "$pause/sweep.reached"
rm -f "$pause/sweep.wait"
sh "$slot" release "$sd" run-open two so > /dev/null || fail "release during a paused sweep"
sh "$slot" acquire "$sd" 1 run-open three so > /dev/null || fail "acquire during a paused sweep"
: > "$pause/sweep.go"
wait "$ps"
[ "$(slot_owner 1)" = run-open/three ] || fail "a paused sweep removed the slot of the next owner: $(cat "$tmp/sweep.out")"
rm -f "$pause"/*
clear_slots

slices run-open '{"two":{"status":"building"},"three":{"status":"building"}}'
sh "$slot" acquire "$sd" 1 run-open two so > /dev/null || fail "acquire before the paused release"
: > "$pause/release.wait"
SHIP_FEATURES_TEST_PAUSE_DIR=$pause sh "$slot" release "$sd" run-open two so > "$tmp/release.out" & pr=$!
wait_for "$pause/release.reached"
rm -f "$pause/release.wait"
slices run-open '{"two":{"status":"approved"},"three":{"status":"building"}}'
age_slots
sh "$slot" sweep "$sd" > /dev/null || fail "sweep during a paused release"
sh "$slot" acquire "$sd" 1 run-open three so > /dev/null || fail "acquire during a paused release"
: > "$pause/release.go"
wait "$pr"
[ "$(slot_owner 1)" = run-open/three ] || fail "a paused release removed the slot of the next owner: $(cat "$tmp/release.out")"
clear_slots

mkdir -p "$gd/refs/ship-features/slots"
: > "$gd/refs/ship-features/slots/1.lock"
sh "$slot" acquire "$sd" 1 run-a one sa > "$tmp/out"
expect $? 70 "$tmp/out" error "a storage failure of acquire is not exit 70: $(cat "$tmp/out")"
rm -f "$gd/refs/ship-features/slots/1.lock"
exit 0
