#!/bin/sh
set -u

fail() {
  jq -nc --arg problem "$1" '{result: "error", problem: $problem}'
  exit 70
}

[ "$#" -eq 3 ] || fail 'usage: pr-membership.sh <runs directory> <PR URL> <lock owner JSON or null>'
runs=$1 owner=$3
holder=$(jq -ner --argjson owner "$owner" '$owner | if . == null then "" else .ledger | strings | select(length > 0) end' 2> /dev/null) ||
  fail "invalid merge lock owner"
pr_id='
  def pr_id:
    if type == "string" then
      ((ascii_downcase | capture("^https?://(?<repository>[^/?#\\s]+/[a-z0-9_.-]+/[a-z0-9_.-]+)/pull/(?<number>[1-9][0-9]*)/?$"))
        // error("invalid pull request URL"))
      | .number |= tonumber
    else error("invalid pull request URL") end;'
target=$(jq -nce --arg url "$2" "$pr_id"'$url | pr_id' 2> /dev/null) ||
  fail "invalid pull request URL"

set --
if [ -d "$runs" ]; then
  if [ ! -r "$runs" ] || [ ! -x "$runs" ]; then
    fail "cannot list runs in $runs"
  fi
  for run_dir in "$runs"/*/; do
    [ -d "$run_dir" ] || continue
    [ -x "$run_dir" ] || fail "cannot read run directory $run_dir"
    ledger=${run_dir}run.json
    if [ -e "$ledger" ] || [ -L "$ledger" ]; then
      set -- "$@" "$ledger"
    fi
  done
elif [ -e "$runs" ] || [ -L "$runs" ]; then
  fail "expected a runs directory at $runs"
fi
if [ -n "$holder" ]; then
  set -- "$@" "$holder"
fi

matches='[]'
for ledger do
  [ -f "$ledger" ] || fail "cannot read ledger $ledger"
  run_id=$(jq -csr --argjson target "$target" --argjson owner "$owner" --arg ledger "$ledger" "$pr_id"'
    if length != 1 then error("expected one ledger") else first end
    | if type != "object"
        or (.run_id | type != "string" or (test("^[0-9]{8}-[0-9]{4}-[0-9a-f]{8}$") | not))
        or (has("ended_at") | not)
        or (.ended_at | . != null and type != "string")
      then error("invalid ledger identity") else . end
    | ($owner.ledger == $ledger) as $held
    | if $held and .run_id != $owner.run_id then error("lock and ledger run ids differ") else . end
    | (.ended_at == null) as $open
    | select($open or $held) | .run_id as $run_id
    | if $open then .slices else {($owner.slice): .slices[$owner.slice]} end
    | if type != "object" or (all(.[]; (.prs | type) == "array") | not)
      then error("invalid pull request lists")
      else
        [.[].prs[] | select($open or .number == $owner.pr) | (.url | pr_id) as $pr
          | if $pr.number == .number then $pr else error("pull request number differs from its URL") end] as $prs
        | select($prs | index($target) != null) | $run_id
      end' "$ledger" 2> /dev/null) || fail "cannot read ledger $ledger"
  if [ -n "$run_id" ]; then
    matches=$(jq -nc --argjson matches "$matches" --arg run_id "$run_id" '$matches + [$run_id] | unique') ||
      fail "cannot collect matching run ids"
  fi
done
printf '%s\n' "$matches"
