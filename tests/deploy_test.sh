#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_test: $*" >&2; exit 1; }
filter=$(sed -n "s/^ *jq --arg base \"<base.branch>\" '\(.*\)' <deploy list>\$/\1/p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single newest deploy filter"
run() { printf '{"headBranch":"%s","source":{"branch":"%s"},"status":"%s","conclusion":"%s","updatedAt":"%s"}' "$1" "$1" "$2" "$3" "$4"; }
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
deploy() { printf '{"headBranch":"%s","headSha":"%s","source":{"branch":"%s","sha":"%s"},"status":"%s","conclusion":"%s","updatedAt":"%s"}' "$1" "$2" "$1" "$2" "$3" "$4" "$5"; }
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

source_filter=$(sed -n "/^jq --argjson ci \"<CI list JSON>\" --argjson limit \"<deploy start limit minutes>\" '\$/,/^' <deploy list>\$/p" "$root/skills/ship-features/deploy.md" | sed '1d;$d')
source_filter=${source_filter:-.}
release_sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
main_sha=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
release_ci='{"databaseId":41,"event":"push","headBranch":"release","headSha":"'$release_sha'","status":"completed","conclusion":"success","updatedAt":"2026-12-01T10:00:00Z"}'
workflow_deploy='{"databaseId":42,"event":"workflow_run","headBranch":"main","headSha":"'$main_sha'","status":"completed","conclusion":"success","createdAt":"2026-12-01T10:00:05Z","startedAt":"2026-12-01T10:05:00Z","updatedAt":"2026-12-01T10:06:00Z","eligibleBranches":["release","feature/x"]}'
workflow_production() {
  got=$(printf '[%s]' "$3" | jq -r --arg base release --argjson ci "[$2]" --argjson limit 5 "($source_filter) | ($production_filter)") ||
    fail "the workflow production filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
workflow_production "$release_sha" "$release_ci" "$workflow_deploy" "a release CI deploy recorded on default branch main"
feature_ci=$(printf '%s' "$release_ci" | jq -c '.databaseId += 1 | .headBranch = "feature/x" | .updatedAt = "2026-12-01T10:00:04Z"')
workflow_production none "$feature_ci" "$workflow_deploy" "a workflow deploy triggered by another branch"
workflow_production unverified "$release_ci,$feature_ci" "$workflow_deploy" "two CI runs could both have triggered the deploy"
release_only=$(printf '%s' "$workflow_deploy" | jq -c '.eligibleBranches = ["release"]')
workflow_production "$release_sha" "$release_ci,$feature_ci" "$release_only" "the trigger excludes CI from a feature branch"
unclear_trigger=$(printf '%s' "$workflow_deploy" | jq -c 'del(.eligibleBranches)')
workflow_production unverified "$release_ci" "$unclear_trigger" "the deploy trigger cannot establish its CI workflow"
delayed=$(printf '%s' "$workflow_deploy" | jq -c '.createdAt = "2026-12-01T10:03:00Z"')
workflow_production "$release_sha" "$release_ci" "$delayed" "a deploy created within the configured five-minute window"
workflow_production unverified "" "$workflow_deploy" "the source CI run is missing from the history"
pr_ci=$(printf '%s' "$release_ci" | jq -c '.event = "pull_request"')
workflow_production none "$pr_ci" "$workflow_deploy" "an attributed PR check provides no production evidence"
dispatch=$(printf '%s' "$workflow_deploy" | jq -c --arg sha "$release_sha" '.event = "workflow_dispatch" | .headBranch = "release" | .headSha = $sha')
workflow_production "$release_sha" "" "$dispatch" "a manual deploy dispatched on the base"
unknown=$(printf '%s' "$workflow_deploy" | jq -c '.databaseId = 46 | .createdAt = "2026-12-01T10:15:00Z" | .updatedAt = "2026-12-01T10:16:00Z"')
workflow_production unverified "$release_ci" "$workflow_deploy,$unknown" "a newer unknown deploy supersedes an older known success"
workflow_latest() {
  got=$(printf '[%s]' "$3" | jq -r --arg base release --argjson ci "[$2]" --argjson limit 5 "($source_filter) | ($filter) |
    if . == null then \"none\" elif .source == null then \"unverified\" elif .conclusion == \"success\" then .source.sha else .conclusion end") ||
    fail "the newest workflow deploy filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
workflow_latest "$release_sha" "$release_ci" "$workflow_deploy" "the held merge's newest deploy gets its SHA from release CI"
workflow_latest unverified "$release_ci" "$workflow_deploy,$unknown" "a newer unverified deploy prevents release on older evidence"
tip_sha=cccccccccccccccccccccccccccccccccccccccc
fast_deploy=$(printf '%s' "$workflow_deploy" | jq -c '.startedAt = "2026-12-01T10:00:06Z" | .updatedAt = "2026-12-01T10:00:25Z"')
next_ci=$(printf '%s' "$release_ci" | jq -c --arg sha "$tip_sha" '.databaseId = 43 | .headSha = $sha | .updatedAt = "2026-12-01T10:01:00Z"')
next_deploy=$(printf '%s' "$workflow_deploy" | jq -c '.databaseId = 44 | .createdAt = "2026-12-01T10:01:08Z" | .startedAt = "2026-12-01T10:01:09Z" | .updatedAt = "2026-12-01T10:02:00Z"')
workflow_latest "$tip_sha" "$release_ci,$next_ci" "$next_deploy,$fast_deploy" "sequential deploys inside one start window use separate CI pushes"
feature_pr=$(printf '%s' "$feature_ci" | jq -c '.event = "pull_request"')
workflow_latest "$release_sha" "$release_ci,$feature_pr" "$release_only" "a nearby feature PR is outside the trigger branch filter"
workflow_latest unverified "$release_ci,$feature_pr" "$workflow_deploy" "an admitted PR without a prior child is a real competing CI run"
earlier_pr=$(printf '%s' "$feature_pr" | jq -c '.databaseId = 50 | .updatedAt = "2026-12-01T09:59:55Z"')
pr_child=$(printf '%s' "$workflow_deploy" | jq -c '.databaseId = 51 | .createdAt = "2026-12-01T09:59:58Z" | .startedAt = "2026-12-01T09:59:59Z" | .updatedAt = "2026-12-01T10:07:00Z"')
workflow_latest "$release_sha" "$earlier_pr,$release_ci" "$workflow_deploy,$pr_child" "an admitted PR child is accounted for and its notification leaves production intact"
pr_source=$(printf '[%s]' "$pr_child" | jq -r --argjson ci "[$earlier_pr]" --argjson limit 5 "($source_filter) | first | .source | [.ci_id, .ci_event, .ci_conclusion] | @tsv") || fail "read PR CI attribution"
[ "$pr_source" = "$(printf '50\tpull_request\tsuccess')" ] || fail "a PR child must retain its CI id, event and conclusion"
workflow_latest unverified "$release_ci,$feature_ci" "$workflow_deploy" "a real competing push leaves the deploy unverified"
later_ci=$(printf '%s' "$next_ci" | jq -c '.databaseId = 45 | .headSha = ("d" * 40) | .updatedAt = "2026-12-01T10:07:00Z"')
later_child=$(printf '%s' "$next_deploy" | jq -c '.createdAt = "2026-12-01T10:07:08Z" | .startedAt = "2026-12-01T10:07:09Z" | .updatedAt = "2026-12-01T10:07:25Z"')
later_sha=$(printf '%s' "$later_ci" | jq -er .headSha)
workflow_latest "$later_sha" "$release_ci,$next_ci,$later_ci" "$fast_deploy,$later_child" "an unmatched CI after the first retained child expires before a later deploy"
another_child=$(printf '%s' "$next_deploy" | jq -c '.createdAt = "2026-12-01T10:00:08Z" | .updatedAt = "2026-12-01T10:07:00Z"')
workflow_latest unverified "$release_ci" "$unclear_trigger,$another_child" "a CI push that could belong to an unresolved child cannot prove a later deploy"
unrelated_child=$(printf '%s' "$unclear_trigger" | jq -c '.eligibleBranches = ["feature/x"]')
workflow_latest "$release_sha" "$release_ci" "$unrelated_child,$another_child" "an unresolved child from an incompatible branch cannot reserve release CI"
tied_child=$(printf '%s' "$another_child" | jq -c '.createdAt = "2026-12-01T10:00:05Z"')
workflow_latest unverified "$release_ci" "$workflow_deploy,$tied_child" "children with equal creation times cannot claim a source by ordering"
old_ci=$(printf '%s' "$next_ci" | jq -c '.updatedAt = "2026-12-01T09:50:00Z"')
workflow_latest "$release_sha" "$old_ci,$release_ci" "$workflow_deploy" "a newly enabled deploy workflow matches fresh CI despite an older existing CI run"
workflow_latest unverified "$old_ci" "$workflow_deploy" "an out-of-window CI alone cannot verify a deploy"
failed_source=$(printf '%s' "$next_ci" | jq -c '.conclusion = "failure"')
workflow_latest "$release_sha" "$release_ci,$failed_source" "$fast_deploy,$next_deploy" "a successful notification child of failed CI leaves prior production intact"
failed_ci_result=$(printf '[%s]' "$next_deploy" | jq -r --argjson ci "[$failed_source]" --argjson limit 5 "($source_filter) | first | .source | [.ci_id, .ci_conclusion] | @tsv") || fail "read failed CI attribution"
[ "$failed_ci_result" = "$(printf '43\tfailure')" ] || fail "a failed CI child must retain its CI id and failure conclusion"
tip_ci=$(printf '%s' "$release_ci" | jq -c --arg sha "$tip_sha" '.databaseId = 43 | .headSha = $sha | .updatedAt = "2026-12-01T10:20:00Z"')
tip_deploy=$(printf '%s' "$workflow_deploy" | jq -c '.databaseId = 44 | .createdAt = "2026-12-01T10:20:08Z" | .updatedAt = "2026-12-01T10:21:00Z"')
workflow_latest "$tip_sha" "$release_ci,$tip_ci" "$workflow_deploy,$tip_deploy" "Repair reads the newer deployed base tip through its source CI"
failed_tip=$(printf '%s' "$tip_deploy" | jq -c '.conclusion = "failure"')
workflow_latest failure "$release_ci,$tip_ci" "$workflow_deploy,$failed_tip" "a newer failed deploy prevents release on an older success"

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

base=main
failed_ci_child=$(printf '%s' "$(deploy main fff completed success 2026-12-01T12:00:00Z)" | jq -c '.source.ci_conclusion = "failure"')
expect failure "$failed,$failed_ci_child" "a successful child of failed CI after a failed deploy"
production bbb "$newer,$failed_ci_child" "a successful child of failed CI after a successful deploy"
production none "$failed_ci_child" "only a successful child of failed CI"
cancelled_ci_child=$(printf '%s' "$failed_ci_child" | jq -c '.source.ci_conclusion = "cancelled" | .conclusion = "cancelled"')
expect success "$newer,$cancelled_ci_child" "a cancelled child of cancelled CI after a successful deploy"
unknown_ci_child=$(printf '%s' "$failed_ci_child" | jq -c '.source = null')
production unverified "$newer,$unknown_ci_child" "a newer deploy with unknown source after a successful deploy"

pr_source=$(printf '%s' "$next_ci" | jq -c '.event = "pull_request"')
workflow_production "$release_sha" "$release_ci,$pr_source" "$fast_deploy,$next_deploy" "a successful PR child after verified production on the same branch"
successful_pr_child=$(printf '%s' "$failed_ci_child" | jq -c '.source.ci_event = "pull_request" | .source.ci_conclusion = "success"')
expect failure "$failed,$successful_pr_child" "a successful PR child after a failed deploy"
production bbb "$newer,$successful_pr_child" "a successful PR child after a known direct deploy"
production none "$successful_pr_child" "only a successful PR child"
