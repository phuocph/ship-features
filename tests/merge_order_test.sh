#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  merge_order_test: $*" >&2; exit 1; }
skill="$root/skills/ship-features/SKILL.md"
point=$(sed -n '/^5\. \*\*GitHub\.\*\*/,/^6\. /p' "$skill")
[ -n "$point" ] || fail "SKILL.md has no point 5 of Resume"
filter=$(printf '%s\n' "$point" | sed -n "s/^ *jq -r '\(.*\)' <merged list>\$/\1/p")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "Resume, point 5, has no single filter of the merge order"
printf '%s\n' "$point" | grep -q -- '--json [A-Za-z,]*mergedAt' || fail "the read of Resume, point 5, has no mergedAt"
pr() { printf '{"number":%s,"state":"MERGED","mergedAt":"%s","mergeCommit":{"oid":"%s"}}' "$1" "$2" "$3"; }
order() {
  out=$(printf '[%s]' "$2" | jq -r "$filter") || fail "the filter failed on $3"
  got=$(printf '%s' "$out" | tr '\n' ' ')
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
older=$(pr 12 2026-12-01T10:00:00Z aaa)
newer=$(pr 14 2026-12-01T10:05:00Z bbb)
order "12 14" "$newer,$older" "a newer merge before an older merge in the ledger"
order "12 14" "$older,$newer" "an older merge before a newer merge in the ledger"
order "14 12" "$(pr 12 2026-12-02T09:00:00Z aaa),$(pr 14 2026-12-01T23:59:59Z bbb)" "a lower number with a later merge"
order "12" "$older" "one merged pull request"
order "" "" "no merged pull request"
reads=$(printf '%s\n' "$point" | sed -n "s/^ *jq -r '\(.*\)' \"<run directory>\/run.json\"\$/\1/p")
[ "$(printf '%s\n' "$reads" | grep -c .)" -eq 1 ] || fail "Resume, point 5, has no single filter of the pull requests to read"
entry() { printf '{"number":%s,"merged":%s,"closed":%s}' "$1" "$2" "$3"; }
slice() { printf '"%s":{"next":%s,"prs":[%s]}' "$1" "$2" "$3"; }
read_set() {
  out=$(printf '{"slices":{%s}}' "$2" | jq -r "$reads") || fail "the read filter failed on $3"
  got=$(printf '%s' "$out" | tr '\n' ' ')
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
waits='"After the merge, point 2: wait for the ci.workflow run of the merge."'
review='"review.md, point 3: wait for the review."'
read_set "12" "$(slice a "$review" "$(entry 12 false false)")" "an open pull request"
read_set "14 12" "$(slice b '"Parked with merge_off."' "$(entry 14 false false)"),$(slice a "$waits" "$(entry 12 true false)")" "a merge that an earlier call confirmed and did not finish, and a newer merge by the user"
read_set "" "$(slice a null "$(entry 12 true false)")" "a slice whose merge is finished"
read_set "" "$(slice a '"Give the status queued after the merge of b."' "$(entry 12 true false)")" "a merged pull request whose next names no After the merge"
read_set "" "$(slice a null "$(entry 12 false true)")" "a closed pull request"
read_set "13" "$(slice a "$review" "$(entry 12 true false),$(entry 13 false false)")" "a plan with a finished first merge and an open second pull request"
read_set "13" "$(slice a "$waits" "$(entry 12 true false),$(entry 13 true false)")" "a plan with a finished first merge and a second merge that is not finished"
read_set "13" "$(slice a '"After the merge: wait for merge lock for pull request 13"' "$(entry 13 true false)")" "a merged pull request waiting for a local deploy lock"
read_set "13" "$(slice a '"After the merge: Repair 13 at abc"' "$(entry 13 true false)")" "a failed deploy whose lock is held for Repair"
read_set "13" "$(slice a '"Continue After the merge for pull request 13."' "$(entry 13 true false)")" "an older ledger names its post-merge step in prose"
read_set "13" "$(slice a '"deploy 2 of abc"' "$(entry 13 true false)")" "a confirmed merge and a recorded deploy from an earlier plugin"
read_set "13" "$(slice a '"rerun 123 from attempt 1"' "$(entry 13 true false)")" "a confirmed merge and a recorded CI rerun from an earlier plugin"
read_set "" "$(slice a '"Release merge lock abc then finish the pull request."' "$(entry 13 true false)")" "release already recorded after a confirmed deploy"
read_set "" "$(slice a null "")" "a slice without a pull request"
order "12 14" "$newer,$older" "the reads of a newer merge by the user and an older merge that is not finished"
handoff=$(sed -n '/^### Give post-merge work the lock$/,/^## /p' "$skill" |
  sed -n 's/^jq -r --arg state .* '\''\(.*\)'\'' "<run directory>\/run.json"$/\1/p')
handoff_case() {
  [ -n "$handoff" ] || fail "$6: Resume has no decision to let pending post-merge work take the open holder's lock"
  got=$(printf '{"no_merge":%s}' "$5" | jq -r --arg state "$2" --argjson rebase_pending "$3" --argjson needs_lock "$4" --argjson check_stopped "${7:-false}" "$handoff") ||
    fail "the lock handoff decision failed on $6"
  [ "$got" = "$1" ] || fail "$6 gives $got, $1 expected"
}
handoff_case release OPEN false true false "A was manually merged and needs a deploy after B's REBASE ended"
handoff_case wait OPEN true true false "A needs a deploy while B is still running REBASE"
handoff_case keep OPEN false false false "A has only a read-only wait and B can continue its gate"
handoff_case keep MERGED false true true "B merged despite its old REBASE state and still owns its post-merge work"
handoff_case keep CLOSED false true true "B was closed and follows the closed-PR release"
handoff_case wait OPEN true false true "merge-off Resume still has B's running REBASE"
handoff_case release OPEN false false true "merge-off Resume has no running REBASE or pending merge"
handoff_case release OPEN false false false "a failed deploy check stops Resume with an idle open holder" true
handoff_case keep OPEN true false false "a failed deploy check stops Resume with a running REBASE" true
handoff_case keep MERGED false false false "a failed deploy check cannot release a holder whose merge happened" true
handoff_case keep '' false false false "a failed deploy check cannot release a holder whose merge is unresolved" true
deploy=$(sed -n '/^\*\*Take before a command\.\*\*/,/^[0-9]\. \*\*Record\.\*\*/p' "$root/skills/ship-features/deploy.md")
printf '%s\n' "$deploy" | grep -Fq 'SKILL.md#give-post-merge-work-the-lock' || fail "A's local deploy does not use the same-run lock handoff"
last=$(sed -n '/^10\. \*\*Merge\.\*\*/p' "$skill")
[ -n "$last" ] || fail "SKILL.md has no point 10 of Resume"
if printf '%s\n' "$last" | grep -q 'After the merge'; then fail "Resume, point 10, runs After the merge, and only point 5 runs it for a merge that Resume must finish"; fi
