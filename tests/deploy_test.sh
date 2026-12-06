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
