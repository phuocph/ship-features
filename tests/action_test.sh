#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
action="$scripts/action.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  action_test: $*" >&2; exit 1; }
run="$tmp/run"
mkdir -p "$run"

launch() {
  want=$1 needs=$2 ledger=$3
  shift 3
  rm -f "$run/action-a.pid" "$tmp/ran"
  if [ -n "$ledger" ]; then printf '%s\n' "$ledger" > "$run/run.json"; else rm -f "$run/run.json"; fi
  sh "$action" "$run" a "$needs" sh -c 'echo $$ > "$1"' sh "$tmp/ran" > "$tmp/out"
  status=$?
  [ "$status" -eq "$want" ] || fail "$needs with $ledger gives exit $status, $want expected: $(cat "$tmp/out")"
  [ -s "$run/action-a.pid" ] || fail "$needs with $ledger wrote no pid file"
}

launch 0 merge '{"merge": true, "hammer": false}'
[ -s "$tmp/ran" ] || fail "merge on ran no command"
[ "$(cut -d ' ' -f 1 "$run/action-a.pid")" = "$(cat "$tmp/ran")" ] || fail "the pid file names another process than the command"
launch 3 merge '{"merge": false, "hammer": false}'
[ -e "$tmp/ran" ] && fail "merge off ran the merge command"
jq -e '.result == "off"' "$tmp/out" > /dev/null || fail "merge off result: $(cat "$tmp/out")"
launch 0 hammer '{"merge": true, "hammer": true}'
[ -s "$tmp/ran" ] || fail "hammer on ran no command"
launch 3 hammer '{"merge": true, "hammer": false}'
[ -e "$tmp/ran" ] && fail "hammer off ran the rerun command"
launch 3 hammer '{"merge": false, "hammer": true}'
[ -e "$tmp/ran" ] && fail "merge off ran the rerun command"
launch 70 merge ''
[ -e "$tmp/ran" ] && fail "a missing ledger ran the command"
launch 70 merge 'not json'
[ -e "$tmp/ran" ] && fail "a broken ledger ran the command"
sh "$action" "$run" a deploy true > "$tmp/out"
expect $? 64 "$tmp/out" "" "an unknown mode"
sh "$action" "$run" ../a merge true > "$tmp/out"
expect $? 64 "$tmp/out" "" "a name with a slash"
exit 0
