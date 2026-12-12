#!/bin/sh
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
skill="$root/skills/ship-features"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "  merge_pr_flow_test: $*" >&2; exit 1; }

fence=$(printf '\140\140\140')
block() {
  sed -n "/$1/,/$2/p" "$skill/merge-pr.md" |
    sed -n "/^${fence}bash$/,/^${fence}$/p" | sed '1d;$d'
}
block '^## Arguments$' '^## Start$' > "$tmp/args.sh"
args() {
  out=$(printf '%s\n' "$1" | sh "$tmp/args.sh") || fail "argument check failed for $1"
  got=$(printf '%s\n' "$out" | jq -c .) || fail "argument check returned invalid JSON"
  [ "$got" = "$2" ] || fail "argument check gave $got for $1"
}
args '{"merge_pr":[],"flags":[],"inputs":["orders.md"]}' '{"mode":"normal"}'
args '{"merge_pr":["42"],"flags":["--config","--dry-run"],"inputs":[]}' '{"mode":"pull-request","number":"42","review":true}'
args '{"merge_pr":["42"],"flags":["--no-review","--no-deploy"],"inputs":[]}' '{"mode":"pull-request","number":"42","review":false}'
args '{"merge_pr":[],"flags":["--no-review"],"inputs":[]}' '{"error":"--no-review needs --merge-pr"}'
for values in '[null]' '["0"]' '["-2"]' '["abc"]' '["42","43"]'; do
  args "{\"merge_pr\":$values,\"flags\":[],\"inputs\":[]}" '{"error":"--merge-pr needs one positive pull request number"}'
done
args '{"merge_pr":["42"],"flags":["--run","--no-merge","--hammer"],"inputs":["orders.md","ABC-12"]}' \
  '{"error":"--merge-pr cannot be used with","conflicts":["--run","--no-merge","--hammer","orders.md","ABC-12"]}'

# Keep the positional parameters literal in the generated script.
# shellcheck disable=SC2016
block '^### Publish decision$' '^## Local CI$' |
  sed -e 's/"<live head>"/"$1"/' -e 's/"<old head>"/"$2"/' -e 's/"<candidate>"/"$3"/' -e 's/"<published>"/"$4"/' > "$tmp/publish.sh"
old=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
candidate=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
moved=cccccccccccccccccccccccccccccccccccccccc
[ "$(sh "$tmp/publish.sh" "$old" "$old" "$candidate" false)" = push ] || fail "old head did not permit the saved lease"
[ "$(sh "$tmp/publish.sh" "$candidate" "$old" "$candidate" false)" = verify ] || fail "published candidate retried the push"
[ "$(sh "$tmp/publish.sh" "$moved" "$old" "$candidate" false)" = head_changed ] || fail "a third head did not stop"
[ "$(sh "$tmp/publish.sh" "$old" "$old" "$candidate" true)" = head_changed ] || fail "a reset to the old head did not stop"

# A saved exit lets Resume distinguish a failed command from a missing run.
# shellcheck disable=SC2016
block '^## Local CI$' '^## Stop without merging$' |
  sed -n '/^ci_command=/,$p' |
  sed -e 's|<run directory>|$1|g' -e 's|<worktree>|$2|g' -e 's|<CI log>|$1/ci.log|g' -e 's|<CI exit>|$1/ci.exit|g' > "$tmp/ci.sh"
worktree="$tmp/CI worktree"
mkdir "$worktree" || fail "cannot make local CI worktree"
jq -n '{config: {ci: {command: "pwd; exit 7"}}}' > "$tmp/run.json" || fail "cannot write the local CI fixture"
code=0
sh "$tmp/ci.sh" "$tmp" "$worktree" || code=$?
[ "$code" = 7 ] || fail "the local CI command lost its exit status"
[ "$(cat "$tmp/ci.exit")" = 7 ] || fail "no exit status for Resume"
[ "$(cat "$tmp/ci.log")" = "$worktree" ] || fail "the local CI command ran outside the worktree"

# A resumed comment uses the completed round and distinguishes a fresh run.
sed -n '/^   heading=/,/|| exit 1/p' "$skill/review.md" |
  sed -e 's/<id>/pr-42/' -e 's/<number>/42/' -e 's|<run directory>|.|' > "$tmp/heading.sh"
cat >> "$tmp/heading.sh" <<'HEADING'
printf '%s\n' "$heading"
HEADING
run_id=20261212-1921-abcd1234
jq -n --arg run "$run_id" --arg head "$old" '{
  run_id: $run,
  slices: {"pr-42": {spec: null, prs: [{number: 42, round: 1, try: 0, reviewed_sha: $head}]}}
}' > "$tmp/run.json" || fail "cannot write the review fixture"
heading=$(cd "$tmp" && sh "./heading.sh") || fail "cannot reconstruct the review heading"
[ "$heading" = "### Review, round 1, head $old, run $run_id" ] || fail "resume gave a different review heading"
