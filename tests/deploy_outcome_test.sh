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
tip=$previous_sha
expect failed verified "$tip" true "a deployed base tip that does not contain the merge"
exit "$status"
