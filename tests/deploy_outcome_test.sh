#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
deploy="$root/skills/ship-features/deploy.md"
skill="$root/skills/ship-features/SKILL.md"
status=0
fail() { echo "  deploy_outcome_test: $*" >&2; status=1; }

hammer_off=$(sed -n '/^\*\*Hammer off\.\*\*/p' "$deploy")
stop_rules=$(sed -n '/^Stop and write the final report when/,/^\*\*Notices\.\*\*/p' "$skill")
if printf '%s\n' "$hammer_off" | grep -q 'A failed run of .*deploy\.workflow'; then
  fail "Hammer off stops on a failed notification workflow even when production passed"
fi
if printf '%s\n' "$stop_rules" | grep -q 'With hammer off, a run of .*deploy\.workflow'; then
  fail "step 7 stops on the raw deploy workflow conclusion after Verify passes"
fi
verify_route=$(sed -n '/^[*][*]Verify a workflow deploy[.][*][*]/,/^[*][*]Hammer mode[.][*][*]/p' "$deploy")
printf '%s\n' "$verify_route" | grep -q 'Use the wait outcome for the hammer rules' ||
  fail "Verify does not pass the production outcome to the hammer rules"
printf '%s\n' "$verify_route" | grep -q 'Include a raw workflow failure in the final report' ||
  fail "Verify loses the raw workflow failure from the report"

fixture=$(mktemp -d "${TMPDIR:-/tmp}/ship-deploy-outcome.XXXXXX") || exit 1
trap 'rm -rf "$fixture"' EXIT HUP INT TERM
main_checkout="$fixture/main checkout"
git init -q "$main_checkout" &&
  git -C "$main_checkout" config user.name 'Test user' &&
  git -C "$main_checkout" config user.email 'test@example.org' &&
  git -C "$main_checkout" commit -qm before --allow-empty || exit 1
previous_sha=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
git -C "$main_checkout" commit -qm merge --allow-empty || exit 1
merge_sha=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
git -C "$main_checkout" commit -qm other --allow-empty || exit 1
other_sha=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
git -C "$main_checkout" commit -qm tip --allow-empty || exit 1
tip=$(git -C "$main_checkout" rev-parse HEAD) || exit 1

outcome_filter=$(sed -n '/^case .*production_result.* in$/,/^esac$/p' "$deploy")
[ -n "$outcome_filter" ] || { fail "deploy.md has no production outcome rule"; exit "$status"; }
outcome() {
  production_result=$1 production_sha=$2 allow_current_tip=$3 \
    main_checkout=$main_checkout tip=$tip merge_sha=$merge_sha sh -c "$outcome_filter"
}
expect() {
  got=$(outcome "$2" "$3" "$4") || { fail "verification failed on $5"; return; }
  [ "$got" = "$1" ] || fail "$5 gives $got, $1 expected"
}
expect passed verified "$merge_sha" false "a verified deploy of the exact merge"
expect passed verified "$tip" true "a newer deployed base tip after resuming a saved workflow wait"
expect failed verified "$tip" false "a newer deployed base tip during an ordinary workflow wait"
expect failed verified "$other_sha" true "a deployed descendant that is not the current base tip"
expect failed failed '' true "a known terminal deployment failure"
expect unverified unverified '' true "an unreadable or still-pending deployment"

unmatched_filter=$(sed -n "s/^jq -r --argjson idle \"<production dependencies idle>\" '\(.*\)' <production result>\$/\1/p" "$deploy")
workflow_waits=$(sed -n '/^[*][*]The deploy of the merge[*][*]/,/^[*][*]Verify a workflow deploy[.][*][*]/p' "$deploy")
printf '%s\n' "$workflow_waits" | grep -q 'If the saved pair can no longer be matched, try ..Workflow wait without a match' ||
  fail "the saved deploy wait does not try current authority when attribution stops matching"
printf '%s\n' "$workflow_waits" | grep -q 'When a deploy appeared with an unknown source, try ..Workflow wait without a match' ||
  fail "the workflow start limit pauses on unknown attribution before trying current authority"
if [ -z "$unmatched_filter" ]; then
  fail "a timed-out or unmatched workflow wait cannot recover from verified deployment authority"
else
  unmatched() {
    selected=$(printf '%s\n' "$1" | jq -r --argjson idle "$2" "$unmatched_filter") || return
    if [ "$selected" != true ]; then
      printf '%s\n' unresolved
      return
    fi
    production_result=$(printf '%s\n' "$1" | jq -r .result) || return
    production_sha=$(printf '%s\n' "$1" | jq -r .sha) || return
    outcome "$production_result" "$production_sha" "$3"
  }
  authority() {
    jq -cn --arg sha "$1" '{result: "verified", sha: $sha, deployment: {id: 21, state: "success", sha: $sha, status_at: "2026-12-01T10:01:00Z"}}'
  }
  expect_unmatched() {
    got=$(unmatched "$2" "$3" "$4") || { fail "recovery failed on $5"; return; }
    [ "$got" = "$1" ] || fail "$5 gives $got, $1 expected"
  }
  exact=$(authority "$merge_sha")
  newer=$(authority "$tip")
  expect_unmatched passed "$exact" true false "fresh timeout with exact authoritative production and no active dependencies"
  expect_unmatched passed "$newer" true true "saved child lost attribution after the current containing tip went to production"
  expect_unmatched failed "$newer" true false "a fresh wait whose authoritative production is already a different tip"
  expect_unmatched unresolved "$exact" false true "authority with an active production dependency"
  expect_unmatched unresolved "$exact" null true "authority with unreadable dependency state"
  job_only=$(printf '%s\n' "$exact" | jq -c 'del(.deployment) | .run = {databaseId: 42}')
  expect_unmatched unresolved "$job_only" true true "job evidence without winning deployment authority"
  unclear=$(printf '%s\n' "$exact" | jq -c '.result = "unverified" | .sha = null')
  expect_unmatched unresolved "$unclear" true true "deployment metadata without a verified production result"
fi
tip=$previous_sha
expect failed verified "$tip" true "a deployed base tip that does not contain the merge"
exit "$status"
