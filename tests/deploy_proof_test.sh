#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
doc="$root/skills/ship-features/deploy.md"
fail() { echo "  deploy_proof_test: $*" >&2; exit 1; }

production_filter=$(sed -n "/^jq --arg base \"<base.branch>\" --argjson deployment \"<current deployment JSON>\" '\$/,/^' <production deploy list>\$/p" "$doc" | sed '1d;$d')
[ -n "$production_filter" ] || fail "deploy.md has no production commit filter"
proof_filter=$(sed -n "/^jq --argjson jobs \"<attempt jobs JSON>\" --argjson evidence \"<production evidence JSON>\" '\$/,/^' <deploy run>\$/p" "$doc" | sed '1d;$d')
proof_filter=${proof_filter:-.}

merge_sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
old_sha=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
old_deploy='{"status":"completed","conclusion":"success","updatedAt":"2026-12-01T09:59:00Z","source":{"branch":"release","sha":"'$old_sha'"},"production_sha":"'$old_sha'"}'
new_deploy='{"event":"workflow_run","status":"completed","conclusion":"success","updatedAt":"2026-12-01T10:00:00Z","source":{"branch":"release","sha":"'$merge_sha'","ci_event":"push","ci_conclusion":"success","ci_configured":true}}'
skipped_jobs='[{"name":"Notify","status":"completed","conclusion":"success","steps":[]},{"name":"Ship release","status":"completed","conclusion":"success","steps":[{"name":"Publish","status":"completed","conclusion":"skipped"}]}]'
job_evidence='{"job":"Ship release","step":"Publish","sha":"'$merge_sha'"}'

deployment_evidence() {
  printf '%s\n' "$1" | jq -c '.deployment // {} | if has("state") then .status_at = "2026-12-01T10:04:00Z" else . end'
}
job_read_result() {
  printf '%s\n' "$1" | jq -c 'if type == "array" then {jobs: ., no_change: false} else . end'
}
check() {
  deployment=$(deployment_evidence "$3")
  got=$(printf '%s\n' "$new_deploy" | jq -r --arg base release --argjson older "${5:-$old_deploy}" --argjson jobs "$(job_read_result "$2")" --argjson evidence "$3" --argjson deployment "$deployment" "($proof_filter) | [\$older, .] | ($production_filter) | .sha // .result") ||
    fail "production filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
check unverified "$skipped_jobs" "$job_evidence" "a green release workflow whose production step was skipped"
skipped_job=$(printf '%s\n' "$skipped_jobs" | jq -c '.[1].conclusion = "skipped"')
check unverified "$skipped_job" "$job_evidence" "a green release workflow whose production job was skipped"
old_deploy=$(printf '%s\n' "$old_deploy" | jq -c '.production_at = (.updatedAt | fromdateiso8601)')
passed_jobs=$(printf '%s\n' "$skipped_jobs" | jq -c '.[1].steps[0] |= (.conclusion = "success" | .completed_at = "2026-12-01T10:00:00Z") | .[1].completed_at = "2026-12-01T10:00:00Z"')
check "$merge_sha" "$passed_jobs" "$job_evidence" "a successful production step that ships the source SHA"
whole_job=$(printf '%s\n' "$job_evidence" | jq -c '.step = ""')
check "$merge_sha" "$passed_jobs" "$whole_job" "a whole production job established to ship the source SHA"
check unverified "$skipped_job" "$whole_job" "a skipped whole production job"
wrong_sha='{"job":"Ship release","step":"Publish","sha":"'$old_sha'"}'
check unverified "$passed_jobs" "$wrong_sha" "a successful production step that ships a different SHA"
check unverified "$passed_jobs" '{}' "a successful workflow with no identified production action"
check "$merge_sha" '[]' '{"deployment":{"state":"success","sha":"'$merge_sha'","reported_by_deploy":true}}' "a successful production deployment status for the source SHA"
check "$old_sha" '[]' '{"deployment":{"state":"success","sha":"'$old_sha'","reported_by_deploy":true}}' "a successful production deployment status for another SHA"
check unverified '[]' '{"deployment":{"state":"inactive","sha":"'$merge_sha'","reported_by_deploy":true}}' "an inactive production deployment for the source SHA"
check unverified "$skipped_jobs" '{"deployment":{"state":"success","sha":"'$merge_sha'"}}' "a green environment status that only reflects the enclosing job"
rollback=$(printf '%s\n' "$job_evidence" | jq -c --arg sha "$old_sha" '.deployment = {sha: $sha, state: "success", reported_by_deploy: true}')
check "$old_sha" "$passed_jobs" "$rollback" "a successful job superseded by an authoritative rollback"
unproven_current=$(printf '%s\n' "$rollback" | jq -c --arg sha "$merge_sha" '.deployment |= (.sha = $sha | .state = "in_progress")')
check unverified "$passed_jobs" "$unproven_current" "a successful job superseded by a pending authoritative deployment"
failed_current=$(printf '%s\n' "$unproven_current" | jq -c '.deployment |= (.state = "failure" | .id = 17 | .url = "https://github.test/example/project/deployments/17")')
check failed "$passed_jobs" "$failed_current" "a successful job superseded by an authoritative deployment failure"
error_current=$(printf '%s\n' "$failed_current" | jq -c '.deployment.state = "error"')
check failed "$passed_jobs" "$error_current" "a successful job superseded by an authoritative deployment error"
authority=$(deployment_evidence "$failed_current")
authority_result=$(printf '[]\n' | jq -er --arg base release --argjson deployment "$authority" "($production_filter) | select(.run == null and .deployment == \$deployment) | .result") ||
  fail "an authoritative failure lost its deployment record or invented a workflow run"
[ "$authority_result" = failed ] || fail "an authoritative failure gave $authority_result without a workflow run"
automatic_status=$(printf '%s\n' "$rollback" | jq -c '.deployment.reported_by_deploy = false')
check "$merge_sha" "$passed_jobs" "$automatic_status" "a successful job with only a non-authoritative environment status"

jobs_read=$(awk '
  /^### Workflow production proof$/ { proof = 1 }
  proof && /^```bash$/ { reading = 1; next }
  reading && (/^```/ || /^gh api .*"repos\/<repo>\/deployments/) { exit }
  reading { print }
' "$doc" | sed -e 's/<host>/github.test/g' -e 's|<repo>|example/project|g' -e 's/<deploy id>/42/g' \
  -e "s/<deploy attempt>/\$current_attempt/g")
[ -n "$jobs_read" ] || fail "deploy.md has no production job read"

read_jobs() (
  latest_jobs=$1
  earlier_jobs=$2
  # The documented read uses this variable and the stub through eval.
  # shellcheck disable=SC2034
  job='Ship release'
  # shellcheck disable=SC2034
  publish_step=Publish
  # shellcheck disable=SC2034
  skip_publish_safe=${3:-false}
  # shellcheck disable=SC2034
  current_attempt=${4:-2}
  # shellcheck disable=SC2317
  gh() {
    case "$*" in
      *'/runs/42/attempts/2/jobs?per_page=100') response=$latest_jobs ;;
      *'/runs/42/attempts/1/jobs?per_page=100') response=$earlier_jobs ;;
      *) fail "unexpected GitHub read: $*" ;;
    esac
    case "$response" in
      unreadable) return 1 ;;
      no_page) printf '[]\n'; return ;;
    esac
    jq -nc --argjson jobs "$response" '[{jobs: $jobs}]'
  }
  eval "$jobs_read"
)

notification_jobs=$(printf '%s\n' "$passed_jobs" | jq -c '.[0:1]')
reused_jobs=$(read_jobs "$notification_jobs" "$passed_jobs") || fail "read the successful production job from an earlier attempt"
check "$merge_sha" "$reused_jobs" "$job_evidence" "a failed-job rerun that only reruns the notification"
placeholder_jobs=$(read_jobs "$skipped_job" "$passed_jobs") || fail "read past a skipped production job"
check "$merge_sha" "$placeholder_jobs" "$job_evidence" "a newer skipped production job that never executed"
failed_jobs=$(printf '%s\n' "$passed_jobs" | jq -c '.[1].conclusion = "failure"')
superseding_jobs=$(read_jobs "$failed_jobs" "$passed_jobs") || fail "read the superseding production job"
check unverified "$superseding_jobs" "$job_evidence" "a failed execution of the production job after a successful execution"
superseding_jobs=$(read_jobs "$skipped_jobs" "$passed_jobs") || fail "read the production job with a skipped step"
check unverified "$superseding_jobs" "$job_evidence" "a newer production job whose deploy step was skipped"
later_skip_jobs=$(printf '%s\n' "$skipped_jobs" | jq -c '.[1].steps[0].completed_at = "2026-12-01T10:02:00Z"')
safe_skip_jobs=$(read_jobs "$later_skip_jobs" "$passed_jobs" true) || fail "read past the safe skipped Publish step"
check "$merge_sha" "$safe_skip_jobs" "$job_evidence" "a rerun whose only production action was safely skipped"
safe_skip_time=$(printf '%s\n' "$new_deploy" | jq -r --argjson jobs "$safe_skip_jobs" --argjson evidence "$job_evidence" \
  "($proof_filter) | .production_at") || fail "read the earlier successful publish time"
[ "$safe_skip_time" = "$(jq -nr '"2026-12-01T10:00:00Z" | fromdateiso8601')" ] ||
  fail "the safe skipped rerun changed the earlier successful publish time"
redispatch_jobs=$(read_jobs unreadable "$later_skip_jobs" true 1) || fail "read the skipped Publish from a single-attempt redispatch"
automatic_deploy=$new_deploy
new_deploy=$(printf '%s\n' "$new_deploy" | jq -c --arg sha "$old_sha" '
  .event = "workflow_dispatch" | .databaseId = 42 | .attempt = 1 | .headSha = $sha |
  .headBranch = "release" | .source = {branch: "release", sha: $sha}')
redispatch_evidence=$(printf '%s\n' "$job_evidence" | jq -c --arg sha "$old_sha" '.sha = $sha')
check "$old_sha" "$redispatch_jobs" "$redispatch_evidence" "a skipped redispatch of the already-live SHA leaves production verified"
new_deploy=$automatic_deploy
verified_no_op_jobs=$(read_jobs "$later_skip_jobs" "$skipped_job" true) || fail "read a safe skip with no earlier Publish"
check "$old_sha" "$verified_no_op_jobs" "$job_evidence" "a newer workflow that cannot change the preceding deployment"
unknown_skip_jobs=$(read_jobs "$later_skip_jobs" "$notification_jobs" true) || fail "read a safe skip with an omitted earlier production job"
check unverified "$unknown_skip_jobs" "$job_evidence" "a skipped Publish with an omitted production job in another attempt"
omitted_jobs=$(read_jobs "$notification_jobs" "$notification_jobs" true) || fail "read attempts without the production job"
check unverified "$omitted_jobs" "$job_evidence" "a newer workflow with no explicit Publish evidence in any attempt"
missing_publish_jobs=$(printf '%s\n' "$skipped_jobs" | jq -c '.[1].steps = []')
superseding_jobs=$(read_jobs "$missing_publish_jobs" "$passed_jobs" true) || fail "read the job with a missing Publish step"
check unverified "$superseding_jobs" "$job_evidence" "a newer job with no explicit result for the Publish step"
failed_publish_jobs=$(printf '%s\n' "$passed_jobs" | jq -c '.[1].steps[0].conclusion = "failure"')
superseding_jobs=$(read_jobs "$failed_publish_jobs" "$passed_jobs" true) || fail "read the job whose Publish step failed"
check failed "$superseding_jobs" "$job_evidence" "a rerun whose Publish step ran and failed"
if read_jobs "$skipped_jobs" unreadable true >/dev/null; then
  fail "a safe skipped Publish supplied proof when the earlier attempt was unreadable"
fi
if read_jobs "$skipped_jobs" no_page true >/dev/null 2>&1; then
  fail "a safe skipped Publish supplied proof when the earlier attempt returned no page"
fi
superseding_jobs=$(read_jobs "$passed_jobs" unreadable) || fail "the latest execution should not need older job history"
check "$merge_sha" "$superseding_jobs" "$job_evidence" "a successful execution in the latest attempt"
if read_jobs unreadable "$passed_jobs" >/dev/null; then
  fail "an unreadable newer attempt fell back to an earlier production job"
fi

original_jobs=$(printf '%s\n' "$passed_jobs" | jq -c '.[1].steps[0].completed_at = "2026-12-01T11:00:00.250+01:00"')
earlier_after_rerun=$(read_jobs "$notification_jobs" "$original_jobs") || fail "read the first deploy after its notification rerun"
later_deploy=$(printf '%s\n' "$old_deploy" | jq -c '.updatedAt = "2026-12-01T10:02:00Z" | .production_at = ("2026-12-01T10:01:00Z" | fromdateiso8601)')
new_deploy=$(printf '%s\n' "$new_deploy" | jq -c '.updatedAt = "2026-12-01T10:03:00Z"')
check "$old_sha" "$earlier_after_rerun" "$job_evidence" "a later production release followed by an earlier run's notification rerun" "$later_deploy"

later_failed_jobs=$(printf '%s\n' "$passed_jobs" | jq -c '.[1].steps[0] |= (.conclusion = "failure" | .completed_at = "2026-12-01T10:01:00Z")')
later_failure=$(printf '%s\n' "$later_deploy" | jq -c --argjson jobs "$(job_read_result "$later_failed_jobs")" --argjson evidence "$wrong_sha" "$proof_filter")
check failed "$earlier_after_rerun" "$job_evidence" "a later publication failure followed by an earlier run's notification rerun" "$later_failure"
tied_deploy=$(printf '%s\n' "$later_deploy" | jq -c '.production_at = ("2026-12-01T10:00:00Z" | fromdateiso8601) + 0.25')
check unverified "$earlier_after_rerun" "$job_evidence" "different releases with the same publication time" "$tied_deploy"

new_deploy=$(printf '%s\n' "$new_deploy" | jq -c '.conclusion = "failure"')
check "$merge_sha" "$passed_jobs" "$job_evidence" "a successful production action in a workflow that failed at another job"
publish_then_notify_fails=$(printf '%s\n' "$passed_jobs" | jq -c '.[1] |= (.conclusion = "failure" |
  .steps += [{name: "Notify", status: "completed", conclusion: "failure", completed_at: "2026-12-01T10:01:00Z"}])')
publish_no_rollback=$(printf '%s\n' "$job_evidence" | jq -c '.no_rollback = true')
check "$merge_sha" "$publish_then_notify_fails" "$publish_no_rollback" "a successful publication followed by a failed notification in the same job"
check failed "$publish_then_notify_fails" "$job_evidence" "a failed production job without proof that the successful step was final"
failed_whole_job=$(printf '%s\n' "$publish_no_rollback" | jq -c '.step = ""')
check failed "$publish_then_notify_fails" "$failed_whole_job" "a failed whole job whose proof requires job success"
publication=$(printf '%s\n' "$new_deploy" | jq -c --argjson jobs "$(job_read_result "$publish_then_notify_fails")" --argjson evidence "$publish_no_rollback" \
  "($proof_filter) | [.conclusion, .production_at]") || fail "read the publish step's time"
expected_publication=$(jq -nc '["failure", ("2026-12-01T10:00:00Z" | fromdateiso8601)]')
[ "$publication" = "$expected_publication" ] || fail "publication changed the raw conclusion or used a later step's time: $publication"
cancelled_workflow=$(printf '%s\n' "$new_deploy" | jq -c '.conclusion = "cancelled"')
publish_then_cancelled=$(printf '%s\n' "$publish_then_notify_fails" | jq -c '.[1] |= (.conclusion = "cancelled" | .steps[1].conclusion = "cancelled")')
failed_workflow=$new_deploy
new_deploy=$cancelled_workflow
check "$merge_sha" "$publish_then_cancelled" "$publish_no_rollback" "a successful publication followed by cancellation of its enclosing job"
check failed "$publish_then_cancelled" "$job_evidence" "a cancelled production job without proof that the successful step was final"
check failed "$publish_then_cancelled" "$failed_whole_job" "a cancelled whole job whose proof requires job success"
new_deploy=$failed_workflow
new_deploy=$(printf '%s\n' "$new_deploy" | jq -c 'del(.source)')
repair='{"deployment":{"state":"success","sha":"'$merge_sha'","reported_by_deploy":true}}'
check "$merge_sha" '[]' "$repair" "an authoritative repair after an unattributed failed workflow"
got=$(printf '[]\n' | jq -r --arg base release --argjson deployment "$(deployment_evidence "$repair")" "($production_filter) | .sha // .result")
[ "$got" = "$merge_sha" ] || fail "an authoritative repair with no deploy workflow gives $got, $merge_sha expected"
