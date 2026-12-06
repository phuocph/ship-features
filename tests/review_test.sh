#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  review_test: $*" >&2; exit 1; }
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
wt="$tmp/wt" run="$tmp/run" hist="$tmp/wt/tmp/review"
git init -q --bare "$tmp/origin.git" || fail "cannot create the origin"
git init -q -b main "$wt" || fail "cannot create the worktree"
git -C "$wt" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base || fail "cannot commit the base"
if ! { git -C "$wt" remote add origin "$tmp/origin.git" && git -C "$wt" push -q origin main; }; then fail "cannot push the base"; fi
head=$(git -C "$wt" rev-parse HEAD)
mkdir -p "$run/slice-s1" "$hist"
echo stale > "$hist/old.md"
echo 'comment of round 1' > "$run/slice-s1/review-pr7-r1-t1.comment.md"
fence=$(printf '\140\140\140')
sed -n '/^2\. \*\*Run the review\.\*\*/,/^3\. \*\*Find a failed run/p' "$root/skills/ship-features/review.md" | sed -n "/^ *${fence}bash\$/,/^ *${fence}\$/p" | grep -v -e "$fence" -e nohup |
  sed -e 's/^ *//' -e "s|<worktree>|$wt|g" -e "s|<head sha>|$head|g" -e 's|<base.remote>|origin|g' -e 's|<base.branch>|main|g' \
    -e 's|<review.history_dir>|tmp/review|g' -e "s|<run directory>|$run|g" -e 's/<id>/s1/g' -e 's/<number>/7/g' -e "s|<out>|$run/slice-s1/out|g" > "$tmp/prep.sh"
prep() { (cd "$tmp" && sh -e "$tmp/prep.sh" > /dev/null 2>&1) || fail "the preparation failed: $(cat "$tmp/prep.sh")"; }
grep -q 'replies.md' "$tmp/prep.sh" || fail "review.md point 2 copies no replies file"
prep
[ ! -e "$hist/old.md" ] || fail "the preparation kept a file of the old history directory"
[ "$(cat "$hist/review-pr7-r1-t1.comment.md")" = 'comment of round 1' ] || fail "the preparation did not copy the comment of round 1"
[ ! -e "$hist/replies.md" ] || fail "the preparation wrote replies.md without a replies file"
printf '%s\n' '[P2] Symlink in the run directory. A run directory is never a link.' > "$run/slice-s1/review-pr7-replies.md"
prep
[ "$(cat "$hist/replies.md" 2> /dev/null)" = "$(cat "$run/slice-s1/review-pr7-replies.md")" ] || fail "the history directory has no copy of the replies file"
[ "$(cat "$run/slice-s1/out.head")" = "$head" ] || fail "the preparation did not write the head"
exit 0
