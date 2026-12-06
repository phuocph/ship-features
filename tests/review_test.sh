#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  review_test: $*" >&2; exit 1; }
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
main="$tmp/My Shop" rel="../My Shop.worktrees/r1-s1" state_dir=tmp/ship-features
run="$main/$state_dir/runs/r1" wt="$tmp/My Shop.worktrees/r1-s1" hist="$tmp/My Shop.worktrees/r1-s1/tmp/review"
git init -q --bare "$tmp/origin.git" || fail "cannot create the origin"
git init -q -b main "$main" || fail "cannot create the main checkout"
git -C "$main" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base || fail "cannot commit the base"
if ! { git -C "$main" remote add origin "$tmp/origin.git" && git -C "$main" push -q origin main; }; then fail "cannot push the base"; fi
git -C "$main" worktree add -q --detach "$rel" main || fail "cannot add the worktree"
head=$(git -C "$wt" rev-parse HEAD)
mkdir -p "$run/slice-s1" "$hist"
echo stale > "$hist/old.md"
echo 'comment of round 1' > "$run/slice-s1/review-pr7-r1-t1.comment.md"
fence=$(printf '\140\140\140')
block() {
  sed -n "/$1/,/$2/p" "$root/skills/ship-features/review.md" | sed -n "/^ *${fence}bash\$/,/^ *${fence}\$/p" | grep -v -e "$fence" -e nohup | sed -e 's/^   //' \
    -e "s|<worktree>|$rel|g" -e "s|<head sha>|$head|g" -e 's|<base.remote>|origin|g' -e 's|<base.branch>|main|g' -e 's|<review.history_dir>|tmp/review|g' \
    -e "s|<run directory>|$run|g" -e 's/<id>/s1/g' -e 's/<number>/7/g' -e "s|<out>|$run/slice-s1/out|g" -e "s|<replies>|$3|g" -e 's/<review.blocking>/[0,1]/g' > "$tmp/block.sh"
}
prep() {
  block '^2\. \*\*Run the review\.\*\*' '^3\. \*\*Find a failed run' ''
  (cd "$main" && sh -e "$tmp/block.sh" > /dev/null 2>&1) || fail "the preparation failed: $(cat "$tmp/block.sh")"
}
prep
grep -q 'replies.md' "$tmp/block.sh" || fail "review.md point 2 copies no replies file"
[ ! -e "$hist/old.md" ] || fail "the preparation kept a file of the old history directory"
[ "$(cat "$hist/review-pr7-r1-t1.comment.md" 2> /dev/null)" = 'comment of round 1' ] || fail "the preparation did not copy the comment of round 1 to the history directory of the worktree"
[ ! -e "$hist/replies.md" ] || fail "the preparation wrote replies.md without a replies file"
printf '%s\t%s\n' '[P1] Symlink in the run directory' 'A run directory is never a link.' > "$run/slice-s1/review-pr7-replies.md"
prep
[ "$(cat "$hist/replies.md" 2> /dev/null)" = "$(cat "$run/slice-s1/review-pr7-replies.md")" ] || fail "the history directory has no copy of the replies file"
[ "$(cat "$run/slice-s1/out.head")" = "$head" ] || fail "the preparation did not write the head"
verdict() {
  jq -nc --arg v "$1" --argjson f "[$2]" '{verdict: $v, findings: $f}' > "$run/slice-s1/out.review.json"
  block '^5\. \*\*Read the verdict\.\*\*' '^   \*\*Real use\.\*\*' "$3"
  got=$(sh "$tmp/block.sh" | jq -c '{approved, send: [.send[].title], follow_ups: [.follow_ups[].title]}')
  [ "$got" = "$4" ] || fail "$5: $got"
}
f() { jq -nc --arg t "$1" --argjson p "$2" '{title: $t, priority: $p}'; }
replies="$run/slice-s1/review-pr7-replies.md" p1=$(f '[P1] Symlink in the run directory' 1) p2=$(f '[P2] A slow loop' 2) p0=$(f '[P0] Data loss' 0) tag=$(f '[P1] Tag only' null) short=$(f '[P1] Symlink' 1)
verdict incorrect "$p1,$p2" "$replies" '{"approved":true,"send":["[P2] A slow loop"],"follow_ups":["[P2] A slow loop"]}' "a dismissed P1 and an open P2"
verdict incorrect "$p1,$p2" /dev/null '{"approved":false,"send":["[P1] Symlink in the run directory"],"follow_ups":["[P2] A slow loop"]}' "an open P1 and an open P2"
verdict incorrect "$p1,$p0" "$replies" '{"approved":false,"send":["[P0] Data loss"],"follow_ups":[]}' "a dismissed P1 and an open P0"
verdict incorrect "$p2" /dev/null '{"approved":false,"send":["[P2] A slow loop"],"follow_ups":["[P2] A slow loop"]}' "an incorrect verdict with an open P2 only"
verdict correct "$short,$p1" "$replies" '{"approved":false,"send":["[P1] Symlink"],"follow_ups":[]}' "a reply to the longer of two titles with one prefix"
verdict correct "$tag" /dev/null '{"approved":false,"send":["[P1] Tag only"],"follow_ups":[]}' "a P1 tag without a priority"
exit 0
