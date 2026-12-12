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
