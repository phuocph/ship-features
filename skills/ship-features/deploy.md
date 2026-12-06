# Merge, deploy and hammer mode

Step 6 of [ship-features](SKILL.md) with merge on. Without `ci.workflow`, a merge has no wait. Without `deploy.workflow`, the run has no deploy record and no hammer mode.

`<base>` is `<base.remote>/<base.branch>`. `<state_dir>` is the state directory of the main checkout.

## Merge

1. **Lock.** `sh <skill>/scripts/lock.sh acquire <state_dir> merge <run id> <session id>`. On exit 1, keep `approved_sha`, write the owner of the lock to `next`, and go on with other slices. Try again at the start of each later turn. Exit 3 means another session took the run over. Stop.
2. **Pull request.** Under the lock, run `gh pr view <number> --json state,baseRefName,headRefOid`. Go on only when the state is `OPEN`, `baseRefName` is `base.branch` and `headRefOid` equals `approved_sha`. A different head: release the lock and start a new round of [review.md](review.md). A different base or state: release the lock and park the slice with `needs_user`, with the base and the state in `reason`. Run this point again after each wait of point 4.
3. **Rebase.** Run `git fetch <base.remote> <base.branch>`. Compare `git merge-base <approved_sha> <base>` with `git rev-parse <base>`. When they differ, the tip moved:
   - Write `base_sha` (the old merge base) to the pull request in the ledger, and "Merge point 3: compare the ranges after the pr_open report" to `next`. Then send the `REBASE` message, release the lock, write `owner: sub_session`, and wait for the `pr_open` report.
   - A `pr_open` report of a pull request with `base_sha` comes back to this point, not to a review round. Run `git range-diff <base_sha>..<approved_sha> <new base>..<new head>` in the worktree. When each patch is the same (each line of the output has `=`) and `gh pr checks <number>` passes, write the new head to `approved_sha` without a review round, set `base_sha` to null, and start again at point 1. In each other case, set `base_sha` to null and start a new round of [review.md](review.md).
4. **Checks.** `gh pr checks <number>` exits 0 on the head. While a check is pending, wait for `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command, keep the lock, then run point 2 again. A failed check: send the `CHECKS` message, release the lock, and write `owner: sub_session`. The fix gives a new head and a new round.
5. **User items.** The pull request has none of the items of the section `merge.user_items` of `rules.file` on the base branch. Check each item against `gh pr diff <number>` and the explanation of the last review. A "Scope" bullet that the approved plan gives to a later pull request is not a missing bullet. When an item applies, park the slice with `user_item`, name the item in `reason`, release the lock, and leave the pull request open.
6. **Guard.** With `--hammer` and `behind` true, apply [Guard for migrations](#guard-for-migrations).
7. **Merge.** `gh pr merge <number> --<merge.method> --match-head-commit <approved_sha>`. `--match-head-commit` takes the SHA of 40 characters.
8. **Confirm.** Run `gh pr view <number> --json state,mergeCommit`. The merge happened only when the state is `MERGED` and `mergeCommit` has a SHA. Write `merged: true` and that `merge_sha`, with `owner: orchestrator` and the wait in `next`. In each other case, for example a merge queue, delete nothing, release the lock, and park the slice with `needs_user` and the state.
9. **Branch.** Only with `merge.delete_branch` and after point 8 confirmed the merge, run `gh api -X DELETE "repos/{owner}/{repo}/git/refs/heads/<branch>"`. The worktree keeps its local branch.
10. **Waits.** Without `ci.workflow`, release the lock now. With `ci.workflow` and without `deploy.workflow`, wait only for the `ci.workflow` run of the merge as [After each merge](#after-each-merge) says, then release the lock. With `deploy.workflow`, follow [After each merge](#after-each-merge), and release the lock after the result of the deploy is in the deploy record.

Each merge with `deploy.workflow` deploys. The start of a run with merge on is the request of the user to merge and deploy each approved pull request.

## Deploy record

`<git common dir>/ship-features/deploy.json` is the deploy record of the clone, next to the refs of [Coordination](ledger.md#coordination). Only the run that holds the merge lock writes it, and it reads the record again under the lock before it writes. Each other run only reads it. A dry run writes nothing.

```json
{
  "deployed_sha": "46c9593d1f0a2b3c4d5e6f708192a3b4c5d6e7f8",
  "behind": true,
  "checked_at": "2026-12-06T10:00:00Z",
  "failures": [
    {
      "run_id": "20261206-0930-a3f1",
      "pr": 41,
      "merge_sha": "9d8c7b6a5f4e3d2c1b0a9f8e7d6c5b4a39281706",
      "kind": "failed",
      "workflow_run_id": 46700000001,
      "workflow_run_url": "https://github.com/example/shop/actions/runs/46700000001",
      "job": "deploy",
      "step": "Deploy the release",
      "log_tail": "The last 20 lines of the failed step.",
      "cause": "The runner had no connection to the server.",
      "cleared_by": null
    }
  ]
}
```

- `deployed_sha` is the commit on production. A merge is on production when its `merge_sha` is this commit or an ancestor of it.
- `behind` is true while `deployed_sha` differs from the tip of `<base>`. A dry run writes null while a run of the tip has not ended.
- `kind` is `failed`, `not_started` or `time_limit`. `failures` has at most one record for each `workflow_run_id`, and records only with `--hammer`.
- `cleared_by` is the id of the later `deploy.workflow` run that passed, or null.

## Deployed commit

`deployed_sha` is the commit that the newest `deploy.workflow` run on `base.branch` that passed deployed. List the runs:

```bash
gh run list --workflow "<deploy.workflow>" --branch <base.branch> --limit 20 --json databaseId,event,headSha,status,conclusion,createdAt,url
gh run list --workflow "<ci.workflow>" --branch <base.branch> --event push --limit 50 --json databaseId,headSha,status,conclusion,updatedAt,url
```

A `workflow_dispatch` run deploys its own `headSha`. A `workflow_run` run deploys the head of the `ci.workflow` run that started it, and its own `headSha` is the tip at that time, which can be a later commit. Each `ci.workflow` run that ends starts one `workflow_run` deploy run, also a `skipped` one. **Trigger rule.** The trigger of a `workflow_run` deploy run D is sure only when exactly one `ci.workflow` run ended between the start of the deploy run before D and the start of D. That `ci.workflow` run is the trigger. In each other case, for example after a rerun, the trigger is unknown, and the run uses no SHA of it.

The tip can have a `ci.workflow` run or a `deploy.workflow` run that has not ended, for example after a merge by the user. Wait for these runs first, with the limits of [After each merge](#after-each-merge). Then run `git fetch <base.remote> <base.branch>`. `behind` is true when `deployed_sha` differs from `git rev-parse <base>`, and when the trigger of the newest passed deploy is unknown.

**Deploy check of preflight and Resume.** Take the merge lock as [Merge](#merge), point 1, says, and wait for it before the first merge. Under the lock, read the record and the runs again, write `deployed_sha` and `behind`, and release the lock. When `behind` is false, write the id of that deploy run to `cleared_by` of each failure that has none. With `behind` true and without `--hammer`, the run merges nothing onto a production that is behind: stop, and name the last failed run of the tip, or the deploy run with an unknown trigger. With `--hammer`, add a failure record only when none has its `workflow_run_id`, and continue. A dry run reads the record and the runs, and writes nothing.

## After each merge

Find the runs of the merge with the two commands of [Deployed commit](#deployed-commit). The `ci.workflow` run of the merge is the run with `headSha` equal to `merge_sha`. The deploy run of the merge is the first `workflow_run` deploy run whose trigger by the trigger rule is that `ci.workflow` run. A deploy run with an unknown trigger is not the deploy of the merge, and it changes no field of the record. A `skipped` run is not a deploy and not a failed deploy. When no deploy run of the merge starts within `deploy.start_limit_minutes`, the deploy failed with the kind `not_started`. For a `cancelled` deploy run of the merge, take a newer deploy run with the same trigger when one starts within that limit. Else the `cancelled` run is a failed deploy with the kind `failed`.

Without `deploy.workflow`, only the first row of the table applies. A passed `ci.workflow` run ends the wait, and the record does not change.

Wait for each run with this loop, as [Turns](SKILL.md#turns) waits for a command. It writes a line to the run directory every 30 seconds, so the watchdog sees the wait:

```bash
END=$(( $(date +%s) + <limit in seconds> ))
until [ "$(gh run view <workflow run id> --json status --jq .status)" = completed ] || [ "$(date +%s)" -ge "$END" ]; do date >> "<run directory>/wait-<workflow run id>.log"; sleep 30; done
gh run view <workflow run id> --json status,conclusion,headSha,url
```

| Wait for | Limit |
|---|---|
| The `ci.workflow` run of the merge SHA ends | `ci.limit_minutes` after the merge |
| The `deploy.workflow` run of the merge starts | `deploy.start_limit_minutes` after `ci.workflow` passes |
| The `deploy.workflow` run ends | `deploy.limit_minutes` after it starts |

**Without `--hammer`.** The next merge starts only after the deploy passes. Then write `deployed_sha` as [Deployed commit](#deployed-commit) says. A failed run of `ci.workflow` or `deploy.workflow`, or a run that passes its limit, stops the whole run. Go to step 7 and put the failed run first in the report. The user decides the revert or the rollback.

**With `--hammer`.**

1. **`ci.workflow` fails.** Run `gh run rerun <workflow run id> --failed` one time and wait again, because a test can be flaky. A second failure, or a run that passes its limit, stops the whole run, because each later branch starts from a broken base.
2. **The deploy passes.** Write `deployed_sha` and `behind`. Write the run id to `cleared_by` of each failure that has none. The pass ships each earlier merge.
3. **The deploy fails.** A deploy failed when its run ends with a conclusion other than `success` or `skipped`, when no deploy run starts inside its limit, or when the run passes its limit. Set `behind` to true and add one failure record with the pull request, the merge SHA, the run id and URL, the kind, the failed job and step from `gh run view <workflow run id> --json jobs`, the last 20 lines of `gh run view <workflow run id> --log-failed`, and the cause in one sentence. Then continue with the next merge and the next slice. The user starts the deploy again and decides each revert.

## Guard for migrations

`deploy.guard` of the config. While `behind` is true, production runs a release that is several merges old. A deploy that fails after its migrations ran moves the schema and keeps the old code.

While `behind` is true, read each file of `gh pr diff <number> --name-only` under a path of `deploy.guard.paths` before the merge. Park the slice with `deploy_behind` and leave the pull request open when a file does one of the things in `deploy.guard.rules`. `git show <deployed_sha>:<deploy.guard.schema_file>` is the schema on production.

Each slice that needs the parked slice stays `waiting`. Each other slice continues. On a later turn, a slice with `deploy_behind` continues at point 1 of [Merge](#merge) when `behind` is false.

## Final report

With `--hammer`, the final report starts with a deploy section:

- `deployed_sha` and the tip of `<base>`, after a fetch.
- Each merged pull request whose `merge_sha` is not an ancestor of `deployed_sha`. `git merge-base --is-ancestor <merge_sha> <deployed_sha>` gives the answer.
- Each failure record, with its cause, its run URL and its `cleared_by`.
- Each slice that is parked with `deploy_behind`.
- The steps for the user after the fix: the deploy documentation of the repository, and `gh workflow run "<deploy.workflow>"` to deploy the tip again.
- The sentence that no slice of the run was tested on production.
