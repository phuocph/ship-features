#!/bin/sh
set -u
export GIT_TERMINAL_PROMPT=0

usage='usage: merge-pr.sh checkout <checkout> <worktree> <local branch> <base remote> <pr> <head> | prepare <worktree> <tip> <approved> | push <worktree> <source url> <source ref> <approved> <candidate> | track <worktree> <source url> <source ref> <head> | compare <worktree> <old base> <tip> <approved> <candidate> | remove <checkout> <worktree> <local branch>'
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"

fail() {
  jq -nc --arg result "$1" --arg detail "$2" '{result: $result, detail: $detail}'
  exit 1
}

result() { jq -nc --arg result "$1" '{result: $result}'; }

sha() {
  case $1 in ''|*[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" -eq 40 ]
}

run_branch() {
  printf '%s\n' "$1" | grep -Eq '^ship-features-pr-[0-9]{8}-[0-9]{4}-[0-9a-f]{8}$'
}

source_ref() {
  case $1 in refs/heads/*) git check-ref-format "$1" ;; *) return 1 ;; esac
}

wt_git() { git -C "$worktree" -c core.hooksPath=/dev/null "$@"; }

check_worktree() {
  if ! branch=$(wt_git symbolic-ref --quiet --short HEAD) || ! run_branch "$branch"; then
    fail worktree_failed "Expected a run-owned branch in $worktree."
  fi
  head=$(wt_git rev-parse --verify HEAD) || fail worktree_failed "Cannot read HEAD in $worktree."
  [ "$head" = "$1" ] || fail head_changed "Expected local head $1, found $head."
}

check_linear() {
  merges=$(wt_git rev-list --merges "$1..$2" 2>&1) || fail compare_failed "$merges"
  [ -z "$merges" ] || fail patch_changed 'The pull request range contains a merge commit.'
}

patch_ids() (
  patch=$(mktemp) || exit 1
  trap 'rm -f "$patch"' EXIT
  wt_git log --reverse --format='commit %H' --patch --full-index --no-color --no-ext-diff --no-textconv "$1" > "$patch" || exit 1
  ids=$(wt_git patch-id --stable < "$patch") || exit 1
  printf '%s\n' "$ids" | cut -d ' ' -f 1
)

same_patches() {
  if [ "$1" = "$3" ] || [ "$2" = "$4" ]; then
    fail patch_changed 'The patch range is empty.'
  fi
  check_linear "$1" "$3"
  check_linear "$2" "$4"
  diff=$(wt_git range-diff --no-color "$1..$3" "$2..$4" 2>&1) || fail compare_failed "$diff"
  [ -n "$diff" ] || fail patch_changed 'The patch range is empty.'
  if printf '%s\n' "$diff" | grep -Evq '^[[:blank:]]*[0-9]+:[[:blank:]]+[0-9a-f]+ = [[:blank:]]*[0-9]+:[[:blank:]]+[0-9a-f]+([[:blank:]]|$)'; then
    fail patch_changed "$diff"
  fi
  # Range-diff can report equal patches for different binary blobs.
  { old_ids=$(patch_ids "$1..$3" 2>&1) && new_ids=$(patch_ids "$2..$4" 2>&1); } ||
    fail compare_failed 'Cannot read the patch IDs.'
  [ "$old_ids" = "$new_ids" ] || fail patch_changed 'The patch IDs differ.'
}

case ${1:-} in
  checkout)
    { [ $# -eq 7 ] && run_branch "$4" && sha "$7"; } || sf_usage "$usage"
    case $6 in ''|0*|*[!0-9]*) sf_usage "$usage" ;; esac
    checkout=$2 worktree=$3 branch=$4 approved=$7
    if [ ! -d "$worktree" ]; then
      ref="refs/heads/$branch"
      if ! git -C "$checkout" show-ref --verify --quiet "$ref"; then
        output=$(git -C "$checkout" fetch --no-tags --no-recurse-submodules --no-write-fetch-head -- "$5" "refs/pull/$6/head:$ref" 2>&1) ||
          fail checkout_failed "$output"
      fi
      head=$(git -C "$checkout" rev-parse --verify "$ref") || fail checkout_failed "Cannot read $ref."
      [ "$head" = "$approved" ] || fail head_changed "Expected pull request head $approved, fetched $head."
      output=$(git -C "$checkout" -c core.hooksPath=/dev/null worktree add "$worktree" "$branch" 2>&1) || fail checkout_failed "$output"
    fi
    check_worktree "$approved"
    [ "$branch" = "$4" ] || fail worktree_failed "Expected branch $4 in $worktree, found $branch."
    jq -nc --arg head "$head" '{result: "checked_out", head: $head}'
    ;;
  prepare)
    { [ $# -eq 4 ] && sha "$3" && sha "$4"; } || sf_usage "$usage"
    worktree=$2 tip=$3 approved=$4
    check_worktree "$approved"
    old_base=$(wt_git merge-base "$tip" "$approved" 2>&1) || fail rebase_failed "$old_base"
    check_linear "$old_base" "$approved"
    if ! output=$(wt_git -c rebase.updateRefs=false -c rebase.autoStash=false rebase --reapply-cherry-picks --onto "$tip" "$old_base" 2>&1); then
      conflicts=$(wt_git diff --name-only --diff-filter=U) || fail rebase_failed "$output"
      if [ -n "$conflicts" ]; then
        wt_git rebase --abort > /dev/null 2>&1 || fail rebase_failed "$output"
        fail rebase_conflict "$output"
      fi
      fail rebase_failed "$output"
    fi
    candidate=$(wt_git rev-parse --verify HEAD) || fail rebase_failed 'Cannot read the rebased head.'
    same_patches "$old_base" "$tip" "$approved" "$candidate"
    jq -nc --arg old_base "$old_base" --arg head "$candidate" '{result: "ready", old_base: $old_base, head: $head}'
    ;;
  push)
    { [ $# -eq 6 ] && [ -n "$3" ] && source_ref "$4" && sha "$5" && sha "$6"; } || sf_usage "$usage"
    worktree=$2 ref=$4 approved=$5 candidate=$6
    check_worktree "$candidate"
    output=$(wt_git push --no-follow-tags --recurse-submodules=no --force-with-lease="$ref:$approved" -- "$3" "$candidate:$ref" 2>&1) ||
      fail push_failed "$output"
    result pushed
    ;;
  track)
    { [ $# -eq 5 ] && [ -n "$3" ] && source_ref "$4" && sha "$5"; } || sf_usage "$usage"
    worktree=$2 ref=$4 candidate=$5
    check_worktree "$candidate"
    tracking="refs/remotes/$branch/${ref#refs/heads/}"
    # Use our own remote so other worktrees keep their settings.
    { wt_git config --local "remote.$branch.url" "$3" &&
      wt_git config --local "remote.$branch.fetch" "+$ref:$tracking" &&
      wt_git config --local "remote.$branch.push" "refs/heads/$branch:$ref" &&
      wt_git config --local "branch.$branch.pushRemote" "$branch"; } || fail tracking_failed "Cannot configure upstream for $branch."
    output=$(wt_git fetch --no-tags --no-recurse-submodules --no-write-fetch-head -- "$branch" 2>&1) || fail tracking_failed "$output"
    remote_head=$(wt_git rev-parse --verify "$tracking") || fail tracking_failed "Cannot read $tracking."
    [ "$remote_head" = "$candidate" ] || fail head_changed "Expected published head $candidate, fetched $remote_head."
    output=$(wt_git branch --set-upstream-to="$tracking" 2>&1) || fail tracking_failed "$output"
    result tracked
    ;;
  compare)
    { [ $# -eq 6 ] && sha "$3" && sha "$4" && sha "$5" && sha "$6"; } || sf_usage "$usage"
    worktree=$2
    check_worktree "$6"
    same_patches "$3" "$4" "$5" "$6"
    result unchanged
    ;;
  remove)
    { [ $# -eq 4 ] && run_branch "$4"; } || sf_usage "$usage"
    checkout=$2 worktree=$3 branch=$4
    if [ -d "$worktree" ]; then
      output=$(git -C "$checkout" worktree remove --force "$worktree" 2>&1) || fail cleanup_failed "$output"
    fi
    if git -C "$checkout" config --local --get "remote.$branch.url" > /dev/null; then
      output=$(git -C "$checkout" remote remove "$branch" 2>&1) || fail cleanup_failed "$output"
    fi
    if git -C "$checkout" show-ref --verify --quiet "refs/heads/$branch"; then
      output=$(git -C "$checkout" branch -D -- "$branch" 2>&1) || fail cleanup_failed "$output"
    fi
    result removed
    ;;
  *) sf_usage "$usage" ;;
esac
