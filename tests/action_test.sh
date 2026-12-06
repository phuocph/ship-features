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
printf '{"merge": false, "hammer": false}\n' > "$run/run.json"
printf '%s %s\n' "$$" "$(start_of $$)" > "$run/action-a.pid"
STUB_PIDFILE="$run/action-a.pid" STUB_STALE=$$ STUB_LOG="$tmp/order" STUB_JQ=$real_jq PATH="$tmp/bin:$PATH" sh "$action" "$run" a merge true > "$tmp/out"
expect $? 3 "$tmp/out" "" "a launch with a stub jq and a stale pid file"
[ ! -e "$tmp/order" ] || fail "$(cat "$tmp/order")"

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
printf '{"merge": true, "hammer": false}\n' > "$run/run.json"
TZ=UTC0 sh "$action" "$run" tz merge sleep 30 > /dev/null & launcher=$!
wait_for "$run/action-tz.pid"
TZ=EST5 sh "$scripts/wait.sh" "$run/action-tz" "$(date +%s)" 1 0 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a launcher with a pid file written under TZ=UTC0 and read under TZ=EST5"
kill "$launcher"
wait "$launcher" 2> /dev/null
sh "$action" "$run" a deploy true > "$tmp/out"
expect $? 64 "$tmp/out" "" "an unknown mode"
sh "$action" "$run" ../a merge true > "$tmp/out"
expect $? 64 "$tmp/out" "" "a name with a slash"
exit 0
