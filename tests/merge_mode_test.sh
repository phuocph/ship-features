#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  merge_mode_test: $*" >&2; exit 1; }
skill="$root/skills/ship-features/SKILL.md"
take=$(sed -n '/^1\. \*\*Take the run\.\*\*/,/^2\. \*\*Flags\.\*\*/p' "$skill")
[ -n "$take" ] || fail "SKILL.md has no point 1 of Resume"
filter=$(printf '%s\n' "$take" | sed -n "s/^ *jq --arg flag \"<merge flag>\" '\(.*\)' \"<run directory>\/run.json\"\$/\1/p")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "the takeover write of Resume, point 1, has no single merge mode filter"
mode() {
  got=$(printf '%s' "$2" | jq --arg flag "$3" "$filter") || fail "the filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
mode true '{"no_merge":true}' "" "a Resume without a flag of a run with no_merge true"
mode false '{"no_merge":false}' "" "a Resume without a flag of a run with no_merge false"
mode false '{"hammer":false}' "" "a Resume without a flag of a ledger of 0.5.0"
mode false '{"no_merge":true}' --merge "a Resume with --merge of a run with no_merge true"
mode true '{"no_merge":false}' --no-merge "a Resume with --no-merge of a run with no_merge false"
mode true '{"hammer":false}' --no-merge "a Resume with --no-merge of a ledger of 0.5.0"
step=$(sed -n '/^## 6\. Finish the pull request$/,/^## 7\. /p' "$skill")
[ -n "$step" ] || fail "SKILL.md has no step 6"
if printf '%s\n' "$step" | grep -q 'merge_off'; then fail "step 6 of SKILL.md names the park reason merge_off, and only the merge gate chooses between user_item and merge_off"; fi
gate=$(sed -n '/^## Merge gate$/,/^## Rebase$/p' "$root/skills/ship-features/deploy.md")
off=$(printf '%s\n' "$gate" | grep -c 'point 3 finds no item, park the slice with .merge_off.')
[ "$off" -eq 1 ] || fail "the merge gate of deploy.md parks with merge_off in $off places, 1 expected after point 3"
resume=$(sed -n '/^10\. \*\*Merge\.\*\*/p' "$skill")
printf '%s\n' "$resume" | grep -q 'With .no_merge. false, a pre-merge lock wait follows' ||
  fail "Resume with --no-merge still waits for a saved pre-merge lock"
printf '%s\n' "$resume" | grep -q 'In the other cases, run the .*merge gate.* from its start .*a pre-merge lock wait' ||
  fail "Resume with --no-merge does not return a saved pre-merge wait to the start of the gate"
