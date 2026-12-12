#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_assignment_test: $*" >&2; exit 1; }

filter=$(sed -n "/^jq --argjson ci \"<CI list JSON>\" --argjson limit \"<deploy start limit minutes>\" --argjson preceding \"<preceding deploys JSON>\" '\$/,/^' <deploy list>\$/p" "$root/skills/ship-features/deploy.md" | sed '1d;$d')
[ -n "$filter" ] || fail "deploy.md has no workflow deploy source filter"

history=$(jq -nc '
  def timestamp: . + ("2026-12-01T10:00:00Z" | fromdateiso8601) | todateiso8601;
  def ci_run: {
    databaseId: .[0], attempt: 1, workflowDatabaseId: 101, configured: true, event: "push",
    headBranch: "release", headSha: (("0" * 40) + (.[0] | tostring))[-40:],
    status: "completed", conclusion: "success", updatedAt: (.[1] | timestamp)
  };
  def deploy: {
    databaseId: .[0], event: "workflow_run", eligibleBranches: ["release"], eligibleWorkflows: [101],
    status: "completed", conclusion: "success", createdAt: (.[1] | timestamp)
  };
  {ci: ([[1,0], [2,5], [3,30]] | map(ci_run)), deploys: ([[11,10], [12,20], [13,35]] | map(deploy))}'
) || fail "build the ambiguous deploy history"

sources() {
  ci=$(printf '%s\n' "$1" | jq -c '.ci') || fail "read the CI history"
  printf '%s\n' "$1" | jq -c --argjson ci "$ci" --argjson limit 5 --argjson preceding '[]' ".deploys | ($filter)"
}

result=$(sources "$history") || fail "attribute the three deploys"
assigned=$(printf '%s\n' "$result" | jq -c '[.[].source.ci_id]') || fail "read exact sources"
[ "$assigned" = '[null,null,3]' ] || fail "CI sources are $assigned, expected [null,null,3] after the first pair consumes both attempts"

possible=$(printf '%s\n' "$result" | jq -c '[.[].possible_sources | map(.ci_id) | sort]') || fail "read possible sources"
[ "$possible" = '[[1,2],[1,2],[3]]' ] || fail "possible CI sources are $possible, expected [[1,2],[1,2],[3]]"

# The second child forces a reassignment even though it shares no candidate with the last child.
different_branches=$(printf '%s\n' "$history" | jq -c '
  .ci[0].headBranch = "feature/x" | .deploys[0].eligibleBranches += ["feature/x"] | .deploys[1].eligibleBranches = ["feature/x"]') ||
  fail "build the history with distinct branch filters"
result=$(sources "$different_branches") || fail "attribute the children with distinct branch filters"
assigned=$(printf '%s\n' "$result" | jq -c '[.[].source.ci_id]') || fail "read reassigned sources"
[ "$assigned" = '[null,1,3]' ] || fail "CI sources are $assigned, expected [null,1,3] after reassigning the first child"

tied=$(printf '%s\n' "$history" | jq -c '.deploys[1].createdAt = .deploys[0].createdAt') || fail "build a tied history"
result=$(sources "$tied") || fail "attribute the children with two tied creation times"
assigned=$(printf '%s\n' "$result" | jq -c '[.[].source.ci_id]') || fail "read the tied sources"
[ "$assigned" = '[null,null,3]' ] || fail "CI sources are $assigned, expected [null,null,3] with the tied pair left ambiguous"

uncertain_sources() {
  checked=$(sources "$1") || fail "attribute $2"
  printf '%s\n' "$checked" | jq -e '.[] | select(.databaseId == 13) | .source == null and .possible_sources == null' > /dev/null ||
    fail "$2 gave evidence for deploy 13"
}

incomplete=$(printf '%s\n' "$history" | jq -c 'del(.deploys[0].eligibleWorkflows)') || fail "build an incomplete history"
uncertain_sources "$incomplete" "an earlier child with unreadable trigger metadata"
inconsistent=$(printf '%s\n' "$history" | jq -c '.deploys += [(.deploys[1] | .databaseId = 14)]') || fail "build an inconsistent history"
uncertain_sources "$inconsistent" "four children for three attempts"
