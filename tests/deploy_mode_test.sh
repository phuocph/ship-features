#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  deploy_mode_test: $*" >&2; exit 1; }
skill="$root/skills/ship-features/SKILL.md"
deploy="$root/skills/ship-features/deploy.md"
has() { printf '%s\n' "$1" | grep -q -e "$2" || fail "$3"; }
take=$(sed -n '/^1\. \*\*Take the run\.\*\*/,/^2\. \*\*Flags\.\*\*/p' "$skill")
[ -n "$take" ] || fail "SKILL.md has no point 1 of Resume"
filter=$(printf '%s\n' "$take" | sed -n "s/^ *jq --arg flag \"<deploy flag>\" '\(.*\)' \"<run directory>\/run.json\"\$/\1/p")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "the takeover write of Resume, point 1, has no single deploy mode filter"
mode() {
  got=$(printf '%s' "$2" | jq --arg flag "$3" "$filter") || fail "the filter failed on $4"
  [ "$got" = "$1" ] || fail "$4 gives $got, $1 expected"
}
mode true '{"no_deploy":true}' "" "a Resume without a flag of a run with no_deploy true"
mode false '{"no_deploy":false}' "" "a Resume without a flag of a run with no_deploy false"
mode false '{"hammer":false}' "" "a Resume without a flag of a ledger of 0.5.0"
mode false '{"no_deploy":true}' --deploy "a Resume with --deploy of a run with no_deploy true"
mode true '{"no_deploy":false}' --no-deploy "a Resume with --no-deploy of a run with no_deploy false"
mode true '{"hammer":false}' --no-deploy "a Resume with --no-deploy of a ledger of 0.5.0"
has "$take" 'the merge mode to .no_merge., and the deploy mode to .no_deploy.' "the takeover write of Resume, point 1, writes no_deploy in another write than no_merge"
has "$take" 'A ledger without .no_deploy. gets false' "Resume, point 1, fills no no_deploy in a ledger of 0.5.0"
config=$(sed -n '/^1\. \*\*Config\.\*\*/p' "$skill")
before=${config%%Only then create the run directory*}
[ "$before" != "$config" ] || fail "preflight point 1 of SKILL.md has no sentence that creates the run directory"
has "$before" 'A call with both .--deploy. and .--no-deploy. stops and names the two flags' "preflight point 1 does not stop a call with --deploy and --no-deploy before the run directory"
has "$before" '.no_deploy. true with .deploy\.workflow. stops the call and names .--no-deploy. and .deploy\.workflow.' "preflight point 1 does not stop --no-deploy with deploy.workflow before the run directory"
has "$before" '.--hammer. with .no_deploy. true stops the call and names .--hammer. and .--no-deploy.' "preflight point 1 does not stop --hammer with no_deploy true before the run directory"
has "$before" 'With .deploy\.workflow. and .deploy\.command. both null, .no_deploy. true is accepted' "preflight point 1 does not accept --no-deploy without a deploy key"
checks=$(grep -c 'deploy check of \[deploy\.md\](deploy\.md)' "$skill")
guarded=$(grep 'deploy check of \[deploy\.md\](deploy\.md)' "$skill" | grep -c 'With .no_merge. false, .no_deploy. false and .deploy\.workflow. or .deploy\.command.')
[ "$checks" -eq 2 ] || fail "SKILL.md runs the deploy check in $checks places, 2 expected: preflight point 2 and Resume point 6"
[ "$guarded" -eq 2 ] || fail "SKILL.md runs the deploy check in a place that does not need no_deploy false"
has "$(sed -n '/^\*\*Deploy check of preflight and Resume\.\*\*/p' "$deploy")" 'it runs only with .no_merge. and .no_deploy. both false' "deploy.md runs the preflight or Resume deploy check with no_deploy true"
gate=$(sed -n '/^4\. \*\*Deploy\.\*\*/,/^5\. \*\*Base\.\*\*/p' "$deploy")
[ "$(printf '%s\n' "$gate" | grep -o 'read the production commit' | grep -c .)" -eq 1 ] || fail "point 4 of the merge gate has no single read of the production commit"
has "$gate" 'With .no_deploy. false, read the production commit' "point 4 of the merge gate reads the production commit without no_deploy false"
has "$gate" 'With .no_deploy. true, skip that read' "point 4 of the merge gate does not skip the production read with no_deploy true"
waits=$(sed -n '/^## After the merge$/,/^## /p' "$deploy" | sed -n '/^2\. \*\*Waits\.\*\*/,/^3\. \*\*Finish\.\*\*/p')
has "$waits" 'For a failed deploy by command on Resume, use the route filter before entering Repair' "After the merge can enter Repair before route 0 for a failed legacy command with --no-deploy"
deploy_off=$(sed -n '/^\*\*Deploy off\.\*\*/p' "$deploy")
has "$deploy_off" 'the filter prints .0. for a merge without a record' "Deploy off does not skip the new deploy and its production read"
repair=$(sed -n '/^## Deploy repair$/,/^## Deploy by command$/p' "$deploy")
before_production=$(printf '%s\n' "$repair" | sed '/\[Production of a merge\]/,$d')
has "$before_production" 'When .next. records terminal CI repair and .no_deploy. is true, continue the recorded CI checks and any recorded rerun without fetching the base or reading production' "terminal CI Repair with --no-deploy reads production before resuming recorded CI"
has "$before_production" 'Keep any recorded attempt in .next.' "terminal CI Repair with --no-deploy loses the recorded CI attempt"
has "$repair" 'A Resume with .--no-merge. or .--no-deploy. still checks a failed deploy whose lock it holds' "a Resume with --no-deploy does not check a failed deploy whose lock it holds"
has "$repair" 'Repair itself starts no deploy' "repair can start a new deploy"
has "$(sed -n '/^   - As its first line/p' "$skill")" 'With .no_deploy. true, the line says in place of that name that the run deploys nothing, and names .--no-deploy. as the cause' "the first line of the preflight message does not name --no-deploy"
report=$(sed -n '/^The final report is one message/p' "$skill")
has "$report" 'or with .deploy\.command. and .no_deploy. false, the deploy section' "step 7 of SKILL.md gives the deploy section with no_deploy true"
has "$report" 'or with .no_deploy. true, the merge section' "step 7 of SKILL.md gives no merge section with no_deploy true"
final=$(sed -n '/^## Final report$/,$p' "$deploy")
has "$final" 'or with .no_deploy. true, the run deploys nothing' "the merge section of deploy.md does not apply with no_deploy true"
has "$final" 'or with .deploy\.command. and .no_deploy. false, the final report has a deploy section' "the deploy section of deploy.md applies with no_deploy true"
merge=$(printf '%s\n' "$final" | sed '/^With hammer on, or with /,$d')
tip=$(printf '%s\n' "$merge" | sed -n '/^- The tip of .<base>. after a fetch/p')
ready=${tip%%In each other case*}
[ "$ready" != "$tip" ] || fail "the merge section of deploy.md has no tip bullet with a case that is not ready"
has "$ready" 'Then the user deploys this commit\. With .no_deploy. true and .deploy\.command., the section says that .--no-deploy. turned the deploy off, and that the user runs .deploy\.command. in a checkout of this commit' "the ready case of the merge section of deploy.md does not say that the user runs deploy.command"
if printf '%s\n' "${tip#*In each other case}" | grep -q 'deploy\.command'; then fail "the merge section of deploy.md names deploy.command for a tip that is not ready to deploy"; fi
[ "$(printf '%s\n' "$merge" | grep -c 'deploy\.command. in a checkout')" -eq 1 ] || fail "the merge section of deploy.md tells the user to run deploy.command outside the ready case of the tip bullet"
if printf '%s\n' "$deploy_off" | grep -q 'The user runs'; then fail "Deploy off of deploy.md tells the user to run deploy.command without the ready condition"; fi
has "$(sed -n '/^\*\*A run with .--no-deploy. runs no/p' "$root/README.md")" 'When the report says that the tip is ready to deploy, run .deploy\.command. in a checkout of that tip' "README.md tells the user to run deploy.command without the ready condition"
has "$(sed -n '/^Then print these parts and stop/p' "$skill")" 'the hammer mode, .no_deploy.,' "the dry run does not print no_deploy next to the hammer mode"
