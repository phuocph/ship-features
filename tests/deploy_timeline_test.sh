#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
doc="$root/skills/ship-features/deploy.md"
filter=$(sed -n "/^jq --arg base \"<base.branch>\" --argjson deployment \"<current deployment JSON>\" '\$/,/^' <production deploy list>\$/p" "$doc" | sed '1d;$d')
[ -n "$filter" ] || exit 1

old_sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
new_sha=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
repair='{"id":21,"reported_by_deploy":true,"state":"success","sha":"'$old_sha'","created_at":"2026-12-01T09:00:00Z","status_at":"2026-12-01T10:00:00Z"}'
publish=$(jq -nc --arg sha "$new_sha" '{databaseId: 22, status: "completed", conclusion: "success",
  source: {branch: "release", sha: $sha}, updatedAt: "2026-12-01T10:03:00Z",
  production_at: ("2026-12-01T10:01:00Z" | fromdateiso8601), production_sha: $sha}')
status=0
check() {
  got=$(printf '[%s]\n' "$2" | jq -r --arg base release --argjson deployment "$3" \
    "($filter) | [(.sha // .result), (.run.databaseId // .deployment.id // 0)] | @tsv") || exit 1
  expected=$(printf '%s\t%s' "$1" "$4")
  if [ "$got" != "$expected" ]; then
    printf '  deploy_timeline_test: %s gives %s, expected %s\n' "$5" "$got" "$expected" >&2
    status=1
  fi
}

check "$new_sha" "$publish" "$repair" 22 "a job publish after an older manual repair status"
failed=$(printf '%s\n' "$publish" | jq -c 'del(.production_sha) | .production_failed = true | .conclusion = "failure"')
check failed "$failed" "$repair" 22 "the preflight deploy failure of an advanced base after a successful repair"
rollback=$(printf '%s\n' "$repair" | jq -c '.status_at = "2026-12-01T10:02:00Z"')
check "$old_sha" "$publish" "$rollback" 21 "a rollback after the publish and before its later notification"
failure_status=$(printf '%s\n' "$rollback" | jq -c '.state = "failure"')
check failed "$publish" "$failure_status" 21 "a later authoritative deployment failure"
pending_status=$(printf '%s\n' "$rollback" | jq -c '.state = "in_progress"')
check unverified "$publish" "$pending_status" 21 "a later pending authoritative deployment"
unknown=$(printf '%s\n' "$publish" | jq -c 'del(.production_at, .production_sha)')
check unverified "$unknown" "$rollback" 22 "a later possible production change whose publication is unreadable"
unattributed=$(printf '%s\n' "$publish" | jq -c 'del(.source, .production_sha)')
current_status=$(printf '%s\n' "$rollback" | jq -c --arg sha "$new_sha" '.sha = $sha')
check "$new_sha" "$unattributed" "$current_status" 21 "a status after a publish whose CI source is ambiguous"
same_time=$(printf '%s\n' "$current_status" | jq -c '.status_at = "2026-12-01T10:01:00Z"')
check "$new_sha" "$publish" "$same_time" 21 "a publish and a deployment status that agree at the same time"
untimed=$(printf '%s\n' "$current_status" | jq -c 'del(.status_at)')
check unverified "$publish" "$untimed" 21 "an authoritative status without an event time"

proof_filter=$(sed -n "/^jq --argjson jobs \"<attempt jobs JSON>\" --argjson evidence \"<production evidence JSON>\" '\$/,/^' <deploy run>\$/p" "$doc" | sed '1d;$d')
[ -n "$proof_filter" ] || exit 1
job_url=https://github.com/example/project/actions/runs/22/job/100
job_rows=$(jq -nc --arg url "$job_url" '{no_change: false,
  jobs: [{name: "Deploy", html_url: $url, status: "completed", conclusion: "success",
    steps: [{name: "Publish", status: "completed", conclusion: "success", completed_at: "2026-12-01T10:01:00.250Z"}]}]}')
ambiguous_publish=$(printf '%s\n' "$publish" | jq -c --argjson jobs "$job_rows" \
  --argjson evidence '{"job":"Deploy","step":"Publish"}' --arg pr_sha "$old_sha" \
  ".possible_sources = [.source + {ci_event: \"push\", ci_configured: true, ci_conclusion: \"success\"},
    {branch: \"release\", sha: \$pr_sha, ci_event: \"pull_request\"}] | del(.source) | ($proof_filter)")
inside_step=$(printf '%s\n' "$same_time" | jq -c --arg url "$job_url" '.production_job_url = $url')
check "$new_sha" "$ambiguous_publish" "$inside_step" 21 "a status emitted by an ambiguous publish before its own step completes"
later_publish=$(printf '%s\n' "$publish" | jq -c --arg sha "$old_sha" '.databaseId = 23 | .source.sha = $sha |
  .production_at += 60 | .production_sha = $sha')
check "$old_sha" "$ambiguous_publish,$later_publish" "$inside_step" 23 "a distinct production action after the recorded publish"
later_failure=$(printf '%s\n' "$later_publish" | jq -c 'del(.production_sha) | .production_failed = true')
check failed "$ambiguous_publish,$later_failure" "$inside_step" 23 "a distinct production failure after the recorded publish"
other_attempt=$(printf '%s\n' "$inside_step" | jq -c '.production_job_url |= sub("/100$"; "/99")')
check unverified "$ambiguous_publish" "$other_attempt" 22 "a status linked to another execution of the same workflow"
conflicting_publish=$(printf '%s\n' "$ambiguous_publish" | jq -c '.possible_sources[1].ci_event = "push"')
check unverified "$conflicting_publish" "$inside_step" 22 "a publish with conflicting possible base pushes"
unknown_publish=$(printf '%s\n' "$ambiguous_publish" | jq -c 'del(.possible_sources)')
check unverified "$unknown_publish" "$inside_step" 22 "a publish with incomplete source history"
exit "$status"
