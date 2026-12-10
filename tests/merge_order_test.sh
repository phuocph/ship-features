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
