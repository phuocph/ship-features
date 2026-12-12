#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
doc="$root/skills/ship-features/deploy.md"
fail() { echo "  deploy_proof_test: $*" >&2; exit 1; }

production_filter=$(sed -n "s/^ *jq -r --arg base \"<base.branch>\" '\\(.*\\)' <deploy list>$/\\1/p" "$doc")
[ -n "$production_filter" ] || fail "deploy.md has no production commit filter"
proof_filter=$(sed -n "/^jq --argjson jobs \"<attempt jobs JSON>\" --argjson evidence \"<production evidence JSON>\" '\$/,/^' <deploy run>\$/p" "$doc" | sed '1d;$d')
proof_filter=${proof_filter:-.}

merge_sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
old_sha=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
old_deploy='{"status":"completed","conclusion":"success","updatedAt":"2026-12-01T09:59:00Z","source":{"branch":"release","sha":"'$old_sha'"},"production_sha":"'$old_sha'"}'
new_deploy='{"event":"workflow_run","status":"completed","conclusion":"success","updatedAt":"2026-12-01T10:00:00Z","source":{"branch":"release","sha":"'$merge_sha'","ci_event":"push","ci_conclusion":"success","ci_configured":true}}'
skipped_jobs='[{"name":"Notify","status":"completed","conclusion":"success","steps":[]},{"name":"Ship release","status":"completed","conclusion":"success","steps":[{"name":"Publish","status":"completed","conclusion":"skipped"}]}]'
job_evidence='{"job":"Ship release","step":"Publish","sha":"'$merge_sha'"}'

check() {
  got=$(printf '%s\n' "$new_deploy" | jq -r --arg base release --argjson older "$old_deploy" --argjson jobs "$2" --argjson evidence "$3" "($proof_filter) | [\$older, .] | ($production_filter)") ||
    fail "production filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
check unverified "$skipped_jobs" "$job_evidence" "a green release workflow whose production step was skipped"
skipped_job=$(printf '%s\n' "$skipped_jobs" | jq -c '.[1].conclusion = "skipped"')
check unverified "$skipped_job" "$job_evidence" "a green release workflow whose production job was skipped"
passed_jobs=$(printf '%s\n' "$skipped_jobs" | jq -c '.[1].steps[0].conclusion = "success"')
check "$merge_sha" "$passed_jobs" "$job_evidence" "a successful production step that ships the source SHA"
whole_job=$(printf '%s\n' "$job_evidence" | jq -c '.step = ""')
check "$merge_sha" "$passed_jobs" "$whole_job" "a whole production job established to ship the source SHA"
check unverified "$skipped_job" "$whole_job" "a skipped whole production job"
wrong_sha='{"job":"Ship release","step":"Publish","sha":"'$old_sha'"}'
check unverified "$passed_jobs" "$wrong_sha" "a successful production step that ships a different SHA"
check unverified "$passed_jobs" '{}' "a successful workflow with no identified production action"
check "$merge_sha" '[]' '{"deployment":{"state":"success","sha":"'$merge_sha'","reported_by_deploy":true}}' "a successful production deployment status for the source SHA"
check unverified '[]' '{"deployment":{"state":"success","sha":"'$old_sha'","reported_by_deploy":true}}' "a successful production deployment status for another SHA"
check unverified '[]' '{"deployment":{"state":"inactive","sha":"'$merge_sha'","reported_by_deploy":true}}' "an inactive production deployment for the source SHA"
check unverified "$skipped_jobs" '{"deployment":{"state":"success","sha":"'$merge_sha'"}}' "a green environment status that only reflects the enclosing job"
rollback=$(printf '%s\n' "$job_evidence" | jq -c --arg sha "$old_sha" '.deployment = {sha: $sha, state: "success", reported_by_deploy: true}')
check unverified "$passed_jobs" "$rollback" "a successful job superseded by an authoritative rollback"
unproven_current=$(printf '%s\n' "$rollback" | jq -c --arg sha "$merge_sha" '.deployment |= (.sha = $sha | .state = "in_progress")')
check unverified "$passed_jobs" "$unproven_current" "a successful job superseded by a pending authoritative deployment"
automatic_status=$(printf '%s\n' "$rollback" | jq -c '.deployment.reported_by_deploy = false')
check "$merge_sha" "$passed_jobs" "$automatic_status" "a successful job with only a non-authoritative environment status"

jobs_read=$(awk '
  /^### Workflow production proof$/ { proof = 1 }
  proof && /^```bash$/ { reading = 1; next }
  reading && (/^```/ || /^gh api .*"repos\/<repo>\/deployments/) { exit }
  reading { print }
' "$doc" | sed -e 's/<host>/github.test/g' -e 's|<repo>|example/project|g' -e 's/<deploy id>/42/g' \
  -e 's/<deploy attempt>/2/g')
[ -n "$jobs_read" ] || fail "deploy.md has no production job read"

read_jobs() (
  latest_jobs=$1
  earlier_jobs=$2
  # The documented read uses this variable and the stub through eval.
  # shellcheck disable=SC2034
  job='Ship release'
  # shellcheck disable=SC2317
  gh() {
    case "$*" in
      *'/runs/42/attempts/2/jobs?per_page=100') response=$latest_jobs ;;
      *'/runs/42/attempts/1/jobs?per_page=100') response=$earlier_jobs ;;
      *) fail "unexpected GitHub read: $*" ;;
    esac
    [ "$response" != unreadable ] || return 1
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
superseding_jobs=$(read_jobs "$passed_jobs" unreadable) || fail "the latest execution should not need older job history"
check "$merge_sha" "$superseding_jobs" "$job_evidence" "a successful execution in the latest attempt"
if read_jobs unreadable "$passed_jobs" >/dev/null; then
  fail "an unreadable newer attempt fell back to an earlier production job"
fi
