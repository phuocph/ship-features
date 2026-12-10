#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tests/helpers.sh"
deploy_sh="$scripts/deploy.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
pids=''
trap 'exec 2> /dev/null; for p in $pids; do kill -9 "$p"; done; rm -rf "$tmp"' EXIT
fail() { echo "  deploy_command_test: $*" >&2; exit 1; }
repo="$tmp/repo" run="$tmp/run dir" wt="$tmp/work trees/r1.deploy-1"
mkdir -p "$run"
git init -q -b main "$repo" || fail "cannot create the test repository"
commit() { git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$1" && git -C "$repo" rev-parse HEAD; }
if ! { commit base > /dev/null && merge=$(commit merge) && commit later > /dev/null; }; then fail "cannot commit the base"; fi
printf '#!/bin/sh\ntouch "%s/post-checkout.ran"\n' "$tmp" > "$repo/.git/hooks/post-checkout"
chmod +x "$repo/.git/hooks/post-checkout"
git -C "$repo" worktree add -q --detach "$tmp/control" HEAD 2> /dev/null
[ -e "$tmp/post-checkout.ran" ] || fail "the post-checkout hook of the test repository does not run"
rm -f "$tmp/post-checkout.ran"

fence=$(printf '\140\140\140')
block() {
  sed -n '/^## Deploy by command$/,/^## /p' "$root/skills/ship-features/deploy.md" | sed -n "/$1/,/$2/p" |
    sed -n "/^ *${fence}bash\$/,/^ *${fence}\$/p" | grep -v "$fence" |
    sed -e 's/^ *//' -e "s|<main checkout>|$repo|g" -e "s|<deploy worktree>|$wt|g" -e "s|<merge_sha>|$merge|g" \
      -e "s|<skill>|$root/skills/ship-features|g" -e "s|<run directory>|$run|g" -e "s|<out prefix>|$prefix|g" -e "s|<limit seconds>|$3|g" > "$tmp/block.sh"
  grep -q . "$tmp/block.sh" || fail "deploy.md has no command between $1 and $2"
  (cd "$tmp" && sh -e "$tmp/block.sh" > /dev/null 2>&1)
}

ledger() { jq -n --arg c "$1" '{config: {deploy: {command: $c}}}' > "$run/run.json"; }

prefix="$run/deploy-1"
block '^2\. \*\*Worktree\.\*\*' '^3\. \*\*Start\.\*\*' 0 || fail "the worktree command failed: $(cat "$tmp/block.sh")"
[ "$(git -C "$wt" rev-parse HEAD)" = "$merge" ] || fail "the deploy worktree is not at the merge SHA"
git -C "$wt" symbolic-ref -q HEAD > /dev/null && fail "the deploy worktree has a branch"
[ ! -e "$tmp/post-checkout.ran" ] || fail "the worktree command ran the post-checkout hook of the repository"

ledger "printf '%s\\n' 'a \"b\" \$c' && pwd -P && git rev-parse HEAD"
now=$(date +%s)
block '^3\. \*\*Start\.\*\*' '^4\. \*\*Wait\.\*\*' 20 || fail "the start command failed: $(cat "$tmp/block.sh")"
grep -q 'nohup' "$tmp/block.sh" || fail "the start command is not detached"
sh "$scripts/wait.sh" "$prefix" "$now" 30 0 > "$tmp/out"
expect $? 0 "$tmp/out" "done" "a deploy that passes"
[ "$(jq -c '[.exit, .time_limit, .log]' "$prefix.result.json")" = "$(jq -nc --arg l "$prefix.log" '[0, false, $l]')" ] || fail "the result of a passed deploy: $(cat "$prefix.result.json")"
[ "$(sed -n 1p "$prefix.log")" = "a \"b\" \$c" ] || fail "the command does not run as the config gives it: $(cat "$prefix.log")"
[ "$(sed -n 2p "$prefix.log")" = "$wt" ] || fail "the command does not run in the deploy worktree: $(cat "$prefix.log")"
[ "$(sed -n 3p "$prefix.log")" = "$merge" ] || fail "the command does not see the merge SHA: $(cat "$prefix.log")"

block '^6\. \*\*Remove\.\*\*' '^7\. \*\*Result\.\*\*' 0 || fail "the remove command failed: $(cat "$tmp/block.sh")"
[ ! -d "$wt" ] || fail "the remove command left the deploy worktree"
mkdir -p "$wt"

prefix="$run/deploy-2"
ledger 'echo no deploy; exit 3'
sh "$deploy_sh" "$run/run.json" "$prefix" "$wt" 20 > "$tmp/out"
expect $? 3 "$tmp/out" "" "a command that exits 3"
[ "$(jq -c '[.exit, .time_limit]' "$prefix.result.json")" = '[3,false]' ] || fail "the result of a failed deploy: $(cat "$prefix.result.json")"
[ "$(cat "$prefix.exit")" = 3 ] || fail "the exit file of a failed deploy: $(cat "$prefix.exit")"

prefix="$run/deploy-3"
ledger 'sleep 3'
now=$(date +%s)
sh "$deploy_sh" "$run/run.json" "$prefix" "$wt" 20 > "$tmp/out3" &
pids="$pids $!"
wait_for "$prefix.pid"
sh "$scripts/wait.sh" "$prefix" "$now" 1 0 > "$tmp/out"
expect $? 1 "$tmp/out" timeout "a deploy that runs"
sh "$scripts/wait.sh" "$prefix" "$now" 20 0 > "$tmp/out"
expect $? 0 "$tmp/out" "done" "a deploy that ended"

prefix="$run/deploy-4"
ledger 'sh -c '\''trap "" TERM; sleep 300 & echo $! > grandchild; wait'\'' & echo $! > child; wait'
SHIP_FEATURES_STOP_GRACE=1 sh "$deploy_sh" "$run/run.json" "$prefix" "$wt" 2 > "$tmp/out"
expect $? 124 "$tmp/out" "" "a deploy that passes its time limit"
[ "$(jq -r .time_limit "$prefix.result.json")" = true ] || fail "the result has no time limit: $(cat "$prefix.result.json")"
[ "$(cat "$prefix.exit")" = 124 ] || fail "the exit file of a time limit: $(cat "$prefix.exit")"
for kind in child grandchild; do
  p=$(cat "$wt/$kind") || fail "the command wrote no $kind pid"
  pids="$pids $p"
  i=0
  while ! gone "$p" && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
  gone "$p" || fail "the $kind of the command runs after the time limit"
done
exit 0
