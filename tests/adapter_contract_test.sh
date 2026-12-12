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
q="$run_dir/slice-one/stop-fail"
echo ended > "$q.stop"
SHIP_FEATURES_FAKE_CASE=fail sh "$fake" start "$wt" "$tmp/message.md" m e "$q" > "$tmp/out"
expect $? 1 "$tmp/out" "" "a failed turn with a stop file and no signal"
q="$run_dir/slice-one/stop-late"
echo TERM > "$q.stop"
SHIP_FEATURES_FAKE_CASE=fail sh "$fake" start "$wt" "$tmp/message.md" m e "$q" > "$tmp/out"
expect $? 1 "$tmp/out" "" "a turn that failed on its own before the signal"

mkdir -p "$tmp/slow"
printf '#!/bin/sh\nsleep 2\nexec %s "$@"\n' "$(command -v ps)" > "$tmp/slow/ps"
chmod +x "$tmp/slow/ps"
printf 'Write the word ok to the file \140early.txt\140 and stop.\n' > "$tmp/early.md"
for ext in log session.json pid result.json exit review.json; do
  w="$run_dir/slice one/write-$ext"
  mkdir -p "$w.$ext"
  if [ "$ext" = pid ]; then
    PATH="$tmp/slow:$PATH" sh "$fake" start "$wt" "$tmp/early.md" m e "$w" > "$tmp/out" 2> /dev/null &
    a=$!
    pids="$pids $a"
    i=0
    while ! gone "$a" && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
    gone "$a" || fail "a failed write of the pid file left the adapter running"
    wait "$a"
    status=$?
    pgrep -f -- "$w" > /dev/null && fail "a failed write of the pid file left the agent running"
    [ ! -e "$wt/early.txt" ] || fail "the agent started before its pid file"
  elif [ "$ext" = review.json ]; then
    sh "$fake" review "$wt" origin/main m e "$w" AGENTS.md '## Review guidelines' > "$tmp/out" 2> /dev/null
    status=$?
  else
    sh "$fake" start "$wt" "$tmp/message.md" m e "$w" > "$tmp/out" 2> /dev/null
    status=$?
  fi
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

k="$run_dir/slice-one/killed"
echo ended > "$k.stop"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$k" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait_for "$k.pid"
read -r agent _ < "$k.pid"
kill -9 "$agent"
wait "$adapter"
[ "$(cat "$k.exit")" = 137 ] || fail "a turn that another process killed has exit $(cat "$k.exit"), 137 expected"

h2="$run_dir/slice-two/turn-4"
sh "$fake" stop "$h2" > "$tmp/stop.out" & stopper=$!
pids="$pids $stopper"
sleep 2
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h2" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait "$stopper" || fail "stop before the pid file: $(cat "$tmp/stop.out")"
[ "$(jq -r .result "$tmp/stop.out")" = stopped ] || fail "stop did not wait for the pid file: $(cat "$tmp/stop.out")"
wait "$adapter"
[ "$(cat "$h2.exit")" = 143 ] || fail "a turn stopped before its pid file has exit $(cat "$h2.exit")"

h3="$run_dir/slice-two/turn-5"
sh "$fake" stop "$h3" > "$tmp/stop.out" & stopper=$!
pids="$pids $stopper"
sleep 2
rm -f "$h3.stop" && mkdir "$h3.stop"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h3" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait "$stopper"
expect $? 70 "$tmp/stop.out" error "stop with a failed write of the stop marker"
wait "$adapter"

k="$run_dir/slice-one/turn-5"
SHIP_FEATURES_FAKE_CASE=deaf sh "$fake" send "$session" "$wt" "$tmp/message.md" "$k" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait_for "$k.events.jsonl"
read -r agent _ < "$k.pid"
pids="$pids $agent"
SHIP_FEATURES_STOP_GRACE=2 sh "$fake" stop "$k" > "$tmp/out" || fail "stop of an agent that ignores TERM: $(cat "$tmp/out")"
[ "$(jq -r .result "$tmp/out")" = stopped ] || fail "stop of an agent that ignores TERM: $(cat "$tmp/out")"
gone "$agent" || fail "stop left alive an agent that ignores TERM"
wait "$adapter"
[ "$(cat "$k.exit")" = 143 ] || fail "a killed turn has exit $(cat "$k.exit"), 143 expected"

k="$run_dir/slice-one/turn-5b"
SHIP_FEATURES_FAKE_CASE=deaf SHIP_FEATURES_FAKE_TERM_LOG="$tmp/term.log" sh "$fake" send "$session" "$wt" "$tmp/message.md" "$k" > /dev/null 2>&1 & adapter=$!
pids="$pids $adapter"
wait_for "$k.events.jsonl"
read -r agent _ < "$k.pid"
SHIP_FEATURES_STOP_GRACE=30 sh "$fake" stop "$k" > "$tmp/stop.out" & stopper=$!
pids="$pids $stopper"
i=0
until [ "$(cat "$k.stop" 2> /dev/null)" = TERM ] || [ "$i" -ge 20 ]; do sleep 1; i=$((i + 1)); done
[ "$(cat "$k.stop" 2> /dev/null)" = TERM ] || fail "stop wrote no TERM marker for an agent that ignores TERM"
i=0
until [ -s "$tmp/term.log" ] || [ "$i" -ge 10 ]; do sleep 1; i=$((i + 1)); done
[ -s "$tmp/term.log" ] || fail "the agent got no TERM from stop"
kill -0 "$agent" 2> /dev/null || fail "the agent that ignores TERM ended before the outside KILL"
kill -9 "$agent"
wait "$adapter"
wait "$stopper"
expect $? 0 "$tmp/stop.out" stopped "stop of an agent that another process killed"
[ "$(cat "$k.exit")" = 137 ] || fail "a turn that another process killed after TERM has exit $(cat "$k.exit"), 137 expected"

mkdir -p "$tmp/nops"
printf '#!/bin/sh\nexit 1\n' > "$tmp/nops/ps"
chmod +x "$tmp/nops/ps"
k="$run_dir/slice-one/no-start"
PATH="$tmp/nops:$PATH" sh "$fake" start "$wt" "$tmp/early.md" m e "$k" > "$tmp/out" 2> /dev/null
expect $? 70 "$tmp/out" "" "a launch whose start time ps cannot read"
[ -s "$k.pid" ] && fail "a launch without a start time wrote its pid file"

e="$run_dir/slice-one/turn-6"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$e" > "$tmp/e.out" 2> /dev/null & adapter=$!
pids="$pids $adapter"
wait_for "$e.pid"
rm -f "$e.errors" && mkdir "$e.errors"
sh "$fake" stop "$e" > /dev/null
wait "$adapter"
expect $? 70 "$tmp/e.out" "" "fake with a failed write of errors"
jq -e --arg f "$e.errors" '.failed | index($f)' "$tmp/e.out" > /dev/null || fail "fake result does not name $e.errors: $(cat "$tmp/e.out")"

stub="$tmp/bin/agent"
mkdir -p "$tmp/bin"
cat > "$stub" <<'SH'
#!/bin/sh
case "$1 ${2:-}" in "login status") exit 0 ;; "auth status") echo '{"loggedIn":true}'; exit 0 ;; esac
[ "$1" = --version ] && { echo "agent 1.0"; exit 0; }
cat > "$STUB_STDIN"
printf '%s\n' "$@" > "$STUB_STDIN.args"
printf '{"type":"system","subtype":"init","session_id":"s-1","model":"m-1","cwd":"%s"}\n' "$(pwd -P)"
printf '{"type":"thread.started","thread_id":"t-1"}\n'
if [ -n "${STUB_LIMIT:-}" ]; then printf '{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["%s"]}\n' "$STUB_LIMIT"; exit 1; fi
printf '{"type":"result","is_error":false,"result":"ok","structured_output":{"verdict":"incorrect","explanation":"e","findings":[{"title":"[P1] t","body":"b","priority":1,"file":"a.txt","start_line":3,"end_line":4}]}}\n'
if [ -n "${STUB_BREAK:-}" ]; then rm -f "$STUB_BREAK"; mkdir "$STUB_BREAK"; exit 1; fi
SH
chmod +x "$stub"
sessions="$tmp/codex-home/sessions/2026/12/06"
mkdir -p "$sessions"
{
  echo '{"type":"session_meta","payload":{"id":"t-1"}}'
  echo '{"payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-a","reasoning_effort":"high"}}}'
  jq -nc --arg f "$wt/a.txt" '{payload: {item: {type: "ExitedReviewMode", review_output: {overall_correctness: "patch is incorrect", overall_explanation: "e",
    findings: [{title: "[P1] t", body: "b", priority: 1, code_location: {absolute_file_path: $f, line_range: {start: 3, end: 4}}}]}}}}'
} > "$sessions/rollout-x-t-1.jsonl"
printf '%s\n' '{"type":"session_meta","payload":{"id":"t-2","parent_thread_id":"t-1"}}' \
  '{"payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-b","reasoning_effort":"low"}}}' > "$sessions/rollout-y-t-2.jsonl"
printf '%s\n' '{"type":"session_meta","payload":{"id":"t-9","parent_thread_id":"t-8"}}' \
  '{"payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-z","reasoning_effort":"minimal"}}}' > "$sessions/rollout-w-t-9.jsonl"
stubbed() { env CODEX_HOME="$tmp/codex-home" CLAUDE_CONFIG_DIR="$tmp/claude-home" SHIP_FEATURES_CODEX="$stub" SHIP_FEATURES_CLAUDE="$stub" "$@"; }
schema_text=$(cat "$skill/schemas/review.schema.json")
[ "$(jq -r '."$schema"' "$skill/schemas/review.schema.json")" = "http://json-schema.org/draft-07/schema#" ] ||
  fail "review.schema.json declares $(jq -r '."$schema"' "$skill/schemas/review.schema.json"), and claude --json-schema needs draft-07"
printf '%s\n' -p --output-format stream-json --verbose --session-id UUID --model m-x --effort e-x --permission-mode acceptEdits > "$tmp/claude-start.want"
printf '%s\n' -p --output-format stream-json --verbose --resume s-1 --model m-x --effort e-x --permission-mode acceptEdits > "$tmp/claude-send.want"
printf '%s\n' -p --output-format stream-json --verbose --session-id UUID --model m-x --effort e-x --json-schema "$schema_text" --permission-mode acceptEdits --tools Read,Grep,Glob --strict-mcp-config --permission-mode dontAsk > "$tmp/claude-review.want"
printf '%s\n' exec --json -C "$wt" -c project_doc_max_bytes=65536 -m m-x -c 'model_reasoning_effort="e-x"' -c 'sandbox_mode="workspace-write"' - > "$tmp/codex-start.want"
printf '%s\n' exec resume --json -c project_doc_max_bytes=65536 -m m-x -c 'model_reasoning_effort="e-x"' -c 'sandbox_mode="workspace-write"' t-1 - > "$tmp/codex-send.want"
printf '%s\n' exec review --base origin/main -c project_doc_max_bytes=65536 --json -m m-x -c 'model_reasoning_effort="e-x"' -c 'sandbox_mode="workspace-write"' -c 'sandbox_mode="read-only"' > "$tmp/codex-review.want"
printf 'probe diff line\n' > "$wt/b.txt"
if ! { git -C "$wt" add b.txt && git -C "$wt" commit -qm 'Add b'; }; then fail "cannot commit in the worktree"; fi
args_ok() { sed '6s/^[0-9a-f-]\{36\}$/UUID/' "$tmp/$1.in.args" | cmp -s - "$tmp/$1.want" || fail "$1 arguments: $(cat "$tmp/$1.in.args")"; }
for agent in claude codex; do
  case $agent in claude) set -- --permission-mode acceptEdits ;; codex) set -- -c 'sandbox_mode="workspace-write"' ;; esac
  q="$run_dir/slice-cli/$agent-1"
  stubbed STUB_STDIN="$tmp/$agent-start.in" sh "$skill/adapters/$agent.sh" start "$wt" tmp/prompt.md m-x e-x "$q" "$@" > "$tmp/out" || fail "$agent start: $(cat "$tmp/out")"
  one_json "$tmp/out" "$agent start"
  files_ok "$q" "$agent start"
  cmp -s "$tmp/$agent-start.in" tmp/prompt.md || fail "$agent start did not give the agent the prompt file"
  [ "$(jq -r 'select(.cwd) | .cwd' "$q.events.jsonl")" = "$wt" ] || fail "$agent did not run in the worktree"
  args_ok "$agent-start"
  sid=$(jq -r .session_id "$q.session.json")
  q2="$run_dir/slice-cli/$agent-2"
  stubbed STUB_STDIN="$tmp/$agent-send.in" sh "$skill/adapters/$agent.sh" send "$sid" "$wt" "$tmp/message.md" "$q2" "$@" > "$tmp/out" || fail "$agent send: $(cat "$tmp/out")"
  cmp -s "$tmp/$agent-send.in" "$tmp/message.md" || fail "$agent send did not give the agent the message file"
  args_ok "$agent-send"
  q3="$run_dir/slice-cli/$agent-review"
  stubbed STUB_STDIN="$tmp/$agent-review.in" sh "$skill/adapters/$agent.sh" review "$wt" origin/main m-x e-x "$q3" AGENTS.md '## Review guidelines' "$@" > "$tmp/out" || fail "$agent review: $(cat "$tmp/out")"
  files_ok "$q3" "$agent review"
  args_ok "$agent-review"
  if [ "$agent" = claude ]; then
    for want in 'git diff origin/main...HEAD' 'the section "## Review guidelines" of AGENTS.md' 'each file in tmp/review' 'Change no file' 'only cases that happen in real use' 'replies.md in tmp/review' 'verdict "correct"' '+probe diff line'; do
      grep -q -F -- "$want" "$tmp/$agent-review.in" || fail "claude review prompt lacks: $want"
    done
  else [ ! -s "$tmp/$agent-review.in" ] || fail "codex review input"; fi
  jq -e '.verdict == "incorrect" and .findings[0].file == "a.txt" and .findings[0].start_line == 3 and .findings[0].end_line == 4' "$q3.review.json" > /dev/null || fail "$agent review result: $(cat "$q3.review.json")"
  q4="$run_dir/slice-cli/$agent-break"
  stubbed STUB_STDIN="$tmp/$agent-break.in" STUB_BREAK="$q4.errors" sh "$skill/adapters/$agent.sh" send s-1 "$wt" "$tmp/message.md" "$q4" > "$tmp/out"
  expect $? 70 "$tmp/out" "" "$agent with a failed write of errors"
  jq -e --arg f "$q4.errors" '.failed | index($f)' "$tmp/out" > /dev/null || fail "$agent result does not name $q4.errors: $(cat "$tmp/out")"
done
jq -e '.model == "m-1"' "$run_dir/slice-cli/claude-review.session.json" > /dev/null || fail "claude review model"
release_tree=$(printf '100644 blob %s\td.txt\n' "$(printf 'release only line\n' | git -C "$wt" hash-object -w --stdin)" | git -C "$wt" mktree)
git -C "$wt" update-ref refs/remotes/upstream/release "$(git -C "$wt" commit-tree "$release_tree" -p HEAD -m 'Release only')"
printf 'release diff line\n' > "$wt/c.txt"
if ! { git -C "$wt" add c.txt && git -C "$wt" commit -qm 'Add c'; }; then fail "cannot commit in the worktree"; fi
printf 'second head line\n' > "$wt/e.txt"
if ! { git -C "$wt" add e.txt && git -C "$wt" commit -qm 'Add e'; }; then fail "cannot commit in the worktree"; fi
stubbed STUB_STDIN="$tmp/claude-review-2.in" SHIP_FEATURES_REVIEW_HISTORY=var/rounds sh "$skill/adapters/claude.sh" review "$wt" upstream/release m-x e-x "$run_dir/slice-cli/claude-review-2" docs/RULES.md '## Checks' > "$tmp/out" || fail "claude review with other inputs: $(cat "$tmp/out")"
! grep -q -F -e '+probe diff line' -e 'release only line' "$tmp/claude-review-2.in" || fail "claude review with base upstream/release has a change outside HEAD since the merge base"
for want in 'git diff upstream/release...HEAD' 'the section "## Checks" of docs/RULES.md' 'each file in var/rounds' '+release diff line' '+second head line'; do
  grep -q -F -- "$want" "$tmp/claude-review-2.in" || fail "claude review prompt lacks: $want"
done
jq -e '.model == "gpt-a" and .effort == "high" and .threads == [{model: "gpt-a", effort: "high"}, {model: "gpt-b", effort: "low"}]' "$run_dir/slice-cli/codex-review.session.json" > /dev/null || fail "codex review threads: $(cat "$run_dir/slice-cli/codex-review.session.json")"

trusted="$tmp/trusted reviewer"
trusted_base=$(git -C "$wt" rev-parse origin/main) || fail "cannot read the trusted base"
git -C "$wt" worktree add -q --detach "$trusted" "$trusted_base" || fail "cannot prepare a trusted reviewer checkout"
review_head=$(git -C "$wt" rev-parse HEAD) || fail "cannot read the PR head"
review_history="$run_dir/slice-cli/review-history"
mkdir -p "$review_history" || fail "cannot prepare run-owned review history"
for agent in claude codex; do
  review_prefix="$run_dir/slice-cli/$agent-trusted"
  review_input="$tmp/$agent-trusted.in"
  stubbed STUB_STDIN="$review_input" SHIP_FEATURES_REVIEW_HEAD="$review_head" SHIP_FEATURES_REVIEW_HISTORY="$review_history" \
    sh "$skill/adapters/$agent.sh" review "$trusted" "$trusted_base" default default "$review_prefix" AGENTS.md '## Review guidelines' > "$tmp/out" ||
    fail "$agent standalone review: $(cat "$tmp/out")"
  [ "$(jq -r 'select(.cwd) | .cwd' "$review_prefix.events.jsonl")" = "$trusted" ] || fail "$agent did not use the trusted checkout"
  grep -q -F -- "git diff $trusted_base...$review_head" "$review_input" || fail "$agent did not target the exact PR head"
  grep -q -F -- "$review_history" "$review_input" || fail "$agent did not get the run-owned history"
  if [ "$agent" = claude ]; then
    grep -q -F -- '+second head line' "$review_input" || fail "Claude did not see the PR commits from the trusted checkout"
  else
    [ "$(tail -n 1 "$review_input.args")" = - ] || fail "Codex did not take the standalone review prompt"
  fi
done

mkdir "$sessions/rollout-z-t-3.jsonl"
q5="$run_dir/slice-cli/codex-review-2"
stubbed STUB_STDIN="$tmp/codex-review-2.in" sh "$skill/adapters/codex.sh" review "$wt" origin/main default default "$q5" AGENTS.md h > "$tmp/out" 2> /dev/null
expect $? 70 "$tmp/out" "" "codex review with an unreadable session record"
rmdir "$sessions/rollout-z-t-3.jsonl"
q6="$run_dir/slice-cli/claude-limit"
stubbed STUB_STDIN="$tmp/claude-limit.in" STUB_LIMIT='You have hit your session limit, resets 3pm' sh "$skill/adapters/claude.sh" send s-1 "$wt" "$tmp/message.md" "$q6" > "$tmp/out"
expect $? 1 "$tmp/out" "" "claude with a limit in the errors of its result"
jq -e '.limit == true' "$q6.result.json" > /dev/null || fail "claude limit in the errors array: $(cat "$q6.errors")"

check() {
  want=$1 agent=$2
  shift 2
  env SHIP_FEATURES_CODEX="$stub" SHIP_FEATURES_CLAUDE="$stub" sh "$skill/adapters/$agent.sh" check "$@" > "$tmp/out"
  status=$?
  [ "$status" -eq "$want" ] || fail "$agent check $* gives exit $status, $want expected: $(cat "$tmp/out")"
  [ "$want" -eq 0 ] || jq -e '.ok == false and .fix' "$tmp/out" > /dev/null || fail "$agent check $* has no fix"
}
check 0 claude sub AGENTS.md --permission-mode acceptEdits
check 0 claude sub AGENTS.md --permission-mode acceptEdits --model haiku
check 1 claude sub AGENTS.md --append-system-prompt --dangerously-skip-permissions
check 0 claude sub AGENTS.md --permission-mode=dontAsk
check 0 claude sub AGENTS.md --dangerously-skip-permissions
check 1 claude sub AGENTS.md --model haiku
check 1 claude sub AGENTS.md
check 1 claude sub AGENTS.md --permission-mode ""
check 1 claude sub AGENTS.md --permission-mode bogus
check 1 claude sub AGENTS.md --append-system-prompt "Use --permission-mode acceptEdits"
check 1 claude sub AGENTS.md -- --dangerously-skip-permissions
check 1 claude sub AGENTS.md -- --permission-mode acceptEdits
check 1 claude subb AGENTS.md --permission-mode acceptEdits
check 0 claude review AGENTS.md
check 0 claude review AGENTS.md --permission-mode dontAsk
check 1 claude review AGENTS.md --tools Bash
check 1 claude review AGENTS.md --mcp-config m.json
check 1 claude review AGENTS.md --settings '{}'
check 1 claude review AGENTS.md --plugin-dir p
check 0 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"'
check 0 codex sub AGENTS.md --dangerously-bypass-approvals-and-sandbox
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"'
check 1 codex sub AGENTS.md -c 'approval_policy="never"'
check 1 codex sub AGENTS.md -c 'sandbox_mode=""' -c 'approval_policy=""'
check 1 codex sub AGENTS.md -c 'sandbox_mode="bogus"' -c 'approval_policy="never"'
check 1 codex sub AGENTS.md -c 'sandbox_mode="read-only"' -c 'approval_policy="bogus"'
check 1 codex sub AGENTS.md -s workspace-write -c 'approval_policy="never"'
check 1 codex sub AGENTS.md --sandbox=workspace-write -c 'approval_policy="never"'
check 1 codex sub AGENTS.md -m 'x sandbox_mode=danger-full-access' -c 'approval_policy="never"'
check 1 codex sub AGENTS.md -m -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"'
for f in "-c|model=\"x\"" "-c|a=b|-c|c=d"; do
  IFS='|' read -r a b c d <<EOF
$f
EOF
  set -- -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' "$a" "$b"
  [ -n "$c" ] && set -- "$@" "$c" "$d"
  check 0 codex sub AGENTS.md "$@"
done
for f in --json "-p|dev" "-m|x" "--config=k=v" "-ck=v" "--" "word" "-c" "-c|novalue" "-c|-m=x"; do
  IFS='|' read -r a b <<EOF
$f
EOF
  set -- -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' "$a"
  [ -n "$b" ] && set -- "$@" "$b"
  check 1 codex sub AGENTS.md "$@"
done
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' -s workspace-write
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' -- -s
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' -sworkspace-write
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' extra
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' -m
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' -C /tmp
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -c 'approval_policy="never"' --sandbox=read-only
check 1 codex sub AGENTS.md -- --dangerously-bypass-approvals-and-sandbox
check 1 codex sub AGENTS.md -c 'sandbox_mode="workspace-write"' -- -c 'approval_policy="never"'
check 1 codex subb AGENTS.md --dangerously-bypass-approvals-and-sandbox
check 1 fake subb AGENTS.md
check 0 codex review AGENTS.md
check 0 codex review AGENTS.md -c 'sandbox_mode="read-only"' -c 'model_verbosity="low"'
check 1 codex review AGENTS.md -c 'sandbox_mode="danger-full-access"'
check 1 codex review AGENTS.md -c 'sandbox_mode = "workspace-write"'
check 1 codex review AGENTS.md -s workspace-write
check 1 codex review AGENTS.md --sandbox=workspace-write
check 1 codex review AGENTS.md --full-auto
check 1 codex review AGENTS.md --dangerously-bypass-approvals-and-sandbox
check 1 codex review AGENTS.md --yolo
mkdir -p docs && cp AGENTS.md docs/AGENTS.md
check 1 codex review docs/AGENTS.md
SHIP_FEATURES_CODEX_DOC_BYTES=10 SHIP_FEATURES_CODEX=$stub sh "$skill/adapters/codex.sh" check sub AGENTS.md --dangerously-bypass-approvals-and-sandbox > "$tmp/out"
expect $? 1 "$tmp/out" "" "codex check with an AGENTS.md larger than the budget"
: > AGENTS.override.md
check 1 codex review AGENTS.md
exit 0
