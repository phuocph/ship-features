#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
fake="$skill/adapters/fake.sh"
probe="$scripts/probe-worktree.sh"
review_jq="$skill/schemas/review.jq"
tmp=$(cd "$(mktemp -d)" && pwd -P)
pids=''
trap 'for p in $pids; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"' EXIT
fail() { echo "  adapter_contract_test: $*" >&2; exit 1; }
export SHIP_FEATURES_HEARTBEAT_SECONDS=1

git init -q --bare "$tmp/origin.git"
git init -q -b main "$tmp/repo"
cd "$tmp/repo" || exit 1
git config user.name t
git config user.email t@example.com
printf '# Rules\n\n## Review guidelines\n\nFlag each defect.\n' > AGENTS.md
printf 'tmp/\n' > .gitignore
git add . && git commit -qm 'Add the rules'
git remote add origin "$tmp/origin.git" && git push -q origin main && git fetch -q origin
sd="$tmp/repo/tmp/ship-features"
run=20261206-0930-a3f1
run_dir="$sd/runs/$run"

sh "$probe" create "$sd" "$run" origin/main > "$tmp/probe.json" || fail "probe create: $(cat "$tmp/probe.json")"
wt=$(jq -r .path "$tmp/probe.json")
[ -d "$wt" ] || fail "probe worktree missing"
[ "$(git -C "$wt" rev-list --count origin/main..HEAD)" -eq 1 ] || fail "probe worktree does not have one commit"
[ "$(git -C "$wt" diff --numstat origin/main HEAD)" = "$(printf '1\t0\tship-features-probe-%s.txt' "$run")" ] || fail "probe commit does not add one line to a new file"
sh "$probe" create "$sd" "$run" origin/main > /dev/null && fail "a second probe of one run passed"

one_json() {
  [ "$(wc -l < "$1" | tr -d ' ')" -eq 1 ] || fail "$2: stdout has $(wc -l < "$1" | tr -d ' ') lines, 1 expected: $(cat "$1")"
  jq -e 'type == "object"' "$1" > /dev/null 2>&1 || fail "$2: stdout is not one JSON object: $(cat "$1")"
}

files_ok() {
  prefix=$1
  label=$2
  for ext in claim pid heartbeat log events.jsonl session.json errors exit result.json; do
    [ -e "$prefix.$ext" ] || fail "$label: $prefix.$ext missing"
  done
  jq -e 'has("agent") and has("session_id") and has("model") and has("effort") and has("source")
    and (.source | has("model") and has("effort"))' "$prefix.session.json" > /dev/null || fail "$label: session.json lacks a key"
  jq -e '(.limit | type) == "boolean" and (.exit | type) == "number"' "$prefix.result.json" > /dev/null || fail "$label: result lacks limit or exit"
  [ "$(cat "$prefix.exit")" = "$(jq -r .exit "$prefix.result.json")" ] || fail "$label: exit file and result differ"
  [ "$(awk '{print NF}' "$prefix.pid")" = 3 ] || fail "$label: pid file has not 3 fields: $(cat "$prefix.pid")"
  want=$(jq -r '.session_id // "-"' "$prefix.session.json")
  [ "$(cut -d' ' -f2 "$prefix.pid")" = "$want" ] || fail "$label: pid file names session $(cut -d' ' -f2 "$prefix.pid"), $want expected"
}

out_ok() {
  one_json "$1" "$3"
  [ "$(jq -c . "$1")" = "$(jq -c . "$2.result.json")" ] || fail "$3: stdout and result.json differ"
}

review_ok() {
  jq -e -f "$review_jq" "$1" > /dev/null || fail "review.json breaks the schema: $(cat "$1")"
}

jq -e -f "$review_jq" "$root/tests/fixtures/review.json" > /dev/null || fail "the review fixture breaks review.jq"
for bad in "$root"/tests/fixtures/invalid/review-*.json; do
  jq -e -f "$review_jq" "$bad" > /dev/null && fail "review.jq accepts $bad"
done

sh "$fake" check sub AGENTS.md > "$tmp/out" || fail "check sub"
one_json "$tmp/out" check
sh "$fake" check review missing.md > "$tmp/out"
[ $? -eq 1 ] || fail "check with a missing rules file is not exit 1"
one_json "$tmp/out" "failed check"
jq -e '.ok == false and (.problem | length > 0) and (.fix | length > 0)' "$tmp/out" > /dev/null || fail "failed check lacks problem or fix"
SHIP_FEATURES_FAKE_CASE=fail sh "$fake" check sub AGENTS.md > "$tmp/out"
expect $? 1 "$tmp/out" "" "check in the fail case"
jq -e '.ok == false and .problem' "$tmp/out" > /dev/null || fail "check in the fail case has no problem"

env -u SHIP_FEATURES_FAKE_SELF sh "$fake" self > "$tmp/out"
[ $? -eq 1 ] || fail "self outside a fake session is not exit 1"
one_json "$tmp/out" "failed self"
jq -e '.session_id == null and (.problem | length > 0)' "$tmp/out" > /dev/null || fail "failed self lacks a problem"
SHIP_FEATURES_FAKE_SELF=abc sh "$fake" self > "$tmp/out" || fail "self"
jq -e '.agent == "fake" and .session_id == "abc" and has("model") and has("effort")' "$tmp/out" > /dev/null || fail "self keys"

printf 'Write the word ok to the file probe.txt and stop.\n' > "$tmp/prompt.md"
cp "$tmp/prompt.md" "$tmp/repo/tmp/prompt.md"
p="$run_dir/slice-one/turn-1"
rel_wt=$(printf '%s' "$wt" | sed "s|^$(pwd -P)/||")
CLAUDECODE=1 CODEX_THREAD_ID=parent sh "$fake" start "$rel_wt" tmp/prompt.md model-a effort-a "tmp/ship-features/runs/$run/slice-one/turn-1" > "$tmp/out" || fail "start approve with relative paths: $(cat "$tmp/out")"
out_ok "$tmp/out" "$p" start
files_ok "$p" start
[ "$(jq -r .out_prefix "$p.result.json")" = "$p" ] || fail "start result does not name the absolute prefix"
[ "$(jq -r .cwd "$p.events.jsonl")" = "$(cd "$wt" && pwd -P)" ] || fail "the agent did not run in the worktree"
[ "$(cat "$p.exit")" = 0 ] || fail "start exit"
[ ! -s "$p.errors" ] || fail "start errors: $(cat "$p.errors")"
[ "$(cat "$wt/probe.txt")" = ok ] || fail "start did not write probe.txt"
jq -e '.model == "model-a" and .effort == "effort-a"' "$p.session.json" > /dev/null || fail "start session.json values"
[ "$(jq -r .parent_session_vars "$p.events.jsonl")" = 0 ] || fail "child sees the session variables of the parent"
session=$(jq -r .session_id "$p.session.json")

cp "$p.result.json" "$tmp/result.before"
sh "$fake" start "$wt" "$tmp/prompt.md" m e "$p" > "$tmp/out"
expect $? 75 "$tmp/out" refused "a used out prefix is not refused: $(cat "$tmp/out")"
cmp -s "$p.result.json" "$tmp/result.before" || fail "a refused start changed the files of the old turn"
[ "$(cat "$p.exit")" = 0 ] || fail "a refused start changed the exit file of the old turn"
sh "$fake" review "$wt" origin/main m e "$p" AGENTS.md '## Review guidelines' > "$tmp/out"
[ $? -eq 75 ] || fail "a review with a used out prefix is not refused"
[ ! -e "$p.prompt" ] || fail "a refused review wrote a prompt"

sh "$fake" stop "$p" > "$tmp/out" || fail "stop of an ended turn"
[ "$(jq -r .result "$tmp/out")" = ended ] || fail "stop of an ended turn is not ended: $(cat "$tmp/out")"
sleep 300 & other=$!
pids="$pids $other"
cp "$p.pid" "$tmp/pid.before"
printf '%s %s %s\n' "$other" "$session" "$(ps -o lstart= -p "$other" | tr -s ' ' '_' | sed 's/^_//; s/_$//')" > "$p.pid"
sh "$fake" stop "$p" > /dev/null
kill -0 "$other" 2> /dev/null || fail "stop of an ended turn killed the process of its saved pid"
cp "$tmp/pid.before" "$p.pid"
kill "$other"
wait "$other" 2> /dev/null

p2="$run_dir/slice-one/turn-2"
printf 'Continue.\n' > "$tmp/message.md"
sh "$fake" send "$session" "$wt" "$tmp/message.md" "$p2" > "$tmp/out" || fail "send"
out_ok "$tmp/out" "$p2" send
files_ok "$p2" send
jq -e --arg s "$session" '.session_id == $s and .model == "model-a" and .effort == "effort-a"' "$p2.session.json" > /dev/null || fail "send keeps the session and its model"

r="$run_dir/slice-one/review-pr1-r1"
sh "$fake" review "$wt" origin/main default default "$r" AGENTS.md '## Review guidelines' > "$tmp/out" || fail "review approve"
out_ok "$tmp/out" "$r" review
files_ok "$r" review
review_ok "$r.review.json"
jq -e '.verdict == "correct" and (.findings | length) == 0' "$r.review.json" > /dev/null || fail "approve case verdict"
jq -e '.model == "fake-model"' "$r.session.json" > /dev/null || fail "default model is not the reported model"

r2="$run_dir/slice-one/review-pr1-r2"
SHIP_FEATURES_FAKE_CASE=findings sh "$fake" review "$wt" origin/main m e "$r2" AGENTS.md '## Review guidelines' > /dev/null || fail "review findings"
files_ok "$r2" review
review_ok "$r2.review.json"
jq -e '.verdict == "incorrect" and (.findings | length) == 2 and (.findings[1] | has("priority")) and .findings[1].priority == null' "$r2.review.json" > /dev/null || fail "findings case"

r3="$run_dir/slice-one/review-pr1-r3"
SHIP_FEATURES_FAKE_CASE=invalid sh "$fake" review "$wt" origin/main m e "$r3" AGENTS.md '## Review guidelines' > "$tmp/out"
[ $? -eq 1 ] || fail "a review with an invalid result is not exit 1"
[ ! -e "$r3.review.json" ] || fail "an invalid review result was published"
grep -q 'breaks review.schema.json' "$r3.errors" || fail "an invalid review result has no error line"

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
    out_ok "$tmp/out" "$q" "$verb $c"
    files_ok "$q" "$verb $c"
    [ "$(cat "$q.exit")" = "$status" ] || fail "$verb $c exit file"
    [ -s "$q.errors" ] || fail "$verb $c has no error line"
    [ -e "$q.review.json" ] && fail "$verb $c wrote review.json"
    if [ "$c" = limit ]; then want=true; else want=false; fi
    [ "$(jq -r .limit "$q.result.json")" = "$want" ] || fail "$verb $c limit is not $want"
  done
done

w="$run_dir/slice-one/turn-write"
mkdir -p "$w.session.json"
sh "$fake" start "$wt" "$tmp/prompt.md" m e "$w" > "$tmp/out" 2> /dev/null
[ $? -eq 70 ] || fail "a turn that cannot write session.json is not exit 70"
[ "$(cat "$w.exit")" = 70 ] || fail "the exit file of a turn that cannot write session.json is not 70"

h="$run_dir/slice-one/turn-3"
h2="$run_dir/slice-one/turn-3b"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h" > "$tmp/hang.out" 2> /dev/null & ha=$!
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$h2" > "$tmp/hang2.out" 2> /dev/null & hb=$!
pids="$pids $ha $hb"
i=0
while [ "$i" -lt 20 ]; do
  [ -s "$tmp/hang.out" ] || [ -s "$tmp/hang2.out" ] && break
  sleep 1; i=$((i + 1))
done
if [ -s "$tmp/hang.out" ]; then refused=$tmp/hang.out; live=$h2; live_pid=$hb; live_out=$tmp/hang2.out; else refused=$tmp/hang2.out; live=$h; live_pid=$ha; live_out=$tmp/hang.out; fi
wait_for "$live.heartbeat"
[ "$(jq -r .result "$refused")" = refused ] || fail "one of two parallel sends was not refused: $(cat "$refused")"
[ -s "$live.pid" ] || fail "hang has no pid file"
sleep 2
[ "$(wc -l < "$live.heartbeat" | tr -d ' ')" -ge 2 ] || fail "heartbeat does not repeat"
[ -e "$live.exit" ] && fail "hang wrote an exit file"
sh "$fake" send "$session" "$wt" "$tmp/message.md" "$run_dir/slice-one/turn-4" > "$tmp/out" && fail "send during a live turn passed"
[ "$(jq -r .result "$tmp/out")" = refused ] || fail "send during a live turn was not refused"
[ -e "$run_dir/slice-one/turn-4.exit" ] && fail "refused send wrote files"
sh "$fake" stop "$live" > "$tmp/out" || fail "stop"
[ "$(jq -r .result "$tmp/out")" = stopped ] || fail "stop result"
[ -f "$live.exit" ] || fail "stop left no exit file"
[ "$(cat "$live.exit")" != 0 ] || fail "stopped turn has exit 0"
wait "$live_pid" 2> /dev/null
one_json "$live_out" "stopped send"

gd=$(git rev-parse --path-format=absolute --git-common-dir)
old=$(jq -nc --arg p "$p2" --arg s "$session" '{session: $s, out_prefix: $p}' | git --git-dir="$gd" hash-object -w --stdin)
git --git-dir="$gd" update-ref "refs/ship-features/sessions/$session" "$old"
pause="$tmp/pause"
mkdir -p "$pause"
: > "$pause/session.wait"
a="$run_dir/slice-one/turn-5"
b="$run_dir/slice-one/turn-6"
SHIP_FEATURES_TEST_PAUSE_DIR=$pause sh "$fake" send "$session" "$wt" "$tmp/message.md" "$a" > "$tmp/a.out" 2> /dev/null & pa=$!
pids="$pids $pa"
wait_for "$pause/session.reached"
rm -f "$pause/session.wait"
SHIP_FEATURES_FAKE_CASE=hang sh "$fake" send "$session" "$wt" "$tmp/message.md" "$b" > "$tmp/b.out" 2> /dev/null & pb=$!
pids="$pids $pb"
wait_for "$b.heartbeat"
: > "$pause/session.go"
wait "$pa"
[ "$(jq -r .result "$tmp/a.out")" = refused ] || fail "a send that lost the session race ran: $(cat "$tmp/a.out")"
sh "$fake" stop "$b" > /dev/null || fail "stop of the race winner"
wait "$pb" 2> /dev/null

sh "$probe" remove "$sd" "$tmp/repo" > /dev/null && fail "remove of a worktree that is not a probe passed"
git -C "$wt" checkout -q -b moved
sh "$probe" remove "$sd" "$wt" > /dev/null && fail "remove of a probe worktree on another branch passed"
[ -d "$wt" ] || fail "a refused remove deleted the worktree"
git -C "$wt" checkout -q "ship-features-probe-$run"
sh "$probe" remove "$sd" "$wt" > "$tmp/out" || fail "probe remove: $(cat "$tmp/out")"
[ -d "$wt" ] && fail "probe worktree still exists"
git show-ref --verify --quiet "refs/heads/ship-features-probe-$run" && fail "probe branch still exists"
git --git-dir="$gd" show-ref --verify --quiet "refs/ship-features/probes/$run" && fail "probe record still exists"

run2=20261206-0931-b4c2
mkdir -p "$gd/info"
printf 'ship-features-probe-*.txt filter=broken\n' > "$gd/info/attributes"
git config filter.broken.clean false
git config filter.broken.required true
sh "$probe" create "$sd" "$run2" origin/main > "$tmp/out" 2> /dev/null && fail "a probe with a failing git add passed"
[ -d "$sd/runs/$run2/probe/worktree" ] && fail "a failed probe left its worktree"
git show-ref --verify --quiet "refs/heads/ship-features-probe-$run2" && fail "a failed probe left its branch"
git --git-dir="$gd" show-ref --verify --quiet "refs/ship-features/probes/$run2" && fail "a failed probe left its record"
rm "$gd/info/attributes"
git config --unset filter.broken.clean
git config --unset filter.broken.required
sh "$probe" create "$sd" "$run2" origin/main > "$tmp/out" || fail "probe create after a rollback: $(cat "$tmp/out")"
sh "$probe" remove "$sd" "$(jq -r .path "$tmp/out")" > /dev/null || fail "remove of the second probe"

run3=20261206-0932-c5d3
printf 'x\n' > "ship-features-probe-$run3.txt"
git add . && git commit -qm 'Add a file' && git push -q origin main && git fetch -q origin
sh "$probe" create "$sd" "$run3" origin/main > "$tmp/out" && fail "a probe whose file is in the base passed"
grep -q 'already has' "$tmp/out" || fail "a probe whose file is in the base has no reason: $(cat "$tmp/out")"

fakebin="$tmp/bin/agent"
mkdir -p "$tmp/bin"
cat > "$fakebin" <<'SH'
#!/bin/sh
case "$1 ${2:-}" in "login status") exit 0 ;; "auth status") echo '{"loggedIn":true}'; exit 0 ;; esac
[ "$1" = --version ] && { echo "agent 1.0"; exit 0; }
cat > /dev/null
printf '{"type":"system","subtype":"init","session_id":"s-1","model":"m-1","cwd":"%s"}\n' "$(pwd -P)"
printf '{"type":"thread.started","thread_id":"t-1"}\n'
printf '{"type":"result","is_error":false,"result":"ok"}\n'
SH
chmod +x "$fakebin"
sh "$probe" create "$sd" 20261206-0933-d6e4 origin/main > "$tmp/probe2.json" || fail "probe for the CLI adapters"
wt2=$(jq -r .path "$tmp/probe2.json")
rel_wt2=$(printf '%s' "$wt2" | sed "s|^$(pwd -P)/||")
for agent in claude codex; do
  q="tmp/ship-features/runs/$run/slice-cli/$agent-1"
  CODEX_HOME="$tmp/codex-home" CLAUDE_CONFIG_DIR="$tmp/claude-home" SHIP_FEATURES_CODEX=$fakebin SHIP_FEATURES_CLAUDE=$fakebin \
    sh "$skill/adapters/$agent.sh" start "$rel_wt2" tmp/prompt.md default default "$q" > "$tmp/out" || fail "$agent start with relative paths: $(cat "$tmp/out")"
  one_json "$tmp/out" "$agent start"
  abs="$tmp/repo/$q"
  [ -e "$abs.exit" ] || fail "$agent start did not write its files at the prefix of the main checkout"
  [ "$(jq -r 'select(.cwd) | .cwd' "$abs.events.jsonl")" = "$(cd "$wt2" && pwd -P)" ] || fail "$agent did not run in the worktree"
done

printf 'x\n' > "$tmp/docs-rules.md"
mkdir -p docs && cp AGENTS.md docs/AGENTS.md
SHIP_FEATURES_CODEX=$fakebin sh "$skill/adapters/codex.sh" check review docs/AGENTS.md > "$tmp/out"
expect $? 1 "$tmp/out" "" "codex check passed a rules file that a Codex review does not load"
jq -e '.ok == false and .fix' "$tmp/out" > /dev/null || fail "the codex check of a wrong rules file has no fix"
SHIP_FEATURES_CODEX=$fakebin sh "$skill/adapters/codex.sh" check review AGENTS.md > "$tmp/out" || fail "codex check of the root AGENTS.md: $(cat "$tmp/out")"
: > AGENTS.override.md
SHIP_FEATURES_CODEX=$fakebin sh "$skill/adapters/codex.sh" check review AGENTS.md > "$tmp/out"
[ $? -eq 1 ] || fail "codex check passed with AGENTS.override.md"
exit 0
