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

runs="$tmp/state with spaces/runs"
pr="https://github.com/example/shop/pull/12"
want '[]' "$pr" ""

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

want '["20261206-0930-a3f1c2d4"]' "$pr" ""
want '["20261206-0930-a3f1c2d4"]' "https://github.com/example/shop/pull/13" ""
want '["20261206-0930-a3f1c2d4"]' "$pr" "$first/run.json"
want '["20261206-0930-a3f1c2d4","20261206-1100-abcd1234"]' "https://GitHub.com/Example/SHOP/pull/12" "$holder"
want '[]' "https://github.com/example/other/pull/12" "$holder"
want '[]' "https://github.example.com/example/shop/pull/12" "$holder"

rm "$first/run.json" || fail "cannot remove the open slice run"
want '[]' "$pr" ""
want '["20261206-1100-abcd1234"]' "$pr" "$holder"

if sh "$script" "$runs" "$pr" "$tmp/missing.json" > "$tmp/result"; then
  fail "a missing holder ledger passed"
fi
jq -e '.result == "error"' "$tmp/result" > /dev/null || fail "a missing holder gave no error"

for contents in '' '{broken' '{"run_id":"20261206-0930-a3f1c2d4","ended_at":null}' "$(cat "$fixture" "$fixture")"; do
  printf '%s\n' "$contents" > "$first/run.json"
  if sh "$script" "$runs" "$pr" "$holder" > "$tmp/result"; then
    fail "an invalid ledger passed"
  fi
  jq -e '.result == "error"' "$tmp/result" > /dev/null || fail "an invalid ledger gave no error"
done
