# Merge, deploy and hammer mode

Step 6 of [ship-features](SKILL.md) with merge on. Without `ci.workflow`, a merge has no wait. Without `deploy.workflow`, the run has no deploy record and no hammer mode.

`<base>` is `<base.remote>/<base.branch>`. `<state_dir>` is the state directory of the main checkout.

## Merge

1. **Lock.** `sh <skill>/scripts/lock.sh acquire <state_dir> merge <run id>`. On exit 1, keep `approved_sha`, write the owner of the lock to `next`, and go on with other slices. Try again at the start of each later turn.
2. **Head.** The head of the pull request equals `approved_sha`. A different head: release the lock and start a new round of [review.md](review.md).
3. **Rebase.** Run `git fetch <base.remote> <base.branch>`. Compare `git merge-base <approved_sha> <base>` with `git rev-parse <base>`. When they differ, the tip moved:
   - Write `base_sha` (the old merge base) to the pull request in the ledger, send the `REBASE` message, release the lock, write `owner: sub_session`, and wait for the `pr_open` report.
   - Then run `git range-diff <old base>..<approved_sha> <new base>..<new head>` in the worktree. When each patch is the same (each line of the output has `=`) and `gh pr checks <number>` passes, write the new head to `approved_sha` without a review round, and start again at point 1. In each other case, start a new round of [review.md](review.md).
4. **Checks.** `gh pr checks <number>` exits 0 on the head. While a check is pending, wait for `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command, and keep the lock. A failed check: send the `CHECKS` message, release the lock, and write `owner: sub_session`. The fix gives a new head and a new round.
5. **User items.** The pull request has none of the items of the section `merge.user_items` of `rules.file` on the base branch. Check each item against `gh pr diff <number>` and the explanation of the last review. A "Scope" bullet that the approved plan gives to a later pull request is not a missing bullet. When an item applies, park the slice with `user_item`, name the item in `reason`, release the lock, and leave the pull request open.
6. **Guard.** With `--hammer` and `behind` true, apply [Guard for migrations](#guard-for-migrations).
7. **Merge.**

   ```bash
   gh pr merge <number> --<merge.method> --match-head-commit <approved_sha>
   gh api -X DELETE "repos/{owner}/{repo}/git/refs/heads/<branch>"
   ```

   The second command runs only with `merge.delete_branch`. `--match-head-commit` takes the SHA of 40 characters. The worktree keeps its local branch.
8. Write `merged: true` and the `merge_sha` of `gh pr view <number> --json mergeCommit`, with `owner: orchestrator` and the wait in `next`.
9. **Waits.** Without `ci.workflow`, release the lock now. In each other case, follow [After each merge](#after-each-merge). Release the lock after the result of `deploy.workflow` is in `deploy.json`, or after the `ci.workflow` result when the config has no `deploy.workflow`.

Each merge with `deploy.workflow` deploys. The start of a run with merge on is the request of the user to merge and deploy each approved pull request.

## Deploy record

`<state_dir>/deploy.json` is the deploy record of the clone. Only the run that holds the merge lock writes it. Each other run reads it.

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

`deployed_sha` is the commit that the newest `deploy.workflow` run on `base.branch` that passed checked out:

```bash
gh run list --workflow "<deploy.workflow>" --branch <base.branch> --status success --limit 1 --json databaseId,event,headSha,createdAt --jq '.[0]'
gh run list --workflow "<ci.workflow>" --branch <base.branch> --event push --status success --limit 30 --json headSha,updatedAt --jq '[.[] | select(.updatedAt <= "<createdAt of the deploy run>")] | first | .headSha'
```

A `workflow_run` run deploys the head of the `ci.workflow` run that started it, and its own `headSha` is the tip at that time, which can be a later commit. So `deployed_sha` is the output of the second command. A `workflow_dispatch` run deploys its own `headSha`.

The tip can have a `ci.workflow` run or a `deploy.workflow` run that has not ended, for example after a merge by the user. Wait for these runs first, with the limits of [After each merge](#after-each-merge). Then run `git fetch <base.remote> <base.branch>`. `behind` is true when `deployed_sha` differs from `git rev-parse <base>`.

**Deploy check of preflight and Resume.** Write `deployed_sha` and `behind`. When `behind` is false, write the id of that deploy run to `cleared_by` of each failure that has none. With `behind` true and without `--hammer`, the run merges nothing onto a production that is behind: stop, and name the last failed run of the tip. With `--hammer`, add a failure record only when none has its `workflow_run_id`, and continue.

## After each merge

Find the runs of the merge:

```bash
gh run list --workflow "<ci.workflow>" --branch <base.branch> --commit <merge_sha> --json databaseId,status,conclusion,updatedAt,url
gh run list --workflow "<deploy.workflow>" --branch <base.branch> --event workflow_run --limit 20 --json databaseId,headSha,status,conclusion,createdAt,url --jq '[.[] | select(.createdAt >= "<updatedAt of the ci run>" and .conclusion != "skipped")] | last'
```

The deploy run of a merge is the oldest `deploy.workflow` run that starts after the `ci.workflow` run of the merge SHA ends. The second command prints it, or `null` before it starts. A `ci.workflow` run that fails can also start a deploy run with the conclusion `skipped`. A `skipped` run is not a deploy and not a failed deploy. For a `cancelled` run, take the newest deploy run when one started after it. When no newer run starts within `deploy.start_limit_minutes`, the `cancelled` run is a failed deploy with the kind `failed`.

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
