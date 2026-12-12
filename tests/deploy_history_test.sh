#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_history_test: $*" >&2; exit 1; }

filter=$(sed -n "/^jq --argjson ci \"<CI list JSON>\" --argjson limit \"<deploy start limit minutes>\" '\$/,/^' <deploy list>\$/p" "$root/skills/ship-features/deploy.md" | sed '1d;$d')
[ -n "$filter" ] || fail "deploy.md has no workflow deploy source filter"

history=$(jq -nc '
  def timestamp: . + ("2026-12-01T10:00:00Z" | fromdateiso8601) | todateiso8601;
  def offset: if . <= 2 then (. - 1) * 240 else 600 + (. - 3) * 240 end;
  def sha: tostring | (("0" * 40) + .)[-40:];
  def ci_run: {
    databaseId: ., event: "push", headBranch: "release", headSha: sha,
    status: "completed", conclusion: "success", updatedAt: (offset | timestamp)
  };
  def automatic_deploy: {
    databaseId: (. + 1000), event: "workflow_run", headBranch: "main", headSha: (999 | sha),
    status: "completed", conclusion: "success", eligibleBranches: ["release"],
    createdAt: (offset + 5 | timestamp), updatedAt: (offset + 25 | timestamp)
  };
  {
    ci: [range(1; 101) | ci_run] | reverse,
    deploys: ([range(1; 101) | automatic_deploy] + [{
      databaseId: 2000, event: "workflow_dispatch", headBranch: "release", headSha: (2 | sha),
      status: "completed", conclusion: "success", createdAt: (300 | timestamp), updatedAt: (320 | timestamp)
    }] | sort_by(.createdAt) | reverse | .[:100])
  }') || fail "build the two workflow history pages"

# The dispatch pushes deploy 1001 off the page. CI 1 is still eligible for deploy 1002.
ci=$(printf '%s\n' "$history" | jq -c '.ci') || fail "read the CI page"
result=$(printf '%s\n' "$history" | jq -c --argjson ci "$ci" --argjson limit 5 ".deploys | ($filter)") || fail "apply the workflow deploy source filter"
boundary=$(printf '%s\n' "$result" | jq -c '.[] | select(.databaseId == 1002) | .source') || fail "read the first visible deploy"
[ "$boundary" = null ] || fail "the ambiguous first deploy has source $boundary, expected null"

# The next completion comes after both ambiguous CI runs have expired. Subsequent CI runs overlap the window.
recovered=$(printf '%s\n' "$result" | jq -r '.[] | select(.databaseId == 1003) | .source.ci_id') || fail "read the first deploy after the gap"
matched=$(printf '%s\n' "$result" | jq '[.[] | select(.event == "workflow_run" and .source.ci_id == (.databaseId - 1000))] | length') || fail "count the verified automatic deploys"
[ "$recovered" = 3 ] || fail "the first deploy after the gap has CI $recovered, expected 3 ($matched of 99 automatic deploys verified)"
[ "$matched" = 98 ] || fail "$matched of 99 automatic deploys verified, expected all 98 after the boundary"
