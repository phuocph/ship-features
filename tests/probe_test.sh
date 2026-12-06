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
fence=$(printf '\140\140\140')
sed -n '/^1\. \*\*Worktree\.\*\*/,/^2\. \*\*Reviewer\.\*\*/p' "$root/skills/ship-features/SKILL.md" | sed -n "/^ *${fence}bash\$/,/^ *${fence}\$/p" | grep -v "$fence" |
  sed -e 's/^ *//' -e "s|<main checkout>|$repo|g" -e "s|<probe>|$probe|g" -e 's|<base.remote>/<base.branch>|origin/main|g' -e 's/<run id>/r1/g' -e 's/<k>/1/g' > "$tmp/probe.sh"
grep -q 'worktree add --detach' "$tmp/probe.sh" || fail "SKILL.md has no probe worktree command"
(cd "$repo" && sh -e "$tmp/probe.sh" > /dev/null 2>&1) || fail "the probe commands failed: $(cat "$tmp/probe.sh")"
[ "$(git -C "$probe" log -1 --format=%s)" = "Add the ship-features probe line" ] || fail "the probe commit is missing"
[ "$(git -C "$probe" diff --numstat origin/main HEAD)" = "$(printf '1\t0\tship-features-probe-r1.txt')" ] || fail "the probe adds more than one line to origin/main: $(git -C "$probe" diff --numstat origin/main HEAD)"
git -C "$probe" symbolic-ref -q HEAD > /dev/null && fail "the probe worktree has a branch"
for hook in post-checkout post-commit; do
  [ ! -e "$tmp/$hook.ran" ] || fail "the probe ran the $hook hook of the repository"
done
exit 0
