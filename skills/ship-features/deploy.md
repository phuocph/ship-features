# Merge, deploy and hammer mode

Step 6 of [ship-features](SKILL.md) with merge on. Without `ci.workflow`, a merge has no wait. Without `deploy.workflow`, the run has no deploy wait and no hammer mode. The config schema rejects `deploy.workflow` without `ci.workflow`, because the deploy of a merge is found through its `ci.workflow` run.

`<base>` is `<base.remote>/<base.branch>`. No run keeps a record of the deploy. Each read asks GitHub.

## Deploy state

```bash
gh run list --workflow "<deploy.workflow>" --branch <base.branch> --limit 20 --json databaseId,status,conclusion,createdAt,updatedAt,url
gh run list --workflow "<ci.workflow>" --branch <base.branch> --event push --limit 50 --json databaseId,headSha,status,conclusion,createdAt,updatedAt,url
```

- **Production is current** when the newest deploy run of the base passed, and no push run of `ci.workflow` on the base ended after that deploy run started.
- **The production commit** is the `headSha` of the last push run of `ci.workflow` that ended before the newest passed deploy run started.
- **A run in progress.** While a deploy run or a push run of `ci.workflow` on the base is queued or in progress, wait for it with the limits of [After each merge](#after-each-merge), then read again. A user merge can start these runs.

**Deploy check of preflight and Resume.** Read the deploy state. When production is not current and the run has no `--hammer`, the run merges nothing onto a production that is behind. Stop, and name the newest failed run of the base. With `--hammer`, name it in the message of preflight point 6 and continue.

## Merge

Before the merge points, check these two once for the head `approved_sha`:

- **Pull request.** `gh pr view <number> --json state,baseRefName,headRefOid`. Go on only when the state is `OPEN`, `baseRefName` is `base.branch` and `headRefOid` equals `approved_sha`. A different head starts a new round of [review.md](review.md). A different base or state parks the slice with `needs_user`, with the base and the state in `reason`.
- **User items.** The pull request has none of the items of the section `merge.user_items` of `rules.file` on the base branch. Check each item against `gh pr diff <number>` and the explanation of the last review. A "Scope" bullet that the approved plan gives to a later pull request is not a missing bullet. When an item applies, park the slice with `user_item`, name the item in `reason`, and leave the pull request open.

**Merge points.** Right before `gh pr merge`, in this order, with no wait between the last read and the merge. Each wait inside a point starts the points again from point 1.

1. **Merge mode.** Read `merge` from the ledger. A `--no-merge` of a Resume wrote it before this point. False: set the status `approved` as "Merge off" of step 6 says, and merge nothing.
2. **Deploy.** With `deploy.workflow`, read the [deploy state](#deploy-state). Wait for a run in progress. When the newest deploy run of the base failed and the run has no `--hammer`, merge nothing, and write a `pause` with `deploy_failed`. With `--hammer` and production not current, apply [Guard for migrations](#guard-for-migrations).
3. **Base.** `git fetch <base.remote> <base.branch>`. The tip of the base must be an ancestor of `approved_sha`: `git merge-base --is-ancestor <base> <approved_sha>`. When it is not, the tip moved. Go to [Rebase](#rebase).
4. **Checks.** `gh pr checks <number>` on `approved_sha`:
   - Exit 0 passes.
   - The output "no checks reported" passes only when the config has no `ci.workflow`. With `ci.workflow`, it is a failed check.
   - A pending check: wait with `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command, then start again at point 1.
   - Each other non-zero exit is a failed check. Send the `CHECKS` message and write `owner: sub_session`. The fix gives a new head and a new round.
5. **Merge.** `gh pr merge <number> --<merge.method> --match-head-commit <approved_sha>`. `--match-head-commit` takes the SHA of 40 characters, and GitHub merges only when the head is that SHA.

After the merge:

6. **Confirm.** `gh pr view <number> --json state,mergeCommit`. The merge happened only when the state is `MERGED` and `mergeCommit` has a SHA. Write `merged: true` and that `merge_sha`, with `owner: orchestrator` and the wait in `next`. In each other case, for example a merge queue, delete nothing, and park the slice with `needs_user` and the state.
7. **Branch.** Only with `merge.delete_branch`, after point 6 confirmed the merge, and when `merge` of the ledger is still true, run `gh api -X DELETE "repos/{owner}/{repo}/git/refs/heads/<branch>"`. The worktree keeps its local branch.
8. **Waits.** With `ci.workflow`, follow [After each merge](#after-each-merge).

Each merge with `deploy.workflow` deploys. The start of a run with merge on is the request of the user to merge and deploy each approved pull request.

## Rebase

1. Write `base_sha` (the old merge base), the `next` "send REBASE" and a new turn out prefix to the ledger, as [Turns](SKILL.md#turns), point 1, says. Then send the `REBASE` message with that out prefix. Then write the `next` "compare the ranges after the pr_open report" and `owner: sub_session`. Resume knows from `wait.sh` on that out prefix whether the message went out.
2. A `pr_open` report of a pull request with `base_sha` comes back here, not to a review round. Run `git range-diff <base_sha>..<approved_sha> <new base>..<new head>` in the worktree. When each patch is the same (each line of the output has `=`) and `gh pr checks <number>` passes, write the new head to `approved_sha` without a review round, set `base_sha` to null, and start the merge points again at point 1. In each other case, set `base_sha` to null and start a new round of [review.md](review.md).

## After each merge

**The `ci.workflow` run of the merge** is the push run of `gh run list --workflow "<ci.workflow>" --commit <merge_sha> --event push`.

**The deploy of the merge** is the first deploy run of the base that starts after the `ci.workflow` run of the merge ends. When another push run of `ci.workflow` on the base ended within 2 minutes of that run, the match is unsure. The report says so, names both `ci.workflow` runs, and treats a failure as a failure of both merges. A `skipped` run is not a deploy and not a failed deploy. When no deploy run starts within `deploy.start_limit_minutes`, the deploy failed with the kind `not_started`.

Wait for each run with this loop, as [Turns](SKILL.md#turns) waits for a command:

```bash
END=$(( $(date +%s) + <limit in seconds> ))
until [ "$(gh run view <workflow run id> --json status --jq .status)" = completed ] || [ "$(date +%s)" -ge "$END" ]; do sleep 30; done
gh run view <workflow run id> --json status,conclusion,headSha,url
```

| Wait for | Limit |
|---|---|
| The `ci.workflow` run of the merge ends | `ci.limit_minutes` after the merge |
| The deploy run of the merge starts | `deploy.start_limit_minutes` after `ci.workflow` passes |
| The deploy run ends | `deploy.limit_minutes` after it starts |

Without `deploy.workflow`, only the first row applies, and a passed `ci.workflow` run ends the wait.

**Without `--hammer`.** The next merge of the run starts only after the deploy passes. A failed run of `ci.workflow` or `deploy.workflow`, or a run that passes its limit, stops the whole run. Go to step 7 and put the failed run first in the report. The user decides the revert or the rollback.

**With `--hammer`.**

1. **`ci.workflow` fails.** Run `gh run rerun <workflow run id> --failed` one time and wait again, because a test can be flaky. A second failure, or a run that passes its limit, stops the whole run, because each later branch starts from a broken base.
2. **The deploy passes.** Write its run id to `cleared_by` of each record of `failures` that has none. The pass ships each earlier merge.
3. **The deploy fails.** A deploy failed when its run ends with a conclusion other than `success` or `skipped`, when no deploy run starts inside its limit, or when the run passes its limit. Add one record to `failures` of the ledger with the slice, the pull request, the merge SHA, the run id and URL, the kind (`failed`, `not_started` or `time_limit`), the failed job and step from `gh run view <workflow run id> --json jobs`, the last 20 lines of `gh run view <workflow run id> --log-failed`, the cause in one sentence, and `unsure` for an unsure match. Then continue with the next merge and the next slice. The user starts the deploy again and decides each revert.

## Guard for migrations

`deploy.guard` of the config. While production is not current, production runs a release that is several merges old. A deploy that fails after its migrations ran moves the schema and keeps the old code.

At merge point 2, read each file of `gh pr diff <number> --name-only` under a path of `deploy.guard.paths`. Park the slice with `deploy_behind` and leave the pull request open when a file does one of the things in `deploy.guard.rules`. `git show <production commit>:<deploy.guard.schema_file>` is the schema on production.

Each slice that needs the parked slice stays `waiting`. Each other slice continues. On a later turn, a slice with `deploy_behind` continues at merge point 1 when production is current. The park holds nothing that another run waits for.

## Final report

With `--hammer`, the final report starts with a deploy section:

- The production commit and the tip of `<base>`, after a fetch.
- Each merged pull request of the run whose `merge_sha` is not an ancestor of the production commit. `git merge-base --is-ancestor <merge_sha> <production commit>` gives the answer.
- Each record of `failures`, with its cause, its run URL, `unsure` and `cleared_by`.
- Each slice that is parked with `deploy_behind`.
- The steps for the user after the fix: the deploy documentation of the repository, and `gh workflow run "<deploy.workflow>"` to deploy the tip again.
- The sentence that no slice of the run was tested on production.
