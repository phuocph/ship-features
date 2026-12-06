#!/bin/sh
set -u

usage='usage: probe-worktree.sh create <state_dir> <run id> <remote>/<branch> | probe-worktree.sh remove <state_dir> <path>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/coord.sh"

fail() {
  jq -nc --arg p "$1" '{result: "failed", problem: $p}'
  exit 1
}

[ $# -ge 3 ] || sf_usage "$usage"
verb=$1
state_dir=$2
case $verb in
  create) [ $# -eq 4 ] || sf_usage "$usage"; run_id=$3; base=$4; sf_slug "$run_id" || sf_usage "$usage" ;;
  remove) [ $# -eq 3 ] || sf_usage "$usage"; path=$3 ;;
  *) sf_usage "$usage" ;;
esac
sf_coord_init "$state_dir"
root=$(sf_root)

rollback() {
  git -C "$root" worktree remove --force "$path" > /dev/null 2>&1
  git -C "$root" branch --quiet -D "$branch" > /dev/null 2>&1
  sf_txn "delete $record $blob
"
  fail "$1"
}

case $verb in
  create)
    branch="ship-features-probe-$run_id"
    file="ship-features-probe-$run_id.txt"
    record="refs/ship-features/probes/$run_id"
    mkdir -p "$root/runs/$run_id/probe" || fail "cannot create the probe directory"
    path=$(cd "$root/runs/$run_id/probe" && pwd -P)/worktree
    [ -e "$path" ] && fail "$path exists"
    base_sha=$(git -C "$root" rev-parse --verify --quiet "$base^{commit}") || fail "$base is not a commit"
    git -C "$root" cat-file -e "$base_sha:$file" 2> /dev/null && fail "$base already has $file"
    git -C "$root" show-ref --verify --quiet "refs/heads/$branch" && fail "the branch $branch exists"
    blob=$(sf_blob "$(jq -nc --arg p "$path" --arg b "$branch" --arg f "$file" --arg s "$base_sha" '{path: $p, branch: $b, file: $f, base_sha: $s}')") || sf_storage "cannot write the probe record"
    sf_txn "create $record $blob
" || fail "run $run_id already has a probe record: $(sf_last_error)"
    git -C "$root" worktree add --quiet -b "$branch" "$path" "$base_sha" > /dev/null 2>&1 || rollback "git worktree add failed for $path"
    printf 'ship-features probe %s\n' "$run_id" > "$path/$file" || rollback "cannot write $path/$file"
    git -C "$path" add --force -- "$file" || rollback "git add failed"
    git -C "$path" -c user.name=ship-features -c user.email=ship-features@localhost -c commit.gpgsign=false \
      commit --quiet --no-verify -m "Add the ship-features probe line" || rollback "git commit failed"
    [ "$(git -C "$path" diff --numstat "$base_sha" HEAD)" = "$(printf '1\t0\t%s' "$file")" ] || rollback "the probe commit does not add one line to $file"
    head_sha=$(git -C "$path" rev-parse HEAD)
    jq -nc --arg p "$path" --arg b "$branch" --arg f "$file" --arg base "$base_sha" --arg head "$head_sha" \
      '{result: "created", path: $p, branch: $b, file: $f, base_sha: $base, head_sha: $head}'
    ;;
  remove)
    [ -d "$path" ] || { jq -nc --arg p "$path" '{result: "absent", path: $p}'; exit 0; }
    real=$(cd "$path" && pwd -P)
    found=''
    for oid in $(sf_git for-each-ref --format='%(objectname)' refs/ship-features/probes/); do
      entry=$(sf_read "$oid")
      if [ "$(printf '%s' "$entry" | jq -r '.path // empty')" = "$real" ]; then found=$oid; break; fi
    done
    [ -n "$found" ] || fail "$path is not a probe worktree that probe-worktree.sh created"
    branch=$(printf '%s' "$entry" | jq -r .branch)
    record="refs/ship-features/probes/${branch#ship-features-probe-}"
    [ "$(git -C "$real" symbolic-ref --quiet --short HEAD 2> /dev/null)" = "$branch" ] || fail "$path is not on its probe branch $branch"
    git -C "$root" worktree remove --force "$real" || fail "git worktree remove failed"
    git -C "$root" branch --quiet -D "$branch" || fail "git branch -D failed"
    sf_txn "delete $record $found
" || fail "the probe record of $path stays: $(sf_last_error)"
    jq -nc --arg p "$real" --arg b "$branch" '{result: "removed", path: $p, branch: $b}'
    ;;
esac
