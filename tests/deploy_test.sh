#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_test: $*" >&2; exit 1; }
filter=$(sed -n "s/^ *jq --arg base \"<base.branch>\" '\(.*\)' <deploy list>\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single newest deploy filter"
run() { printf '{"headBranch":"%s","status":"%s","conclusion":"%s","updatedAt":"%s"}' "$1" "$2" "$3" "$4"; }
expect() {
  got=$(printf '[%s]' "$2" | jq -r --arg base "$base" "$filter | if . == null then \"none\" else .conclusion end") || fail "the filter failed on $3"
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
base=main
failed=$(run main completed failure 2026-12-01T10:00:00Z)
feature=$(run feature/x completed success 2026-12-01T11:00:00Z)
expect failure "$failed,$feature" "a failed base run, then a newer passed run of another branch"
expect failure "$feature,$failed,$(run main completed skipped 2026-12-01T12:00:00Z)" "a failed base run, then a newer skipped base run"
expect failure "$failed,$(run main in_progress '' 2026-12-01T12:00:00Z)" "a failed base run, then an active base run"
expect success "$failed,$(run main completed success 2026-12-01T12:00:00Z),$feature" "a failed base run, then a newer passed base run"
expect failure "$(run main completed failure 2026-12-01T13:00:00Z),$(run main completed success 2026-12-01T12:00:00Z)" "a newer failed base run before an older passed base run"
expect none "$feature" "only a run of another branch"
expect none "" "an empty list"
base=release
expect failure "$(run release completed failure 2026-12-01T10:00:00Z),$(run main completed success 2026-12-01T11:00:00Z)" "a failed run of the base release, then a newer passed run of main"
merge_filter=$(sed -n "s/^jq -r '\(.*\)' <merge deploy list>\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$merge_filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single filter of the deploy of a merge"
state() {
  got=$(printf '[%s]' "$2" | jq -r "$merge_filter") || fail "the merge filter failed on $3"
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
state success "$(run main completed success 2026-12-01T10:00:00Z)" "a passed run of the merge"
state failed "$(run main completed failure 2026-12-01T10:00:00Z)" "a failed run of the merge"
state not_started "" "no run of the merge inside deploy.start_limit_minutes"
state skipped "$(run main completed skipped 2026-12-01T10:00:00Z)" "a skipped run of the merge"
state failed "$(run main completed cancelled 2026-12-01T10:00:00Z)" "a cancelled run of the merge"
state pending "$(run main in_progress '' 2026-12-01T10:00:00Z)" "a run of the merge in progress"
state pending "$(run main pending '' 2026-12-01T10:00:00Z)" "a run of the merge in a concurrency queue"
state success "$(run main completed skipped 2026-12-01T10:00:00Z),$(run main completed success 2026-12-01T11:00:00Z)" "a skipped push run, then a passed dispatch"
state failed "$(run main completed success 2026-12-01T11:00:00Z),$(run main completed failure 2026-12-01T12:00:00Z)" "a passed run, then a failed rerun with a later updatedAt"
state pending "$(run main completed failure 2026-12-01T10:00:00Z),$(run main queued '' 2026-12-01T11:00:00Z)" "a failed run, then a queued dispatch"
production_filter=$(sed -n "s/^ *jq -r --arg base \"<base.branch>\" '\(.*\)' <deploy list>\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$production_filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single filter of the production commit"
deploy() { printf '{"headBranch":"%s","headSha":"%s","status":"%s","conclusion":"%s","updatedAt":"%s"}' "$1" "$2" "$3" "$4" "$5"; }
production() {
  got=$(printf '[%s]' "$2" | jq -r --arg base "$base" "$production_filter") || fail "the production filter failed on $3"
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
base=main
older=$(deploy main aaa completed success 2026-12-01T10:00:00Z)
newer=$(deploy main bbb completed success 2026-12-01T11:00:00Z)
production bbb "$newer,$older" "two passed base runs"
production bbb "$newer,$(deploy main ccc completed failure 2026-12-01T12:00:00Z),$(deploy main ddd completed skipped 2026-12-01T13:00:00Z)" "a passed base run, then a newer failed and a newer skipped base run"
production bbb "$older,$newer,$(deploy feature/x eee completed success 2026-12-01T14:00:00Z)" "a passed base run, then a newer passed run of another branch"
production bbb "$newer,$(deploy main fff in_progress '' 2026-12-01T15:00:00Z)" "a passed base run, then an active base run"
production none "$(deploy main ccc completed failure 2026-12-01T12:00:00Z),$(deploy main ddd completed skipped 2026-12-01T13:00:00Z)" "no passed base run"
production none "" "an empty list"
base=release
production rrr "$(deploy release rrr completed success 2026-12-01T10:00:00Z),$newer" "a passed run of the base release, then a newer passed run of main"

rerun_filter=$(sed -n "s/^ *jq -r --argjson hammer \"<hammer>\" --argjson workflow \"<workflow deploy>\" --argjson locked \"<owned by this pull request>\" --argjson attempt \"<observed attempt>\" '\(.*\)' <fresh CI read>\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$rerun_filter" | grep -c .)" -eq 1 ] || fail "a workflow CI rerun after a manual merge has no lock guard"
rerun_allowed() {
  got=$(printf '%s\n' "$2" | jq -r --argjson hammer "$3" --argjson workflow "$4" --argjson locked "$5" --argjson attempt 1 "$rerun_filter") ||
    fail "the CI rerun filter failed on $6"
  [ "$got" = "$1" ] || fail "$6 gives $got, $1 expected"
}
failed_ci='{"attempt":1,"status":"completed","conclusion":"failure"}'
rerun_allowed false "$failed_ci" true true false "a failed workflow CI run whose pull request does not hold the lock"
rerun_allowed true "$failed_ci" true true true "the same failed attempt with the pull request's lock"
rerun_allowed true "$failed_ci" true false false "a CI rerun that cannot start a workflow deploy"
rerun_allowed false "$failed_ci" false true true "a Resume that turned hammer off"
rerun_allowed false '{"attempt":1,"status":"completed","conclusion":"success"}' true true true "CI passed while the pull request waited for the lock"
rerun_allowed false '{"attempt":1,"status":"in_progress","conclusion":""}' true true true "CI is still running after the lock take"
rerun_allowed false '{"attempt":2,"status":"completed","conclusion":"failure"}' true true true "another attempt already used the rerun"
rerun_allowed false '{"attempt":1,"status":"completed"}' true true true "CI read has no conclusion"
