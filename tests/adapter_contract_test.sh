#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
fake="$skill/adapters/fake.sh"
review_jq="$skill/schemas/review.jq"
tmp=$(cd "$(mktemp -d)" && pwd -P)
pids=''
trap 'exec 2> /dev/null; for p in $pids; do kill "$p"; done; rm -rf "$tmp"' EXIT
fail() { echo "  adapter_contract_test: $*" >&2; exit 1; }

git init -q --bare "$tmp/origin.git"
git init -q -b main "$tmp/repo"
cd "$tmp/repo" || exit 1
git config user.name t
git config user.email t@example.com
printf '# Rules\n\n## Review guidelines\n\nFlag each defect.\n' > AGENTS.md
printf 'tmp/\n' > .gitignore
git add . && git commit -qm 'Add the rules'
git remote add origin "$tmp/origin.git" && git push -q origin main && git fetch -q origin
run_dir="$tmp/repo/tmp/ship-features/runs/20261206-0930-a3f1c2d4"
wt="$tmp/repo.worktrees/probe-1"
git worktree add -q -b probe-1 "$wt" origin/main

one_json() {
  [ "$(wc -l < "$1" | tr -d ' ')" -eq 1 ] || fail "$2: stdout has $(wc -l < "$1" | tr -d ' ') lines, 1 expected: $(cat "$1")"
  jq -e 'type == "object"' "$1" > /dev/null 2>&1 || fail "$2: stdout is not one JSON object: $(cat "$1")"
}

files_ok() {
  for ext in pid log events.jsonl session.json errors result.json exit; do
    [ -e "$1.$ext" ] || fail "$2: $1.$ext missing"
  done
  jq -e 'has("agent") and has("session_id") and has("model") and has("effort") and (.source | has("model") and has("effort"))' "$1.session.json" > /dev/null || fail "$2: session.json lacks a key"
  jq -e '(.limit | type) == "boolean" and (.exit | type) == "number" and (.failed | type) == "array"' "$1.result.json" > /dev/null || fail "$2: result lacks limit, exit or failed"
  [ "$(cat "$1.exit")" = "$(jq -r .exit "$1.result.json")" ] || fail "$2: exit file and result differ"
  [ "$(awk '{print NF}' "$1.pid")" = 4 ] || fail "$2: pid file has not 4 fields: $(cat "$1.pid")"
}

out_ok() {
  one_json "$1" "$3"
  [ "$(jq -c . "$1")" = "$(jq -c . "$2.result.json")" ] || fail "$3: stdout and result.json differ"
}

jq -e -f "$review_jq" "$root/tests/fixtures/review.json" > /dev/null || fail "the review fixture breaks review.jq"
for bad in "$root"/tests/fixtures/invalid/review-*.json; do
  jq -e -f "$review_jq" "$bad" > /dev/null && fail "review.jq accepts $bad"
done

sh "$fake" check sub AGENTS.md > "$tmp/out" || fail "check sub"
one_json "$tmp/out" check
sh "$fake" check review missing.md > "$tmp/out"
expect $? 1 "$tmp/out" "" "check with a missing rules file"
jq -e '.ok == false and (.problem | length > 0) and (.fix | length > 0)' "$tmp/out" > /dev/null || fail "failed check lacks problem or fix"
SHIP_FEATURES_FAKE_CASE=fail sh "$fake" check sub AGENTS.md > "$tmp/out"
expect $? 1 "$tmp/out" "" "check in the fail case"

env -u SHIP_FEATURES_FAKE_SELF sh "$fake" self > "$tmp/out"
expect $? 1 "$tmp/out" "" "self outside a fake session"
jq -e '.session_id == null and (.problem | length > 0)' "$tmp/out" > /dev/null || fail "failed self lacks a problem"
SHIP_FEATURES_FAKE_SELF=abc sh "$fake" self > "$tmp/out" || fail "self"
jq -e '.agent == "fake" and .session_id == "abc" and has("model") and has("effort")' "$tmp/out" > /dev/null || fail "self keys"

mkdir -p tmp
probe_file=ship-features-probe-20261206-0930-a3f1c2d4-1.txt
printf 'Write the word ok to the file \140%s\140 and stop.\n' "$probe_file" > "$tmp/repo/tmp/prompt.md"
p="$run_dir/slice-one/turn-1"
rel_wt=../repo.worktrees/probe-1
CLAUDECODE=1 CODEX_THREAD_ID=parent sh "$fake" start "$rel_wt" tmp/prompt.md model-a effort-a "tmp/ship-features/runs/20261206-0930-a3f1c2d4/slice-one/turn-1" > "$tmp/out" || fail "start with relative paths: $(cat "$tmp/out")"
out_ok "$tmp/out" "$p" start
files_ok "$p" start
[ "$(jq -r .out_prefix "$p.result.json")" = "$p" ] || fail "start result does not name the absolute prefix"
[ "$(jq -r .cwd "$p.events.jsonl")" = "$wt" ] || fail "the agent did not run in the worktree"
[ "$(jq -r .input "$p.events.jsonl")" = "$(cat "$tmp/repo/tmp/prompt.md")" ] || fail "start did not give the agent the prompt file"
[ "$(cat "$p.exit")" = 0 ] || fail "start exit"
[ ! -s "$p.errors" ] || fail "start errors: $(cat "$p.errors")"
[ "$(cat "$wt/$probe_file")" = ok ] || fail "the agent did not write the file that the prompt names"
jq -e '.model == "model-a" and .effort == "effort-a"' "$p.session.json" > /dev/null || fail "start session.json values"
[ "$(jq -r .parent_session_vars "$p.events.jsonl")" = 0 ] || fail "child sees the session variables of the parent"
session=$(jq -r .session_id "$p.session.json")

p2="$run_dir/slice-one/turn-2"
printf 'Continue with the plan.\n' > "$tmp/message.md"
sh "$fake" send "$session" "$wt" "$tmp/message.md" "$p2" > "$tmp/out" || fail "send"
out_ok "$tmp/out" "$p2" send
files_ok "$p2" send
[ "$(jq -r .input "$p2.events.jsonl")" = "$(cat "$tmp/message.md")" ] || fail "send did not give the agent the message file"
jq -e --arg s "$session" '.session_id == $s and .model == "model-a" and .effort == "effort-a"' "$p2.session.json" > /dev/null || fail "send keeps the session and its model"

r="$run_dir/slice-one/review-pr1-r1-t1"
sh "$fake" review "$wt" origin/main default default "$r" AGENTS.md '## Review guidelines' > "$tmp/out" || fail "review approve"
out_ok "$tmp/out" "$r" review
files_ok "$r" review
jq -e -f "$review_jq" "$r.review.json" > /dev/null || fail "review.json breaks the schema"
jq -e '.verdict == "correct" and (.findings | length) == 0' "$r.review.json" > /dev/null || fail "approve case verdict"
jq -e '.model == "fake-model"' "$r.session.json" > /dev/null || fail "default model is not the reported model"

r2="$run_dir/slice-one/review-pr1-r2-t1"
SHIP_FEATURES_FAKE_CASE=findings sh "$fake" review "$wt" origin/main m e "$r2" AGENTS.md '## Review guidelines' > /dev/null || fail "review findings"
jq -e '.verdict == "incorrect" and (.findings | length) == 2 and .findings[1].priority == null' "$r2.review.json" > /dev/null || fail "findings case"

r3="$run_dir/slice-one/review-pr1-r3-t1"
SHIP_FEATURES_FAKE_CASE=invalid sh "$fake" review "$wt" origin/main m e "$r3" AGENTS.md '## Review guidelines' > "$tmp/out"
expect $? 1 "$tmp/out" "" "a review with an invalid result"
[ ! -e "$r3.review.json" ] || fail "an invalid review result was published"
grep -q 'breaks review.schema.json' "$r3.errors" || fail "an invalid review result has no error line"

for verb in start send review; do
  for c in fail limit; do
    q="$run_dir/slice-one/$verb-$c"
    case $verb in
      start) SHIP_FEATURES_FAKE_CASE=$c sh "$fake" start "$wt" "$tmp/message.md" m e "$q" > "$tmp/out" ;;
      send) SHIP_FEATURES_FAKE_CASE=$c sh "$fake" send "$session" "$wt" "$tmp/message.md" "$q" > "$tmp/out" ;;
      review) SHIP_FEATURES_FAKE_CASE=$c sh "$fake" review "$wt" origin/main m e "$q" AGENTS.md '## Review guidelines' > "$tmp/out" ;;
    esac
    status=$?
    [ "$status" -ne 0 ] || fail "$verb $c exit 0"
    out_ok "$tmp/out" "$q" "$verb $c"
    files_ok "$q" "$verb $c"
    [ -s "$q.errors" ] || fail "$verb $c has no error line"
    [ -e "$q.review.json" ] && fail "$verb $c wrote review.json"
    if [ "$c" = limit ]; then want=true; else want=false; fi
    [ "$(jq -r .limit "$q.result.json")" = "$want" ] || fail "$verb $c limit is not $want"
  done
done

for ext in session.json pid result.json exit; do
  w="$run_dir/slice-one/write-$ext"
  mkdir -p "$w.$ext"
  if [ "$ext" = pid ]; then
    SHIP_FEATURES_FAKE_CASE=hang sh "$fake" start "$wt" "$tmp/message.md" m e "$w" > "$tmp/out" 2> /dev/null &
    a=$!
    pids="$pids $a"
    i=0
    while ! gone "$a" && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
    gone "$a" || fail "a failed write of the pid file left the adapter and its agent running"
    wait "$a"
  else
    sh "$fake" start "$wt" "$tmp/message.md" m e "$w" > "$tmp/out" 2> /dev/null
  fi
  status=$?
  [ "$status" -eq 70 ] || fail "a failed write of $ext gives exit $status, 70 expected: $(cat "$tmp/out")"
  one_json "$tmp/out" "failed write of $ext"
  jq -e --arg f "$w.$ext" '.exit == 70 and (.failed | index($f))' "$tmp/out" > /dev/null || fail "the result does not name $w.$ext: $(cat "$tmp/out")"
  [ "$ext" = exit ] || [ "$(cat "$w.exit")" = 70 ] || fail "the exit file of a failed write of $ext is not 70"
done

h="$run_dir/slice-one/turn-3"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h" > "$tmp/hang.out" 2> /dev/null & adapter=$!
pids="$pids $adapter"
wait_for "$h.pid"
read -r agent _ < "$h.pid"
pids="$pids $agent"
[ "$agent" != "$adapter" ] || fail "the pid file names the adapter shell, not the agent"
gone "$agent" && fail "the agent of a hang turn is not alive"
[ -e "$h.exit" ] && fail "hang wrote an exit file"
sh "$fake" stop "$h" > "$tmp/out" || fail "stop: $(cat "$tmp/out")"
[ "$(jq -r .result "$tmp/out")" = stopped ] || fail "stop result: $(cat "$tmp/out")"
gone "$agent" || fail "stop left the agent alive"
wait "$adapter"
[ "$(cat "$h.exit")" = 143 ] || fail "a stopped turn has exit $(cat "$h.exit"), 143 expected"
sh "$scripts/wait.sh" "$h" "$(date +%s)" 1 0 > "$tmp/out"
expect $? 0 "$tmp/out" stopped "wait.sh after stop"

h2="$run_dir/slice-one/turn-4"
sh "$fake" stop "$h2" > "$tmp/stop.out" & stopper=$!
pids="$pids $stopper"
sleep 2
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h2" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait "$stopper" || fail "stop before the pid file: $(cat "$tmp/stop.out")"
[ "$(jq -r .result "$tmp/stop.out")" = stopped ] || fail "stop did not wait for the pid file: $(cat "$tmp/stop.out")"
wait "$adapter"
[ "$(cat "$h2.exit")" = 143 ] || fail "a turn stopped before its pid file has exit $(cat "$h2.exit")"

stub="$tmp/bin/agent"
mkdir -p "$tmp/bin"
cat > "$stub" <<'SH'
#!/bin/sh
case "$1 ${2:-}" in "login status") exit 0 ;; "auth status") echo '{"loggedIn":true}'; exit 0 ;; esac
[ "$1" = --version ] && { echo "agent 1.0"; exit 0; }
cat > "$STUB_STDIN"
printf '%s\n' "$*" > "$STUB_STDIN.args"
printf '{"type":"system","subtype":"init","session_id":"s-1","model":"m-1","cwd":"%s"}\n' "$(pwd -P)"
printf '{"type":"thread.started","thread_id":"t-1"}\n'
printf '{"type":"result","is_error":false,"result":"ok"}\n'
SH
chmod +x "$stub"
for agent in claude codex; do
  q="$run_dir/slice-cli/$agent-1"
  CODEX_HOME="$tmp/codex-home" CLAUDE_CONFIG_DIR="$tmp/claude-home" SHIP_FEATURES_CODEX=$stub SHIP_FEATURES_CLAUDE=$stub STUB_STDIN="$tmp/$agent-start.in" \
    sh "$skill/adapters/$agent.sh" start "$wt" tmp/prompt.md default default "$q" > "$tmp/out" || fail "$agent start: $(cat "$tmp/out")"
  one_json "$tmp/out" "$agent start"
  files_ok "$q" "$agent start"
  cmp -s "$tmp/$agent-start.in" tmp/prompt.md || fail "$agent start did not give the agent the prompt file"
  [ "$(jq -r 'select(.cwd) | .cwd' "$q.events.jsonl")" = "$wt" ] || fail "$agent did not run in the worktree"
  q2="$run_dir/slice-cli/$agent-2"
  CODEX_HOME="$tmp/codex-home" CLAUDE_CONFIG_DIR="$tmp/claude-home" SHIP_FEATURES_CODEX=$stub SHIP_FEATURES_CLAUDE=$stub STUB_STDIN="$tmp/$agent-send.in" \
    sh "$skill/adapters/$agent.sh" send s-1 "$wt" "$tmp/message.md" "$q2" > "$tmp/out" || fail "$agent send: $(cat "$tmp/out")"
  cmp -s "$tmp/$agent-send.in" "$tmp/message.md" || fail "$agent send did not give the agent the message file"
  grep -q 's-1' "$tmp/$agent-send.in.args" || fail "$agent send did not name the session"
done

check() {
  want=$1
  shift
  SHIP_FEATURES_CODEX=$stub SHIP_FEATURES_CLAUDE=$stub sh "$skill/adapters/$1.sh" check "$2" "$3" "$4" "$5" > "$tmp/out"
  status=$?
  [ "$status" -eq "$want" ] || fail "$1 check $2 $3 $4 $5 gives exit $status, $want expected: $(cat "$tmp/out")"
  [ "$want" -eq 0 ] || jq -e '.ok == false and .fix' "$tmp/out" > /dev/null || fail "$1 check $2 $3 $4 $5 has no fix"
}
check 0 claude sub AGENTS.md --permission-mode acceptEdits
check 0 claude sub AGENTS.md --dangerously-skip-permissions ""
check 1 claude sub AGENTS.md --model haiku
check 1 claude sub AGENTS.md "" ""
check 0 claude review AGENTS.md "" ""
check 0 codex sub AGENTS.md "-c sandbox_mode=\"workspace-write\"" "-c approval_policy=\"never\""
check 0 codex sub AGENTS.md --dangerously-bypass-approvals-and-sandbox ""
check 1 codex sub AGENTS.md "-c sandbox_mode=\"workspace-write\"" ""
check 1 codex sub AGENTS.md "-c approval_policy=\"never\"" ""
check 0 codex review AGENTS.md "" ""
mkdir -p docs && cp AGENTS.md docs/AGENTS.md
check 1 codex review docs/AGENTS.md "" ""
SHIP_FEATURES_CODEX_DOC_BYTES=10 SHIP_FEATURES_CODEX=$stub sh "$skill/adapters/codex.sh" check sub AGENTS.md --dangerously-bypass-approvals-and-sandbox > "$tmp/out"
expect $? 1 "$tmp/out" "" "codex check with an AGENTS.md larger than the budget"
: > AGENTS.override.md
check 1 codex review AGENTS.md "" ""
exit 0
