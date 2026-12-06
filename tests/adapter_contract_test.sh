#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
skill="$root/skills/ship-features"
fake="$skill/adapters/fake.sh"
probe="$skill/scripts/probe-worktree.sh"
tmp=$(mktemp -d)
hang_pid=''
trap '[ -n "$hang_pid" ] && kill "$hang_pid" 2>/dev/null; rm -rf "$tmp"' EXIT
fail() { echo "  adapter_contract_test: $*" >&2; exit 1; }
export SHIP_FEATURES_HEARTBEAT_SECONDS=1

git init -q --bare "$tmp/origin.git"
git init -q -b main "$tmp/repo"
cd "$tmp/repo" || exit 1
printf '# Rules\n\n## Review guidelines\n\nFlag each defect.\n' > AGENTS.md
printf 'tmp/\n' > .gitignore
git add . && git -c user.name=t -c user.email=t@example.com commit -qm 'Add the rules'
git remote add origin "$tmp/origin.git" && git push -q origin main && git fetch -q origin
sd="$tmp/repo/tmp/ship-features"
run_dir="$sd/runs/20261206-0930-a3f1"

sh "$probe" create "$sd" 20261206-0930-a3f1 origin/main > "$tmp/probe.json" || fail "probe create: $(cat "$tmp/probe.json")"
wt=$(jq -r .path "$tmp/probe.json")
[ -d "$wt" ] || fail "probe worktree missing"
[ "$(git -C "$wt" rev-list --count origin/main..HEAD)" -eq 1 ] || fail "probe worktree does not have one commit"
[ "$(git -C "$wt" diff --numstat origin/main HEAD | awk '{print $1}')" = 1 ] || fail "probe commit does not add one line"

last_json() {
  tail -n 1 "$1" | jq -e . > /dev/null 2>&1 || fail "last line of $2 is not JSON"
}

files_ok() {
  prefix=$1
  label=$2
  for ext in pid heartbeat log events.jsonl session.json errors exit result.json; do
    [ -e "$prefix.$ext" ] || fail "$label: $prefix.$ext missing"
  done
  jq -e 'has("agent") and has("session_id") and has("model") and has("effort") and has("source")
    and (.source | has("model") and has("effort"))' "$prefix.session.json" > /dev/null || fail "$label: session.json lacks a key"
  jq -e '(.limit | type) == "boolean" and (.exit | type) == "number"' "$prefix.result.json" > /dev/null || fail "$label: result lacks limit or exit"
  [ "$(cat "$prefix.exit")" = "$(jq -r .exit "$prefix.result.json")" ] || fail "$label: exit file and result differ"
  [ -n "$(cut -d' ' -f2 "$prefix.pid")" ] || fail "$label: pid file has no session field"
}

review_ok() {
  jq -e '
    (.verdict == "correct" or .verdict == "incorrect") and (.explanation | type == "string") and (.findings | type == "array")
    and all(.findings[]; (.title | type == "string") and (.body | type == "string")
      and (.priority == null or (.priority | type == "number" and . >= 0 and . <= 3))
      and (.file | type == "string") and (.start_line | type == "number") and (.end_line | type == "number"))
    and (keys == ["explanation", "findings", "verdict"])' "$1" > /dev/null || fail "review.json breaks the schema: $(cat "$1")"
}

sh "$fake" check sub AGENTS.md > "$tmp/out" || fail "check sub"
last_json "$tmp/out" "check"
sh "$fake" check review missing.md > "$tmp/out" && fail "check with a missing rules file passed"
jq -e '.problem and .fix' "$tmp/out" > /dev/null || fail "failed check lacks problem or fix"
SHIP_FEATURES_FAKE_CASE=fail sh "$fake" check sub AGENTS.md > "$tmp/out" && fail "check in the fail case passed"

env -u SHIP_FEATURES_FAKE_SELF sh "$fake" self > "$tmp/out" && fail "self outside a fake session passed"
SHIP_FEATURES_FAKE_SELF=abc sh "$fake" self > "$tmp/out" || fail "self"
jq -e '.agent == "fake" and .session_id == "abc" and has("model") and has("effort")' "$tmp/out" > /dev/null || fail "self keys"

printf 'Write the word ok to the file probe.txt and stop.\n' > "$tmp/prompt.md"
p="$run_dir/slice-one/turn-1"
CLAUDECODE=1 CODEX_THREAD_ID=parent sh "$fake" start "$wt" "$tmp/prompt.md" model-a effort-a "$p" > "$tmp/out" || fail "start approve"
last_json "$tmp/out" "start"
files_ok "$p" start
[ "$(cat "$p.exit")" = 0 ] || fail "start exit"
[ ! -s "$p.errors" ] || fail "start errors: $(cat "$p.errors")"
[ "$(cat "$wt/probe.txt")" = ok ] || fail "start did not write probe.txt"
jq -e '.model == "model-a" and .effort == "effort-a"' "$p.session.json" > /dev/null || fail "start session.json values"
[ "$(jq -r .parent_session_vars "$p.events.jsonl")" = 0 ] || fail "child sees the session variables of the parent"
session=$(jq -r .session_id "$p.session.json")

p2="$run_dir/slice-one/turn-2"
printf 'Continue.\n' > "$tmp/message.md"
sh "$fake" send "$session" "$wt" "$tmp/message.md" "$p2" > "$tmp/out" || fail "send"
files_ok "$p2" send
jq -e --arg s "$session" '.session_id == $s and .model == "model-a" and .effort == "effort-a"' "$p2.session.json" > /dev/null || fail "send keeps the session and its model"

r="$run_dir/slice-one/review-pr1-r1"
sh "$fake" review "$wt" origin/main default default "$r" AGENTS.md '## Review guidelines' > "$tmp/out" || fail "review approve"
files_ok "$r" review
review_ok "$r.review.json"
jq -e '.verdict == "correct" and (.findings | length) == 0' "$r.review.json" > /dev/null || fail "approve case verdict"
jq -e '.model == "fake-model"' "$r.session.json" > /dev/null || fail "default model is not the reported model"

r2="$run_dir/slice-one/review-pr1-r2"
SHIP_FEATURES_FAKE_CASE=findings sh "$fake" review "$wt" origin/main m e "$r2" AGENTS.md '## Review guidelines' > /dev/null || fail "review findings"
files_ok "$r2" review
review_ok "$r2.review.json"
jq -e '.verdict == "incorrect" and (.findings | length) == 2 and .findings[1].priority == null' "$r2.review.json" > /dev/null || fail "findings case"

for verb in start send review; do
  for c in fail limit; do
    q="$run_dir/slice-one/$verb-$c"
    case $verb in
      start) SHIP_FEATURES_FAKE_CASE=$c sh "$fake" start "$wt" "$tmp/prompt.md" m e "$q" > "$tmp/out" ;;
      send) SHIP_FEATURES_FAKE_CASE=$c sh "$fake" send "$session" "$wt" "$tmp/message.md" "$q" > "$tmp/out" ;;
      review) SHIP_FEATURES_FAKE_CASE=$c sh "$fake" review "$wt" origin/main m e "$q" AGENTS.md '## Review guidelines' > "$tmp/out" ;;
    esac
    status=$?
    [ "$status" -ne 0 ] || fail "$verb $c exit 0"
    last_json "$tmp/out" "$verb $c"
    files_ok "$q" "$verb $c"
    [ "$(cat "$q.exit")" = "$status" ] || fail "$verb $c exit file"
    [ -s "$q.errors" ] || fail "$verb $c has no error line"
    [ -e "$q.review.json" ] && fail "$verb $c wrote review.json"
    if [ "$c" = limit ]; then want=true; else want=false; fi
    [ "$(jq -r .limit "$q.result.json")" = "$want" ] || fail "$verb $c limit is not $want"
  done
done

h="$run_dir/slice-one/turn-3"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h" > "$tmp/hang.out" 2> /dev/null &
hang_pid=$!
i=0
while [ ! -s "$h.heartbeat" ] && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
[ -s "$h.pid" ] || fail "hang has no pid file"
[ -s "$h.heartbeat" ] || fail "hang has no heartbeat"
sleep 2
[ "$(wc -l < "$h.heartbeat" | tr -d ' ')" -ge 2 ] || fail "heartbeat does not repeat"
[ -e "$h.exit" ] && fail "hang wrote an exit file"
sh "$fake" send "$session" "$wt" "$tmp/message.md" "$run_dir/slice-one/turn-4" > "$tmp/out" && fail "send during a live turn passed"
[ "$(jq -r .result "$tmp/out")" = refused ] || fail "send during a live turn was not refused"
[ -e "$run_dir/slice-one/turn-4.exit" ] && fail "refused send wrote files"
sh "$fake" stop "$h" > "$tmp/out" || fail "stop"
[ "$(jq -r .result "$tmp/out")" = stopped ] || fail "stop result"
[ -f "$h.exit" ] || fail "stop left no exit file"
[ "$(cat "$h.exit")" != 0 ] || fail "stopped turn has exit 0"
wait "$hang_pid" 2> /dev/null
hang_pid=''
last_json "$tmp/hang.out" "stopped send"

sh "$probe" remove "$wt" > "$tmp/out" || fail "probe remove: $(cat "$tmp/out")"
[ -d "$wt" ] && fail "probe worktree still exists"
git show-ref --verify --quiet refs/heads/ship-features-probe-20261206-0930-a3f1 && fail "probe branch still exists"
git checkout -q -b feature/keep
sh "$probe" remove "$tmp/repo" > /dev/null && fail "remove of a worktree that is not a probe passed"
exit 0
