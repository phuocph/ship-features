#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
lock="$root/skills/ship-features/scripts/merge-lock.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  merge_lock_test: $*" >&2; exit 1; }

repo="$tmp/main checkout"
left="$tmp/left checkout"
right="$tmp/right checkout"
clone="$tmp/another clone"
left_run=20261206-0930-a3f1c2d4
right_run=20261206-0930-a3f1c2d5
left_ledger="$repo/state left \$ data/runs/$left_run/run.json"
right_ledger="$repo/state right/runs/$right_run/run.json"
ref=refs/ship-features/merge-lock
out="$tmp/out"

if ! {
  git init -q -b main "$repo" &&
    git -C "$repo" config user.name test &&
    git -C "$repo" config user.email test@example.com &&
    git -C "$repo" config core.hooksPath /dev/null &&
    git -C "$repo" commit -q --allow-empty -m base &&
    git -C "$repo" worktree add -q --detach "$left" HEAD &&
    git -C "$repo" worktree add -q --detach "$right" HEAD
}; then fail "create test worktrees"; fi

write_ledger() {
  file=$1
  mkdir -p "$(dirname "$file")" || fail "create fixture state directory for $file"
  jq -n --arg id "$2" --argjson session "$3" --arg updated "$4" --argjson ended "$5" \
    '{run_id: $id, ended_at: $ended, orchestrator: {session_id: $session, updated_at: $updated}}' > "$file.tmp" || fail "write fixture ledger $file"
  mv "$file.tmp" "$file" || fail "publish fixture ledger $file"
}

check() {
  code=$1 result=$2
  shift 2
  sh "$lock" "$@" > "$out" 2> "$tmp/err"
  status=$?
  if [ "$status" -ne "$code" ]; then cat "$tmp/err" >&2; fi
  expect "$status" "$code" "$out" "$result" "$*"
}

field() {
  value=$(jq -r "$1" "$out") || fail "read $1: $(cat "$out")"
  [ "$value" = "$2" ] || fail "$1 is '$value', wanted '$2': $(cat "$out")"
}

now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
old=2000-01-01T00:00:00Z
left_session='"left-session"'
right_session=null
write_ledger "$left_ledger" "$left_run" "$left_session" "$now" null
write_ledger "$right_ledger" "$right_run" "$right_session" "$now" null

check 0 free status "$left" 20
field .oid ''
check 0 free status "$right" 20
field .oid ''

sh "$lock" acquire "$left" "$left_ledger" left-slice 11 '' > "$tmp/left" & left_pid=$!
sh "$lock" acquire "$right" "$right_ledger" right-slice 22 '' > "$tmp/right" & right_pid=$!
wait "$left_pid"; left_exit=$?
wait "$right_pid"; right_exit=$?
if [ "$(jq -r .result "$tmp/left")" = acquired ]; then
  expect "$left_exit" 0 "$tmp/left" acquired "left contender"
  expect "$right_exit" 0 "$tmp/right" changed "right contender"
  winner=$left winner_out="$tmp/left" winner_ledger=$left_ledger
  winner_run=$left_run winner_session=$left_session winner_slice=left-slice winner_pr=11
  loser=$right loser_ledger=$right_ledger loser_slice=right-slice loser_pr=22
else
  expect "$right_exit" 0 "$tmp/right" acquired "right contender"
  expect "$left_exit" 0 "$tmp/left" changed "left contender"
  winner=$right winner_out="$tmp/right" winner_ledger=$right_ledger
  winner_run=$right_run winner_session=$right_session winner_slice=right-slice winner_pr=22
  loser=$left loser_ledger=$left_ledger loser_slice=left-slice loser_pr=11
fi

held_oid=$(jq -er .oid "$winner_out") || fail "read acquired object id"
check 0 held status "$loser" 20
field .oid "$held_oid"
field .health active
field .owner.run_id "$winner_run"
field .owner.slice "$winner_slice"
field .owner.pr "$winner_pr"
field .owner.ledger "$winner_ledger"
jq -e --argjson session "$winner_session" '.owner | has("session_id") and .session_id == $session and (.acquired_at | fromdateiso8601 > 0)' "$out" > /dev/null ||
  fail "missing owner session or timestamp: $(cat "$out")"
check 0 held status "$repo" 20
field .oid "$held_oid"

git clone -q --local "$repo" "$clone" || fail "create a separate clone"
check 0 free status "$clone" 20
field .oid ''

check 70 error release "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" "$held_oid"
check 70 error release "$winner" "$winner_ledger" "$winner_slice" "$loser_pr" "$held_oid"
check 0 held status "$loser" 20
field .oid "$held_oid"

write_ledger "$winner_ledger" "$winner_run" "$winner_session" "$old" null
check 0 held status "$loser" 20
field .oid "$held_oid"
field .health stalled

write_ledger "$winner_ledger" "$winner_run" "$winner_session" "$now" "\"$now\""
check 0 held status "$loser" 20
field .oid "$held_oid"
field .health ended

write_ledger "$winner_ledger" "$winner_run" '"resumed-session"' "$now" null
check 0 held status "$winner" 20
field .oid "$held_oid"
field .health active
check 0 released release "$winner" "$winner_ledger" "$winner_slice" "$winner_pr" "$held_oid"
check 0 free status "$loser" 20
free_oid=$(jq -er '.oid | select(length > 0)' "$out") || fail "release did not record a free generation"
check 0 changed acquire "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" ''
check 0 free status "$loser" 20
field .oid "$free_oid"

mkdir "$tmp/bin" || fail "create test clock directory"
cat > "$tmp/bin/date" <<'EOF' || fail "write the test clock"
#!/bin/sh
printf '%s\n' "$LOCK_TEST_TIME"
EOF
chmod +x "$tmp/bin/date" || fail "make the test clock executable"
LOCK_TEST_TIME=$old PATH="$tmp/bin:$PATH" check 0 acquired acquire "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" "$free_oid"
field .owner.acquired_at "$old"
next_oid=$(jq -er .oid "$out") || fail "read the next owner object id"
check 0 changed release "$winner" "$winner_ledger" "$winner_slice" "$winner_pr" "$held_oid"
check 0 held status "$winner" 20
field .oid "$next_oid"
field .owner.ledger "$loser_ledger"

check 0 released release "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" "$next_oid"
check 0 free status "$winner" 20
next_free=$(jq -er '.oid | select(length > 0)' "$out") || fail "read the next free generation"
[ "$next_free" != "$free_oid" ] || fail "two releases have the same generation"
check 0 changed acquire "$winner" "$winner_ledger" "$winner_slice" "$winner_pr" "$free_oid"

LOCK_TEST_TIME=$old PATH="$tmp/bin:$PATH" check 0 acquired acquire "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" "$next_free"
field .owner.acquired_at "$old"
same_second_oid=$(jq -er .oid "$out") || fail "read the same-second owner object id"
[ "$same_second_oid" != "$next_oid" ] || fail "same-second acquisitions by the same owner have the same object id"
check 0 changed release "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" "$next_oid"
check 0 held status "$loser" 20
field .oid "$same_second_oid"
field .health active
mv "$loser_ledger" "$tmp/hidden ledger" || fail "hide the holder ledger"
check 0 held status "$winner" 20
field .oid "$same_second_oid"
field .health stalled
mv "$tmp/hidden ledger" "$loser_ledger" || fail "restore the holder ledger"
check 0 released release "$loser" "$loser_ledger" "$loser_slice" "$loser_pr" "$same_second_oid"
check 0 free status "$loser" 20
last_free=$(jq -er '.oid | select(length > 0)' "$out") || fail "read the final free generation"

bad_oid=$(printf '%s\n' broken | git -C "$repo" hash-object -w --stdin) || fail "write an unreadable lock record"
git -C "$repo" update-ref "$ref" "$bad_oid" "$last_free" || fail "publish an unreadable lock record"
check 70 error status "$left" 20
check 70 error acquire "$left" "$left_ledger" left-slice 11 "$bad_oid"
[ "$(git -C "$repo" rev-parse "$ref")" = "$bad_oid" ] || fail "a failed read changed the lock ref"
exit 0
