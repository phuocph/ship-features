#!/bin/sh
set -u

usage='usage: probe-worktree.sh create <state_dir> <run id> <remote>/<branch> | probe-worktree.sh remove <path>'

die() { echo "$usage" >&2; exit 64; }

fail() {
  jq -nc --arg p "$1" '{result: "failed", problem: $p}'
  exit 1
}

[ $# -ge 2 ] || die

case $1 in
  create)
    [ $# -eq 4 ] || die
    state_dir=$2
    run_id=$3
    base=$4
    branch="ship-features-probe-$run_id"
    mkdir -p "$state_dir/runs/$run_id/probe" || fail "cannot create the probe directory"
    path=$(cd "$state_dir/runs/$run_id/probe" && pwd -P)/worktree
    [ -e "$path" ] && fail "$path exists"
    base_sha=$(git rev-parse --verify --quiet "$base^{commit}") || fail "$base is not a commit"
    git worktree add --quiet -b "$branch" "$path" "$base_sha" > /dev/null 2>&1 || fail "git worktree add failed for $path"
    printf 'ship-features probe %s\n' "$run_id" > "$path/ship-features-probe.txt"
    git -C "$path" add ship-features-probe.txt || fail "git add failed"
    git -C "$path" -c user.name=ship-features -c user.email=ship-features@localhost -c commit.gpgsign=false \
      commit --quiet --no-verify -m "Add the ship-features probe line" || fail "git commit failed"
    head_sha=$(git -C "$path" rev-parse HEAD)
    jq -nc --arg p "$path" --arg b "$branch" --arg base "$base_sha" --arg head "$head_sha" \
      '{result: "created", path: $p, branch: $b, base_sha: $base, head_sha: $head}'
    ;;
  remove)
    [ $# -eq 2 ] || die
    path=$2
    [ -d "$path" ] || { jq -nc --arg p "$path" '{result: "absent", path: $p}'; exit 0; }
    branch=$(git -C "$path" symbolic-ref --quiet --short HEAD) || fail "$path has no branch"
    case $branch in ship-features-probe-*) ;; *) fail "$path is on $branch, not on a probe branch" ;; esac
    common=$(cd "$path" && cd "$(git rev-parse --git-common-dir)" && pwd -P) || fail "no git directory for $path"
    git --git-dir="$common" worktree remove --force "$path" || fail "git worktree remove failed"
    git --git-dir="$common" branch --quiet -D "$branch" || fail "git branch -D failed"
    jq -nc --arg p "$path" --arg b "$branch" '{result: "removed", path: $p, branch: $b}'
    ;;
  *) die ;;
esac
