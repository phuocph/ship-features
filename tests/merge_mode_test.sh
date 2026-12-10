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
