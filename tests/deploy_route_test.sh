#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_route_test: $*" >&2; exit 1; }
filter=$(sed -n "s/^jq -r --arg m \"<merge_sha>\" --argjson locked \"<locked>\" '\(.*\)' \"<run directory>\/run.json\"\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single route filter of a deploy by command"
a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
b=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
record() { jq -cn --arg m "$1" --argjson s "$2" --argjson r "$3" '{merge_sha: $m, started: $s, result: $r}'; }
expect() {
  got=$(printf '{"deploys":[%s]}' "$2" | jq -r --arg m "$a" --argjson locked false "$filter") || fail "the filter failed on $3"
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
expect 1 "" "no record"
expect 1 "$(record "$b" 1765011600 '"failed"')" "only a record of another merge"
expect 2 "$(record "$a" null null)" "a record that never started"
expect 4 "$(record "$a" 1765011600 null)" "a record that runs"
expect 7 "$(record "$b" 1765011600 '"failed"'),$(record "$a" 1765011600 '"passed"')" "a passed record"
expect 7 "$(record "$a" null '"passed"')" "production already contains a recorded merge whose deploy never started"
expect 8 "$(record "$a" 1765011600 '"failed"')" "a failed record"
expect 8 "$(record "$a" null '"failed"')" "a deploy that failed before its command started"
expect 8 "$(record "$a" 1765011600 '"time_limit"')" "a record that passed its time limit"
route() {
  got=$(printf '{"no_deploy":%s,"deploys":[%s]}' "$2" "$4" | jq -r --arg m "$a" --argjson locked "$3" "$filter") || fail "the filter failed on $5"
  [ "$got" = "$1" ] || fail "$5 gives $got, $1 expected"
}
route 1 false false "" "no record with no_deploy false"
route 0 true true "" "no record for a held merge with no_deploy true"
route 0 true false "$(record "$b" 1765011600 null)" "only a running record of another merge with no_deploy true"
route 2 true true "$(record "$a" null null)" "a record that never started with no_deploy true"
route 4 true true "$(record "$a" 1765011600 null)" "a record that runs with no_deploy true"
route 7 true true "$(record "$a" 1765011600 '"passed"')" "a passed record with no_deploy true"
route 0 true false "$(record "$a" 1765011600 '"failed"')" "an unlocked failed record with no_deploy true"
route 0 true false "$(record "$a" 1765011600 '"time_limit"')" "an unlocked record past its time limit with no_deploy true"
route 8 true true "$(record "$a" 1765011600 '"failed"')" "a held failed deploy still needs Repair with no_deploy true"
route 8 true true "$(record "$a" 1765011600 '"time_limit"')" "a held timed-out deploy still needs Repair with no_deploy true"
route 8 false false "$(record "$a" 1765011600 '"failed"')" "a failed record after a Resume with --deploy"

waits=$(sed -n '/^2\. \*\*Waits\.\*\*/,/^3\. \*\*Finish\.\*\*/p' "$root/skills/ship-features/deploy.md")
before_ci=$(printf '%s\n' "$waits" | sed '/^   - A Resume whose .*records terminal CI repair/,$d')
[ "$before_ci" != "$waits" ] || fail "After the merge has no CI wait fallback"
printf '%s\n' "$before_ci" | grep -q 'For each other record in .deploys. for this .merge_sha., use the same route filter before reading CI again\.' ||
  fail "After the merge reads CI before resuming a recorded local deploy that is pending or passed"

saved_take=$(jq -nc --arg m "$a" '{no_deploy: true, deploys: [], slices: {example: {
  next: ("After the merge: take the deploy lock then check production for " + $m)
}}}') || fail "build a resumed local deploy take with no record"
resumed_route=$(printf '%s\n' "$saved_take" | jq -r --arg m "$a" --argjson locked true "$filter") ||
  fail "apply the current flags to a recovered local deploy lock"
[ "$resumed_route" = 0 ] || fail "a recovered command deploy with no record routes to $resumed_route, expected 0 with --no-deploy"
local_take=$(printf '%s\n' "$before_ci" | sed -n '/Resume with .deploy\.command. and a recorded lock take/p')
printf '%s\n' "$local_take" | grep -q 'Run the route filter.*before following the saved action' ||
  fail "a recovered command deploy lock follows the saved action before applying route 0 with --no-deploy"
printf '%s\n' "$local_take" | grep -q 'On .0., go to \*\*Finish\*\* before a production read or a command\.' ||
  fail "route 0 after recovering a local lock can still read production or deploy"
printf '%s\n' "$before_ci" | grep -Fq 'a lock take before a CI rerun follows **Take**' ||
  fail "a recorded CI rerun lock take no longer follows the saved Take"
