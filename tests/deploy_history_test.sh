#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_history_test: $*" >&2; exit 1; }

filter=$(sed -n "/^jq --argjson ci \"<CI list JSON>\" --argjson limit \"<deploy start limit minutes>\" --argjson preceding \"<preceding deploys JSON>\" '\$/,/^' <deploy list>\$/p" "$root/skills/ship-features/deploy.md" | sed '1d;$d')
[ -n "$filter" ] || fail "deploy.md has no workflow deploy source filter"

workflow_history() {
  jq -nc --argjson gap "$1" '
  def timestamp: . + ("2026-12-01T10:00:00Z" | fromdateiso8601) | todateiso8601;
  def offset: if $gap and . > 2 then 600 + (. - 3) * 240 else (. - 1) * 240 end;
  def sha: tostring | (("0" * 40) + .)[-40:];
  def ci_run: {
    databaseId: ., attempt: 1, workflowDatabaseId: 101, configured: true, event: "push", headBranch: "release", headSha: sha,
    status: "completed", conclusion: "success", updatedAt: (offset | timestamp)
  };
  def automatic_deploy: {
    databaseId: (. + 1000), event: "workflow_run", headBranch: "main", headSha: (999 | sha),
    status: "completed", conclusion: "success", eligibleBranches: ["release"], eligibleWorkflows: [101],
    createdAt: (offset + 5 | timestamp), updatedAt: (offset + 25 | timestamp)
  };
  ([range(1; 101) | automatic_deploy] + [{
    databaseId: 2000, event: "workflow_dispatch", headBranch: "release", headSha: (2 | sha),
    status: "completed", conclusion: "success",
    createdAt: ((if $gap then 300 else 20 end) | timestamp),
    updatedAt: ((if $gap then 320 else 40 end) | timestamp)
  }] | sort_by(.createdAt) | reverse) as $deploys
  | {ci: ([range(1; 101) | ci_run] | reverse), deploys: $deploys[:100], preceding: $deploys[100:]}'
}

deploy_sources() {
  ci=$(printf '%s\n' "$1" | jq -c '.ci') || fail "read the CI page"
  printf '%s\n' "$1" | jq -c --argjson ci "$ci" --argjson limit 5 --argjson preceding "$2" ".deploys | ($filter)"
}

matched_sources() {
  jq '[.[] | select(.event == "workflow_run" and .source.ci_id == (.databaseId - 1000))] | length'
}

history=$(workflow_history true) || fail "build the workflow history with a gap"

# The dispatch pushes deploy 1001 off the page. CI 1 is still eligible for deploy 1002.
result=$(deploy_sources "$history" '[]') || fail "apply the workflow deploy source filter"
boundary=$(printf '%s\n' "$result" | jq -c '.[] | select(.databaseId == 1002) | .source') || fail "read the first visible deploy"
[ "$boundary" = null ] || fail "the ambiguous first deploy has source $boundary, expected null"

# The next completion comes after both ambiguous CI runs have expired. Subsequent CI runs overlap the window.
recovered=$(printf '%s\n' "$result" | jq -r '.[] | select(.databaseId == 1003) | .source.ci_id') || fail "read the first deploy after the gap"
matched=$(printf '%s\n' "$result" | matched_sources) || fail "count the verified automatic deploys"
[ "$recovered" = 3 ] || fail "the first deploy after the gap has CI $recovered, expected 3 ($matched of 99 automatic deploys verified)"
[ "$matched" = 98 ] || fail "$matched of 99 automatic deploys verified, expected all 98 after the boundary"

# With continuous pushes, the next page supplies the missing child that can account for CI 1.
history=$(workflow_history false) || fail "build the continuous workflow history"
result=$(deploy_sources "$history" '[]') || fail "apply the workflow deploy source filter to the continuous first page"
boundary=$(printf '%s\n' "$result" | jq -c '.[] | select(.databaseId == 1002) | .source') || fail "read the continuous first-page boundary"
[ "$boundary" = null ] || fail "the continuous first-page boundary has source $boundary without the preceding child"
preceding=$(printf '%s\n' "$history" | jq -ce '.preceding | select(map(.databaseId) == [1001])') || fail "read the preceding child from the next page"
result=$(deploy_sources "$history" "$preceding") || fail "apply the workflow deploy source filter with the preceding child"
boundary=$(printf '%s\n' "$result" | jq -r '.[] | select(.databaseId == 1002) | .source.ci_id') || fail "read the retained boundary deploy"
matched=$(printf '%s\n' "$result" | matched_sources) || fail "count the continuous verified automatic deploys"
[ "$boundary" = 2 ] || fail "the retained deploy 1002 has CI $boundary after reading the next page, expected 2 ($matched of 99 automatic deploys verified)"
[ "$matched" = 99 ] || fail "$matched of 99 automatic deploys verified after reading the next page"
printf '%s\n' "$result" | jq -e 'length == 100 and all(.[]; .databaseId != 1001)' >/dev/null ||
  fail "the earlier context row entered the current deploy list"
