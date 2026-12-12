#!/bin/sh
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  merge_pr_git_test: $*" >&2; exit 1; }
. "$root/tests/helpers.sh"
script="$root/skills/ship-features/scripts/merge-pr.sh"

tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
branch=ship-features-pr-20261212-1921-abcd1234
source=refs/heads/dependabot/update-foo
pr_ref=refs/pull/42/head

git_commit() {
  { git -C "$seed" add -- "$1" && git -C "$seed" commit -qm "$2"; } || fail "cannot commit $1"
}

fixture() {
  seed="$tmp/$1 Seed"
  origin="$tmp/$1 Remote 'with \$ space.git"
  checkout="$tmp/$1 Checkout"
  worktree="$tmp/$1 Worktree 'with \$ space"
  file="$tmp/$1.json"
  { git init -qb main "$seed" &&
    git -C "$seed" config user.name Test &&
    git -C "$seed" config user.email test@example.com; } || fail 'cannot set up seed repository'
  printf '%s\n' original > "$seed/source.txt"
  git_commit source.txt base
  base=$(git -C "$seed" rev-parse HEAD) || fail 'cannot read base SHA'
  git -C "$seed" switch -qc dependabot/update-foo || fail 'cannot create source branch'
  printf '%s\n' updated > "$seed/source.txt"
  git_commit source.txt 'Update a dependency'
  if [ "$2" = binary ]; then
    printf '\000a' > "$seed/artifact"
    git_commit artifact 'Update a binary file'
  fi
  approved=$(git -C "$seed" rev-parse HEAD) || fail 'cannot read approved head'
  git -C "$seed" switch -q main || fail 'cannot switch to main'
  case $2 in
    current) ;;
    conflict) printf '%s\n' incompatible > "$seed/source.txt"; git_commit source.txt 'Change the same line' ;;
    *) printf '%s\n' new > "$seed/other.txt"; git_commit other.txt 'Advance main' ;;
  esac
  if [ "$2" = applied ]; then
    git -C "$seed" cherry-pick "$approved" > /dev/null || fail 'cannot apply the PR patch on main'
  fi
  tip=$(git -C "$seed" rev-parse HEAD) || fail 'cannot read tip SHA'
  { git clone -q --bare "$seed" "$origin" &&
    git -C "$origin" update-ref "$pr_ref" "$approved" &&
    git -C "$origin" update-ref refs/heads/sibling "$base" &&
    git clone -q -b dependabot/update-foo "$origin" "$checkout" &&
    git -C "$checkout" config user.name Test &&
    git -C "$checkout" config user.email test@example.com; } || fail 'cannot set up fixture repositories'
}

run() {
  want_code=$1 want_result=$2 label=$3
  shift 3
  code=0
  sh "$script" "$@" > "$file" || code=$?
  expect "$code" "$want_code" "$file" "$want_result" "$label"
}

check_out() {
  run 0 checked_out 'checkout matches the PR head' checkout "$checkout" "$worktree" "$branch" origin 42 "$approved"
  [ "$(git -C "$worktree" rev-parse HEAD)" = "$approved" ] || fail 'unexpected checkout head'
  [ "$(git -C "$checkout" branch --show-current)" = dependabot/update-foo ] || fail 'changed the user checkout'
}

read_origin() { git -C "$origin" rev-parse --verify "$1"; }

fixture current current
check_out
run 0 checked_out 'resume reuses the checkout' checkout "$checkout" "$worktree" "$branch" origin 42 "$approved"
[ "$(read_origin "$source")" = "$approved" ] || fail 'checkout published an up-to-date PR'
run 0 removed 'remove only the run-owned branch and worktree' remove "$checkout" "$worktree" "$branch"
run 0 removed 'release continuation can retry cleanup' remove "$checkout" "$worktree" "$branch"
check_out

fixture rebased stale
check_out
run 0 ready 'prepare an unchanged rebase' prepare "$worktree" "$tip" "$approved"
candidate=$(jq -er .head "$file") || fail 'no candidate SHA'
[ "$(jq -er .old_base "$file")" = "$base" ] || fail 'wrong recorded merge base'
[ "$candidate" != "$approved" ] || fail 'rebase did not create a new head'
git -C "$worktree" merge-base --is-ancestor "$tip" "$candidate" || fail 'rebase omitted the new base'
[ "$(read_origin "$source")" = "$approved" ] || fail 'prepare published a candidate before it was recorded'
{ git -C "$worktree" config push.followTags true &&
  git -C "$worktree" tag -a local-only -m local "$candidate"; } || fail 'cannot prepare a local tag'

run 1 push_failed 'source access failure is terminal' push "$worktree" "$tmp/Missing fork.git" "$source" "$approved" "$candidate"
[ "$(read_origin "$source")" = "$approved" ] || fail 'source failure updated the base repository'
run 64 error 'never push to a PR read ref' push "$worktree" "$origin" "$pr_ref" "$approved" "$candidate"
git -C "$origin" update-ref "$source" "$tip" "$approved" || fail 'cannot advance the source concurrently'
run 1 push_failed 'stale lease preserves another source push' push "$worktree" "$origin" "$source" "$approved" "$candidate"
[ "$(read_origin "$source")" = "$tip" ] || fail 'stale lease overwrote the source'
git -C "$origin" update-ref "$source" "$approved" "$tip" || fail 'cannot restore the fixture branch'
run 0 pushed 'publish the exact candidate with the exact lease' push "$worktree" "$origin" "$source" "$approved" "$candidate"
[ "$(read_origin "$source")" = "$candidate" ] || fail 'push did not publish the candidate'
[ "$(read_origin refs/heads/main)" = "$tip" ] || fail 'push changed the base'
[ "$(read_origin refs/heads/sibling)" = "$base" ] || fail 'push changed a sibling ref'
if git -C "$origin" show-ref --verify --quiet refs/tags/local-only; then fail 'push also published an unrelated tag'; fi

# An interrupted invocation can resume from the observed candidate and track it without pushing again.
run 0 tracked 'track the published candidate' track "$worktree" "$origin" "$source" "$candidate"
ci_command=$(cat <<'SH'
set -eu
head=$(git rev-parse HEAD)
[ "$head" = "$(git rev-parse '@{upstream}')" ]
branch=$(git branch --show-current)
remote=$(git config --get "branch.$branch.remote")
ref=$(git config --get "branch.$branch.merge")
published=$(git ls-remote --exit-code "$remote" "$ref")
[ "$head" = "$(printf '%s\n' "$published" | cut -f1)" ]
git push --dry-run --no-follow-tags
jq -nc --arg sha "$head" '{sha: $sha, statuses: [{context: "local-ci", state: "success"}]}' > "$fixture_ci_status"
SH
)
ci_ledger="$tmp/local-ci-run.json"
fixture_ci_status="$tmp/local-ci-status.json"
export fixture_ci_status
jq -nc --arg command "$ci_command" '{config: {ci: {command: $command, status_context: "local-ci"}}}' > "$ci_ledger" ||
  fail 'cannot write the local CI ledger'
command=$(jq -er .config.ci.command "$ci_ledger") || fail 'cannot read the configured CI command'
(
  cd "$worktree" && sh -c "$command"
) > "$tmp/local-ci.log" 2>&1 || fail "local CI cannot verify the published candidate: $(cat "$tmp/local-ci.log")"
context=$(jq -er .config.ci.status_context "$ci_ledger") || fail 'cannot read the configured CI context'
jq -e --arg sha "$candidate" --arg context "$context" '.sha == $sha and any(.statuses[]; .context == $context and .state == "success")' \
  "$fixture_ci_status" > /dev/null || fail 'local CI status did not sign off the published candidate'
run 0 unchanged 'confirm the published range after CI' compare "$worktree" "$base" "$tip" "$approved" "$candidate"
git -C "$origin" update-ref "$source" "$tip" "$candidate" || fail 'cannot move the published source'
run 1 head_changed 'tracking rejects a newer remote head' track "$worktree" "$origin" "$source" "$candidate"
run 0 removed 'cleanup drops only temporary tracking and worktree' remove "$checkout" "$worktree" "$branch"
[ ! -d "$worktree" ] || fail 'cleanup kept the worktree'
[ "$(git -C "$checkout" remote)" = origin ] || fail 'cleanup kept the run remote or removed the user remote'
[ "$(git -C "$checkout" rev-parse HEAD)" = "$approved" ] || fail 'cleanup changed the user head'

fixture conflict conflict
check_out
run 1 rebase_conflict 'rebase conflict stops without publishing' prepare "$worktree" "$tip" "$approved"
[ "$(git -C "$worktree" rev-parse HEAD)" = "$approved" ] || fail 'conflict did not abort the rebase'
[ "$(read_origin "$source")" = "$approved" ] || fail 'conflict changed the published branch'

fixture changed applied
check_out
run 1 patch_changed 'drop by rebase is a patch change' prepare "$worktree" "$tip" "$approved"
[ "$(read_origin "$source")" = "$approved" ] || fail 'patch change was published'

fixture binary binary
check_out
run 0 ready 'an unchanged binary patch can be rebased' prepare "$worktree" "$tip" "$approved"
printf '\000b' > "$worktree/artifact"
{ git -C "$worktree" add artifact &&
  git -C "$worktree" commit -q --amend --no-edit; } || fail 'cannot change the binary patch'
candidate=$(git -C "$worktree" rev-parse HEAD) || fail 'cannot read amended head'
run 1 patch_changed 'a new binary blob changes the patch' compare "$worktree" "$base" "$tip" "$approved" "$candidate"
[ "$(read_origin "$source")" = "$approved" ] || fail 'binary change was published'
