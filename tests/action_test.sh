#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
action="$scripts/action.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'kill ${launcher:-} 2> /dev/null; rm -rf "$tmp"' EXIT
fail() { echo "  action_test: $*" >&2; exit 1; }
run="$tmp/run"
mkdir -p "$run"

issued() { jq -nc --argjson m "$1" --argjson h "$2" --arg n "${3:-merge issued 1 \"a\" abc123}" '{merge: $m, hammer: $h, slices: {one: {next: $n}}}'; }

launch() {
  want=$1 needs=$2 ledger=$3
  shift 3
  rm -f "$run/action-a-1.pid" "$tmp/ran"
  if [ -n "$ledger" ]; then printf '%s\n' "$ledger" > "$run/run.json"; else rm -f "$run/run.json"; fi
  sh "$action" "$run" a "$needs" 1 sh -c 'echo $$ > "$1"' sh "$tmp/ran" > "$tmp/out"
  status=$?
  [ "$status" -eq "$want" ] || fail "$needs with $ledger gives exit $status, $want expected: $(cat "$tmp/out")"
  [ -s "$run/action-a-1.pid" ] || fail "$needs with $ledger wrote no pid file action-a-1.pid"
}

real_jq=$(command -v jq)
mkdir -p "$tmp/bin"
cat > "$tmp/bin/jq" << 'EOF'
#!/bin/sh
read -r p s _ < "$STUB_PIDFILE" 2> /dev/null
q=$PPID
while [ "${q:-1}" -gt 1 ] && [ "$q" != "$p" ]; do q=$(ps -o ppid= -p "$q" | tr -d ' '); done
[ -n "$p" ] && [ "$p" != "$STUB_STALE" ] && [ "$q" = "$p" ] || echo "at the mode read, the pid file names '$p' and not the launcher" >> "$STUB_LOG"
[ -n "$p" ] && [ "$s" = "$(TZ=UTC0 LC_ALL=C ps -o lstart= -p "$p" | tr -s ' ' '_' | sed 's/^_//; s/_$//')" ] || echo "at the mode read, the pid file has the start '$s' and not the start of process $p" >> "$STUB_LOG"
exec "$STUB_JQ" "$@"
EOF
chmod +x "$tmp/bin/jq"
issued false false > "$run/run.json"
printf '%s %s\n' "$$" "$(start_of $$)" > "$run/action-a-1.pid"
STUB_PIDFILE="$run/action-a-1.pid" STUB_STALE=$$ STUB_LOG="$tmp/order" STUB_JQ=$real_jq PATH="$tmp/bin:$PATH" sh "$action" "$run" a merge 1 true > "$tmp/out"
expect $? 3 "$tmp/out" "" "a launch with a stub jq and a stale pid file"
[ ! -e "$tmp/order" ] || fail "$(cat "$tmp/order")"

launch 0 merge "$(issued true false)"
[ -s "$tmp/ran" ] || fail "merge on ran no command"
[ "$(cut -d ' ' -f 1 "$run/action-a-1.pid")" = "$(cat "$tmp/ran")" ] || fail "the pid file names another process than the command"
launch 3 merge "$(issued false false)"
[ -e "$tmp/ran" ] && fail "merge off ran the merge command"
jq -e '.result == "off"' "$tmp/out" > /dev/null || fail "merge off result: $(cat "$tmp/out")"
launch 0 hammer "$(issued true true 'rerun issued 1 "a" attempt 1')"
[ -s "$tmp/ran" ] || fail "hammer on ran no command"
launch 3 hammer "$(issued true false)"
[ -e "$tmp/ran" ] && fail "hammer off ran the rerun command"
launch 3 hammer "$(issued false true)"
[ -e "$tmp/ran" ] && fail "merge off ran the rerun command"
launch 70 merge ''
[ -e "$tmp/ran" ] && fail "a missing ledger ran the command"
launch 70 merge 'not json'
[ -e "$tmp/ran" ] && fail "a broken ledger ran the command"
launch 3 merge "$(issued true false 'merge issued 0 "a"')"
[ -e "$tmp/ran" ] && fail "a launcher whose id is no longer in the ledger ran its command"
jq -e '.result == "superseded"' "$tmp/out" > /dev/null || fail "a launcher with an old id: $(cat "$tmp/out")"
launch 3 merge "$(issued true false 'merge issued 12 "a"')"
[ -e "$tmp/ran" ] && fail "a launcher ran with an id that only starts with its id"
launch 3 merge "$(issued true false 'merge checking 1 "a"')"
[ -e "$tmp/ran" ] && fail "a launcher ran after Resume changed its id to checking"
jq -e '.result == "superseded"' "$tmp/out" > /dev/null || fail "a launcher with a checking id: $(cat "$tmp/out")"
launch 3 merge "$(issued true false 'merge issued 1 "b"')"
[ -e "$tmp/ran" ] && fail "a launcher ran with the id of another action"
printf '%s %s\n' "$$" "$(start_of $$)" > "$run/action-a-2.pid"
launch 3 merge "$(issued false false)"
[ "$(cut -d ' ' -f 1 "$run/action-a-2.pid")" = "$$" ] || fail "launch 1 changed the pid file of launch 2"
launch 3 merge '{"merge": true, "hammer": false}'
[ -e "$tmp/ran" ] && fail "a launcher ran with no issued action in the ledger"
issued true false 'merge issued 2 "tz"' > "$run/run.json"
TZ=EST5 sh "$action" "$run" tz merge 2 sleep 30 > /dev/null & launcher=$!
wait_for "$run/action-tz-2.pid"
TZ=JST-9 sh "$scripts/wait.sh" "$run/action-tz-2" "$(date +%s)" 1 0 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a launcher with a pid file written under TZ=EST5 and read under TZ=JST-9"
kill "$launcher"
wait "$launcher" 2> /dev/null
issued true true 'dispatch issued 3 "dispatch-Deploy Production"' > "$run/run.json"
sh "$action" "$run" 'dispatch-Deploy Production' hammer 3 sh -c 'echo $$ > "$1"' sh "$tmp/ran" > "$tmp/out"
expect $? 0 "$tmp/out" "" "a dispatch whose name has a space"
[ -s "$run/action-dispatch-Deploy Production-3.pid" ] || fail "a dispatch whose name has a space wrote no pid file"
rm -f "$tmp/ran"
issued true true 'dispatch issued 3 "dispatch-Deploy Production Two"' > "$run/run.json"
sh "$action" "$run" 'dispatch-Deploy Production' hammer 3 sh -c 'echo $$ > "$1"' sh "$tmp/ran" > "$tmp/out"
expect $? 3 "$tmp/out" superseded "a dispatch whose issued name is longer"
[ -e "$tmp/ran" ] && fail "a dispatch ran for another issued name"
sh "$action" "$run" a deploy 1 true > "$tmp/out"
expect $? 64 "$tmp/out" "" "an unknown mode"
sh "$action" "$run" ../a merge 1 true > "$tmp/out"
expect $? 64 "$tmp/out" "" "a name with a slash"
sh "$action" "$run" a merge a1 true > "$tmp/out"
expect $? 64 "$tmp/out" "" "an id that is not a number"
sh "$action" "$run" 'a"b' merge 1 true > "$tmp/out"
expect $? 64 "$tmp/out" "" "a name with a double quote"
exit 0
