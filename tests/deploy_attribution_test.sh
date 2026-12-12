#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
doc="$root/skills/ship-features/deploy.md"
fail() { echo "  deploy_attribution_test: $*" >&2; exit 1; }

newest=$(sed -n "s/^ *jq --arg base \"<base.branch>\" '\(.*\)' <deploy list>\$/\1/p" "$doc")
production=$(sed -n "s/^ *jq -r --arg base \"<base.branch>\" '\(.*\)' <deploy list>\$/\1/p" "$doc")
source=$(sed -n "/^jq --argjson ci \"<CI list JSON>\" --argjson limit \"<deploy start limit minutes>\" --argjson preceding \"<preceding deploys JSON>\" '\$/,/^' <deploy list>\$/p" "$doc" | sed '1d;$d')
if [ -z "$newest" ] || [ -z "$production" ] || [ -z "$source" ]; then
  fail "deploy.md is missing an attribution or production filter"
fi

check() {
  got=$(printf '[%s]' "$3" | jq -c --arg base main --argjson ci "[$2]" --argjson limit 5 --argjson preceding '[]' \
    "($source) as \$runs | (\$runs | ($newest)) as \$latest | [(\$runs | ($production)), \$latest.databaseId, \$latest.production_sha]") ||
    fail "the filters failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}

sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
other_sha=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
verified=$(jq -cn --arg sha "$sha" '{databaseId: 21, event: "workflow_dispatch", headBranch: "main", headSha: $sha, status: "completed", conclusion: "success", updatedAt: "2026-12-01T10:00:00Z", production_sha: $sha}')
child=$(jq -cn --arg sha "$other_sha" '{databaseId: 22, event: "workflow_run", headBranch: "main", headSha: $sha, status: "completed", conclusion: "success", createdAt: "2026-12-01T10:02:00Z", updatedAt: "2026-12-01T10:03:00Z", eligibleWorkflows: [7], eligibleBranches: ["main", "feature/one", "feature/two"]}')
first=$(jq -cn --arg sha "$other_sha" '{databaseId: 23, attempt: 1, workflowDatabaseId: 7, configured: true, event: "push", headBranch: "feature/one", headSha: $sha, status: "completed", conclusion: "success", updatedAt: "2026-12-01T10:01:00Z"}')
second=$(printf '%s' "$first" | jq -c '.databaseId = 24 | .headBranch = "feature/two"')
base_push=$(printf '%s' "$first" | jq -c '.databaseId = 25 | .headBranch = "main"')
incomplete_child=$(printf '%s' "$child" | jq -c 'del(.eligibleWorkflows)')

check "[\"$sha\",21,\"$sha\"]" "$first,$second" "$verified,$child" "a newer child with only feature push candidates"
check '["unverified",22,null]' "$first,$base_push" "$verified,$child" "a newer child with a possible base push"
check '["unverified",22,null]' "$first,$second" "$verified,$incomplete_child" "a newer child whose workflow trigger is incomplete"

first_pr=$(printf '%s' "$first" | jq -c '.event = "pull_request"')
second_pr=$(printf '%s' "$second" | jq -c '.event = "pull_request"')
second_child=$(printf '%s' "$child" | jq -c '.databaseId = 26 | .createdAt = "2026-12-01T10:02:30Z" | .updatedAt = "2026-12-01T10:04:00Z"')
check "[\"$sha\",21,\"$sha\"]" "$first_pr,$second_pr" "$verified,$child,$second_child" "two successful notifications from ambiguous feature PR checks"

unproven=$(printf '%s' "$verified" | jq -c 'del(.production_sha)')
different=$(printf '%s' "$verified" | jq -c --arg sha "$other_sha" '.production_sha = $sha')
check '["unverified",21,null]' '' "$unproven" "a green direct deploy with no production proof"
check '["unverified",21,null]' '' "$different" "a green direct deploy with proof for a different commit"
