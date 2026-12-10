#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_route_test: $*" >&2; exit 1; }
filter=$(sed -n "s/^jq -r --arg m \"<merge_sha>\" '\(.*\)' \"<run directory>\/run.json\"\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single route filter of a deploy by command"
a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
b=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
record() { jq -cn --arg m "$1" --argjson s "$2" --argjson r "$3" '{merge_sha: $m, started: $s, result: $r}'; }
expect() {
  got=$(printf '{"deploys":[%s]}' "$2" | jq -r --arg m "$a" "$filter") || fail "the filter failed on $3"
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
expect 1 "" "no record"
expect 1 "$(record "$b" 1765011600 '"failed"')" "only a record of another merge"
expect 2 "$(record "$a" null null)" "a record that never started"
expect 4 "$(record "$a" 1765011600 null)" "a record that runs"
expect 7 "$(record "$b" 1765011600 '"failed"'),$(record "$a" 1765011600 '"passed"')" "a passed record"
expect 8 "$(record "$a" 1765011600 '"failed"')" "a failed record"
expect 8 "$(record "$a" 1765011600 '"time_limit"')" "a record that passed its time limit"
route() {
  got=$(printf '{"no_deploy":%s,"deploys":[%s]}' "$2" "$3" | jq -r --arg m "$a" "$filter") || fail "the filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
route 1 false "" "no record with no_deploy false"
route 0 true "" "no record with no_deploy true"
route 0 true "$(record "$b" 1765011600 null)" "only a running record of another merge with no_deploy true"
route 2 true "$(record "$a" null null)" "a record that never started with no_deploy true"
route 4 true "$(record "$a" 1765011600 null)" "a record that runs with no_deploy true"
route 7 true "$(record "$a" 1765011600 '"passed"')" "a passed record with no_deploy true"
route 0 true "$(record "$a" 1765011600 '"failed"')" "a failed record with no_deploy true"
route 0 true "$(record "$a" 1765011600 '"time_limit"')" "a record that passed its time limit with no_deploy true"
route 8 false "$(record "$a" 1765011600 '"failed"')" "a failed record after a Resume with --deploy"
