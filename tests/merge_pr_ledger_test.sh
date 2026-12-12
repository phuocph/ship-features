#!/bin/sh
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
script="$root/skills/ship-features/scripts/pr-membership.sh"
fixture="$root/tests/fixtures/run.json"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

fail() { echo "  merge_pr_ledger_test: $*" >&2; exit 1; }
want() {
  expected=$1
  shift
  got=$(sh "$script" "$runs" "$@" 2>&1) || fail "membership lookup failed: $got"
  [ "$got" = "$expected" ] || fail "expected $expected but got $got for $1"
}

lock_owner() {
  jq -nc --arg ledger "$1" --arg id "$2" --arg slice "$3" --argjson pr "$4" '
    {ledger: $ledger, run_id: $id, slice: $slice, pr: $pr}'
}

runs="$tmp/state with spaces/runs"
pr="https://github.com/example/shop/pull/12"
want '[]' "$pr" null

first="$runs/20261206-0930-a3f1c2d4"
ended="$runs/20261206-1000-aaaaaaaa"
holder="$tmp/other state/runs/20261206-1100-abcd1234/run.json"
mkdir -p "$first" "$ended" "$(dirname "$holder")" || fail "cannot make run directories"
jq '
  .slices["order-export"].prs += [
    (.slices["order-export"].prs[0] | .number = 13 | .url = "https://github.com/example/shop/pull/13")
  ]
  | .slices["order-export"].prs[0].merged = true' "$fixture" > "$first/run.json" ||
  fail "cannot add the second pull request"
jq '.run_id = "20261206-1000-aaaaaaaa" | .ended_at = "2026-12-06T10:00:00Z"' "$fixture" > "$ended/run.json" ||
  fail "cannot install ended run"
jq -f "$root/tests/fixtures/run-standalone.jq" "$fixture" > "$holder" ||
  fail "cannot install standalone run"
active_lock=$(lock_owner "$first/run.json" 20261206-0930-a3f1c2d4 order-export 12) || fail "cannot make the active owner"
other_lock=$(lock_owner "$holder" 20261206-1100-abcd1234 pr-12 12) || fail "cannot make the other state's owner"

want '["20261206-0930-a3f1c2d4"]' "$pr" null
want '["20261206-0930-a3f1c2d4"]' "https://github.com/example/shop/pull/13" null
want '["20261206-0930-a3f1c2d4"]' "$pr" "$active_lock"
want '["20261206-0930-a3f1c2d4","20261206-1100-abcd1234"]' "https://GitHub.com/Example/SHOP/pull/12" "$other_lock"
want '[]' "https://github.com/example/other/pull/12" "$other_lock"
want '[]' "https://github.example.com/example/shop/pull/12" "$other_lock"

jq '.ended_at = "2026-12-06T10:05:00Z"' "$first/run.json" > "$tmp/ended-owner.json" || fail "cannot write the ended holder"
mv "$tmp/ended-owner.json" "$first/run.json" || fail "cannot end the holder"
want '[]' "$pr" null
want '["20261206-0930-a3f1c2d4"]' "$pr" "$active_lock"
want '[]' "https://github.com/example/shop/pull/13" "$active_lock"
want '[]' "https://github.com/another/shop/pull/12" "$active_lock"

rm "$first/run.json" || fail "cannot remove the ended holder"
want '[]' "$pr" null
want '["20261206-1100-abcd1234"]' "$pr" "$other_lock"

jq '.ended_at = "2026-12-06T11:05:00Z"' "$holder" > "$tmp/ended-owner.json" || fail "cannot write the ended holder in the other state"
mv "$tmp/ended-owner.json" "$holder" || fail "cannot end the holder in the other state"
want '["20261206-1100-abcd1234"]' "$pr" "$other_lock"

missing_lock=$(lock_owner "$tmp/missing.json" 20261206-1100-abcd1234 pr-12 12) || fail "cannot make the missing owner"
if sh "$script" "$runs" "$pr" "$missing_lock" > "$tmp/result"; then
  fail "a missing holder ledger passed"
fi
jq -e '.result == "error"' "$tmp/result" > /dev/null || fail "a missing holder gave no error"

for contents in '' '{broken' '{"run_id":"20261206-0930-a3f1c2d4","ended_at":null}' "$(cat "$fixture" "$fixture")"; do
  printf '%s\n' "$contents" > "$first/run.json"
  if sh "$script" "$runs" "$pr" "$other_lock" > "$tmp/result"; then
    fail "an invalid ledger passed"
  fi
  jq -e '.result == "error"' "$tmp/result" > /dev/null || fail "an invalid ledger gave no error"
done
