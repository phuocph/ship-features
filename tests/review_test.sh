#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  review_test: $*" >&2; exit 1; }
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
main="$tmp/My Shop" worktree_dir="../My Shop.worktrees" state_dir=tmp/ship-features
wt="$main/$worktree_dir/r1-s1" run="$main/$state_dir/runs/r1"
hist="$wt/var/review" out="$run/slice-s1/review-pr7-r1-t1"
git init -q --bare "$tmp/origin.git" || fail "cannot create the origin"
git init -q -b main "$main" || fail "cannot create the main checkout"
git -C "$main" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base || fail "cannot commit the base"
if ! { git -C "$main" remote add origin "$tmp/origin.git" && git -C "$main" push -q origin main; }; then fail "cannot push the base"; fi
git -C "$main" worktree add -q --detach "$wt" main || fail "cannot add the worktree"
head=$(git -C "$wt" rev-parse HEAD)
mkdir -p "$run/slice-s1" "$hist"
echo stale > "$hist/old.md"
fence=$(printf '\140\140\140')
block() {
  sed -n "/$1/,/$2/p" "$root/skills/ship-features/review.md" | sed -n "/^ *${fence}bash\$/,/^ *${fence}\$/p" | grep -v -e "$fence" | sed -e 's/^   //' \
    -e "s|<worktree>|$wt|g" -e "s|<head sha>|$head|g" -e 's|<base.remote>|origin|g' -e 's|<base.branch>|main|g' -e 's|<review.history_dir>|var/review|g' \
    -e "s|<run directory>|$run|g" -e 's/<id>/s1/g' -e 's/<number>/7/g' -e "s|<out>|$3|g" -e 's/<review.blocking>/[0,1]/g' \
    -e 's/ <review.flags.<review agent> ...>//' -e "s|<skill>|$root/skills/ship-features|g" -e 's/<review agent>/fake/g' -e 's/<review model>/m/g' -e 's/<review effort>/e/g' \
    -e 's/<rules.file>/AGENTS.md/g' -e 's/<review.rules_heading>/## Review/g' > "$tmp/block.sh"
}
prep() {
  rm -f "$out".*
  block '^2\. \*\*Run the review\.\*\*' '^3\. \*\*Find a failed run' "$out"
  (cd "$main" && sh -e "$tmp/block.sh" > /dev/null 2>&1) || fail "the preparation failed: $(cat "$tmp/block.sh")"
  i=0
  while [ ! -s "$out.exit" ] && [ "$i" -lt 20 ]; do sleep 1; i=$((i + 1)); done
  [ "$(cat "$out.exit" 2> /dev/null)" = 0 ] || fail "the review of point 2 did not pass with the worktree path of the ledger: $(cat "$out.out" "$out.errors" 2> /dev/null)"
  [ -s "$out.review.json" ] || fail "the review of point 2 wrote no review.json"
  [ "$(jq -r 'select(.type == "fake") | .cwd' "$out.events.jsonl")" = "$(cd "$wt" && pwd -P)" ] || fail "the reviewer did not run in the slice worktree: $(cat "$out.events.jsonl")"
}
prep
[ "$(jq -r 'select(.type == "fake") | .review_history' "$out.events.jsonl")" = var/review ] || fail "the reviewer did not get review.history_dir var/review: $(cat "$out.events.jsonl")"
[ ! -e "$hist/old.md" ] || fail "the preparation kept a file of the old history directory"
[ -z "$(ls -A "$hist")" ] || fail "the first round copied a file to the history directory: $(ls -A "$hist")"
echo 'comment of round 0' > "$run/slice-s1/review-pr7-r0-t1.comment.md"
prep
grep -q 'replies.md' "$tmp/block.sh" || fail "review.md point 2 copies no replies file"
[ "$(cat "$hist/review-pr7-r0-t1.comment.md" 2> /dev/null)" = 'comment of round 0' ] || fail "the preparation did not copy the comment of round 0 to the history directory of the worktree"
[ ! -e "$hist/replies.md" ] || fail "the preparation wrote replies.md without a replies file"
printf '%s\n' '[P1] Symlink in the run directory. A run directory is never a link.' > "$run/slice-s1/review-pr7-replies.md"
prep
[ "$(cat "$hist/replies.md" 2> /dev/null)" = "$(cat "$run/slice-s1/review-pr7-replies.md")" ] || fail "the history directory has no copy of the replies file"
[ "$(cat "$out.head")" = "$head" ] || fail "the preparation did not write the head"
verdict() {
  o="$run/slice-s1/review-pr7-r$1-t1"
  jq -nc --arg v "$2" --argjson f "[$3]" '{verdict: $v, findings: $f}' > "$o.review.json"
  printf '%s\n' "$4" > "$o.dismissed.json"
  block '^5\. \*\*Read the verdict\.\*\*' '^   \*\*Real use\.\*\*' "$o"
  got=$(sh "$tmp/block.sh" | jq -c '{approved, send: [.send[] | "\(.title) \(.file)"], follow_ups: [.follow_ups[].title]}')
  [ "$got" = "$5" ] || fail "$6: $got"
}
f() { jq -nc --arg t "$1" --argjson p "$2" --arg f "${3:-a.sh}" '{title: $t, priority: $p, file: $f}'; }
p1=$(f '[P1] Symlink in the run directory' 1) p2=$(f '[P2] A slow loop' 2) p0=$(f '[P0] Data loss' 0) tag=$(f '[P1] Tag only' null) p1b=$(f '[P1] Symlink in the run directory' 1 b.sh)
verdict 1 incorrect "$p1,$p2" '[{"index": 0, "reason": "A run directory is never a link."}]' '{"approved":true,"send":["[P2] A slow loop a.sh"],"follow_ups":["[P2] A slow loop"]}' "a dismissed P1 and an open P2"
verdict 2 incorrect "$p1,$p2" '[]' '{"approved":false,"send":["[P1] Symlink in the run directory a.sh"],"follow_ups":["[P2] A slow loop"]}' "round 2 with the title of a finding that round 1 dismissed"
verdict 3 incorrect "$p1,$p0" '[{"index": 0, "reason": "r"}]' '{"approved":false,"send":["[P0] Data loss a.sh"],"follow_ups":[]}' "a dismissed P1 and an open P0"
verdict 4 incorrect "$p2" '[]' '{"approved":false,"send":["[P2] A slow loop a.sh"],"follow_ups":["[P2] A slow loop"]}' "an incorrect verdict with an open P2 only"
verdict 5 correct "$p1,$p1b" '[{"index": 1, "reason": "r"}]' '{"approved":false,"send":["[P1] Symlink in the run directory a.sh"],"follow_ups":[]}' "two findings with one title and one dismissal"
verdict 6 correct "$tag" '[]' '{"approved":false,"send":["[P1] Tag only a.sh"],"follow_ups":[]}' "a P1 tag without a priority"
verdict 7 correct "$p2" '[]' '{"approved":true,"send":["[P2] A slow loop a.sh"],"follow_ups":["[P2] A slow loop"]}' "a correct verdict with an open P2 only"
exit 0
