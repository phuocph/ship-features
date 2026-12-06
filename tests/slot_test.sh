#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
slot="$root/skills/ship-features/scripts/slot.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  slot_test: $*" >&2; exit 1; }
git init -q "$tmp/repo"
sd="$tmp/repo/tmp/ship-features"
mkdir -p "$sd"

i=0
while [ "$i" -lt 20 ]; do
  sh "$slot" acquire "$sd" 2 run-a one > /dev/null & p1=$!
  sh "$slot" acquire "$sd" 2 run-b two > /dev/null & p2=$!
  sh "$slot" acquire "$sd" 2 run-c three > /dev/null & p3=$!
  wait "$p1"; s1=$?
  wait "$p2"; s2=$?
  wait "$p3"; s3=$?
  [ $((s1 + s2 + s3)) -eq 1 ] || fail "round $i: exit statuses $s1 $s2 $s3, two 0 expected"
  [ "$(find "$sd/slots" -mindepth 1 -maxdepth 1 -type f | wc -l | tr -d ' ')" -eq 2 ] || fail "round $i: slot count is not 2"
  rm -rf "$sd/slots"
  i=$((i + 1))
done

sh "$slot" acquire "$sd" 2 run-a one > "$tmp/out" || fail "acquire of a free slot"
n=$(jq -r .slot "$tmp/out")
sh "$slot" acquire "$sd" 2 run-a one > "$tmp/out" || fail "acquire of an own slot"
[ "$(jq -r .result "$tmp/out")" = held ] || fail "own slot is not held"
[ "$(jq -r .slot "$tmp/out")" = "$n" ] || fail "own slot has another number"
sh "$slot" release "$sd" run-a one > /dev/null || fail "release"
[ -e "$sd/slots/$n" ] && fail "release left the slot"

mkdir -p "$sd/runs/run-ended" "$sd/runs/run-open"
printf '{"ended_at":"2026-12-06T10:00:00Z","slices":{"one":{"status":"building"}}}\n' > "$sd/runs/run-ended/run.json"
printf '{"ended_at":null,"slices":{"two":{"status":"reviewing"},"three":{"status":"approved"}}}\n' > "$sd/runs/run-open/run.json"
sh "$slot" acquire "$sd" 3 run-ended one > /dev/null || fail "acquire for the ended run"
sh "$slot" acquire "$sd" 3 run-open two > /dev/null || fail "acquire for the slice in flight"
sh "$slot" acquire "$sd" 3 run-open three > /dev/null || fail "acquire for the approved slice"
sh "$slot" sweep "$sd" > "$tmp/out" || fail "sweep of new slots"
[ "$(jq '.removed | length' "$tmp/out")" -eq 0 ] || fail "sweep removed a slot younger than a minute"
for dir in "$sd"/slots/*; do touch -t 202601010000 "$dir"; done
sh "$slot" sweep "$sd" > "$tmp/out" || fail "sweep"
[ "$(jq '.removed | length' "$tmp/out")" -eq 2 ] || fail "sweep removed $(jq '.removed | length' "$tmp/out") slots, 2 expected"
remaining=$(cat "$sd"/slots/* | jq -sr 'map(.run_id + "/" + .slice_id) | join(" ")')
[ "$remaining" = "run-open/two" ] || fail "sweep kept $remaining"
rm -f "$sd"/slots/*
mkdir "$sd/slots/1"
sh "$slot" acquire "$sd" 2 run-a one > /dev/null 2>&1 && fail "acquire with a directory at a slot path passed"
[ -z "$(ls -A "$sd/slots/1")" ] || fail "acquire wrote into a directory at a slot path"
for f in "$sd"/slots/.* "$sd"/slots/*; do
  case ${f##*/} in .|..|1) ;; *) [ -e "$f" ] && fail "acquire left $f" ;; esac
done
exit 0
