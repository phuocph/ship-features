#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  probe_test: $*" >&2; exit 1; }
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
repo="$tmp/repo" probe="$tmp/wt/r1.probe-1"
mkdir -p "$tmp/wt"
git init -q -b main "$repo" || fail "cannot create the test repository"
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base || fail "cannot commit the base"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
for hook in post-checkout post-commit; do
  printf '#!/bin/sh\ntouch "%s/%s.ran"\n' "$tmp" "$hook" > "$repo/.git/hooks/$hook"
  chmod +x "$repo/.git/hooks/$hook"
done
git -C "$repo" worktree add -q --detach "$tmp/wt/control" origin/main
[ -e "$tmp/post-checkout.ran" ] || fail "the post-checkout hook of the test repository does not run"
rm -f "$tmp/post-checkout.ran" "$tmp/post-commit.ran"
printf 'local line\n' > "$repo/local.txt"
if ! { git -C "$repo" add local.txt && git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q -m local; }; then fail "cannot commit the local line"; fi
rm -f "$tmp/post-commit.ran"
base_tree=$(printf '100644 blob %s\tbase.txt\n' "$(printf 'base only line\n' | git -C "$repo" hash-object -w --stdin)" | git -C "$repo" mktree)
base=$(git -C "$repo" -c user.name=t -c user.email=t@example.com commit-tree "$base_tree" -p origin/main -m 'Base only')
git -C "$repo" update-ref refs/remotes/upstream/release "$base"
fence=$(printf '\140\140\140')
block() {
  sed -n "/$1/,/$2/p" "$root/skills/ship-features/SKILL.md" | sed -n "/^ *${fence}bash\$/,/^ *${fence}\$/p" | grep -v "$fence" |
    sed -e 's/^ *//' -e "s|<main checkout>|$repo|g" -e "s|<probe>|$probe|g" -e 's|<base.remote>/<base.branch>|upstream/release|g' -e 's/<run id>/r1/g' -e 's/<k>/1/g' \
      -e "s|<probe_path>|${3:-}|g" -e "s|<probe_head>|${4:-}|g" > "$tmp/block.sh"
  (cd "$repo" && sh -e "$tmp/block.sh" > /dev/null 2>&1)
}
block '^1\. \*\*Worktree\.\*\*' '^2\. \*\*Reviewer\.\*\*' || fail "the probe commands failed: $(cat "$tmp/block.sh")"
grep -q 'worktree add --detach' "$tmp/block.sh" || fail "SKILL.md has no probe worktree command"
[ "$(git -C "$probe" log -1 --format=%s)" = "Add the ship-features probe line" ] || fail "the probe commit is missing"
[ "$(git -C "$probe" rev-parse HEAD^)" = "$base" ] || fail "the parent of the probe commit is not the base upstream/release"
[ "$(git -C "$probe" diff --numstat "$base" HEAD)" = "$(printf '1\t0\tship-features-probe-r1.txt')" ] || fail "the probe adds more than one line to the base: $(git -C "$probe" diff --numstat "$base" HEAD)"
git -C "$probe" symbolic-ref -q HEAD > /dev/null && fail "the probe worktree has a branch"
remove() { block '^5\. \*\*Remove\.\*\*' '^A failed probe stops' "$1" "$2"; }
remove "$probe" "$base" && fail "the remove step ran for a detached worktree with another HEAD"
[ -d "$probe" ] || fail "the remove step removed a detached worktree with another HEAD"
head=$(git -C "$probe" rev-parse HEAD)
git -C "$probe" -c core.hooksPath=/dev/null switch -q -c keep
remove "$probe" "$head" && fail "the remove step ran for the marked probe on a branch at its HEAD"
[ -d "$probe" ] || fail "the remove step removed the marked probe on a branch at its HEAD"
git -C "$probe" -c core.hooksPath=/dev/null switch -q --detach "$head"
echo ok > "$probe/ship-features-ok-r1-1.txt"
remove "$probe" "$head" || fail "the remove step failed for the probe: $(cat "$tmp/block.sh")"
[ ! -d "$probe" ] || fail "the remove step left the probe worktree"
git -C "$repo" -c core.hooksPath=/dev/null worktree add -q --detach "$probe" "$head"
remove "$probe" "$head" && fail "the remove step ran for a new detached worktree at the probe path and SHA"
[ -d "$probe" ] || fail "the remove step removed a new detached worktree at the probe path and SHA"
for hook in post-checkout post-commit; do
  [ ! -e "$tmp/$hook.ran" ] || fail "the probe ran the $hook hook of the repository"
done
exit 0
