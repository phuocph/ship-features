# Merge, deploy and hammer mode

Step 6 of [ship-features](SKILL.md) with merge on. Without `ci.workflow`, a merge has no wait. Without `deploy.workflow`, the run has no deploy wait and no hammer mode. Preflight rejects `--hammer` without it, so the rerun of hammer mode and the deploy section of the final report run only with `deploy.workflow`. The config schema rejects `deploy.workflow` without `ci.workflow`, because the deploy of a merge is found through its `ci.workflow` run.

`<base>` is `<base.remote>/<base.branch>`. No run keeps a record of the deploy. Each read asks GitHub.

**GitHub reads.** Each `gh` command names the repository as [State](SKILL.md#state) says. In the deploy check and in the merge gate, a read that exits non-zero, prints nothing or prints an empty list is a stop and never a pass, unless its point says what that exit means. The deploy list of [Deploy state](#deploy-state) says what its empty list means. Merge nothing, and write a `pause` with `github_unreadable`, the command and its output. In preflight, the stop ends the preflight with the same text.

## Actions on GitHub

`gh pr merge`, `gh run rerun` and `gh workflow run` can start a merge or a deploy. The run starts each one only through the launcher, in this order:

1. Add 1 to `action` of the ledger. The new value is the action number `<id>` of this launch, and no launch of the run gets it again. In the same ledger write, write `<action> issued <id> <name>` in `next`, for example `merge issued 7 merge-12`.
2. Run the command through the launcher. `<name>` is `merge-<number>` for a merge, `rerun-<workflow run id>` for a rerun and `dispatch-<workflow>` for a dispatch. `<needs>` is `merge` for a merge and `hammer` for a rerun or a dispatch:

   ```bash
   sh <skill>/scripts/action.sh "<run directory>" <name> <needs> <id> gh <arguments ...>
   ```

The launcher writes its own pid and start to `<run directory>/action-<name>-<id>.pid`, so each launch has its own file. Then it reads the ledger. When no `next` of a slice has the words `issued <id> <name>`, the launch is old or names another action: it prints `superseded`, runs nothing and exits 3. A merge needs merge on. A rerun or a dispatch needs merge on and hammer on. When the mode is off, it prints `off`, runs nothing and exits 3. Exit 3 means that the action did not happen. Exit 70 means that it could not write the pid file or read the ledger, and it ran nothing. Else it runs the command with `exec`, so the pid of the file is the pid of `gh`. Resume, point 2, finds each action through these files.

## Deploy state

With `ci.workflow`, read the CI push runs with the first command. Only with `deploy.workflow`, also read the deploy runs with the second command, and apply the rules of the deploy runs. Without `ci.workflow`, the run reads no workflow state.

```bash
gh run list --workflow "<ci.workflow>" --branch <base.branch> --event push --limit 100 --json databaseId,headSha,status,conclusion,startedAt,updatedAt,url
gh run list --workflow "<deploy.workflow>" --limit 100 --json databaseId,event,headBranch,headSha,status,conclusion,attempt,createdAt,startedAt,updatedAt,url
```

The deploy read has no `--branch`, because GitHub records a `workflow_run` deploy on the default branch, also when the CI run that started it ran on another base branch. A run starts at `startedAt`, and a completed run ends at `updatedAt`. A run can wait in a concurrency queue after GitHub creates it, so only the rule "A deploy still to come" uses `createdAt`.

- **Order.** Read the push runs of `ci.workflow` first, then the deploy runs. A CI run that is not completed at the first read makes the gate wait. A deploy that a CI run starts after the first read is in the deploy list, as active or completed, and "Production is current" sees it.
- **A deploy still to come.** The newest completed CI run is the completed run of the CI list with the latest `updatedAt`. A handoff is expected only when its conclusion is `success`. A deploy run is the handoff of that CI run when its `event` is `workflow_run`, its conclusion is not `skipped`, its `headSha` is the `headSha` of that CI run, and its `createdAt` is at or after that `updatedAt`. A tie counts, because GitHub gives these times in whole seconds. A skipped run and a run of another event, such as a manual dispatch, never count. When a handoff is expected and the deploy list has no handoff run, the deploy of that CI run is still to come. Wait for it with the limit `deploy.start_limit_minutes` after that `updatedAt`, as [After each merge](#after-each-merge) waits, then read again. When no handoff run comes inside the limit, merge nothing, and park the slice with `needs_user` and the CI run in `reason`.
- **One read.** The second command reads all states of the deploy runs in one call, so a run that changes its status between two reads is never lost. An empty list from the second command that exits 0 means that no deploy run exists. Then no deploy is active, and no deploy failed. A command that exits non-zero is a failed read.
- **An active deploy** is a run of the deploy list whose `status` is not `completed`, on any branch.
- **Deploy runs** are the runs of the deploy list with the status `completed`, without the conclusion `skipped`, and with the `headSha` of a run of the CI list. A skipped run deployed nothing, so it hides no failed deploy.
- **The newest deploy run** is the deploy run with the latest `updatedAt`. A rerun keeps the id of its run and gets a new `attempt` and new times, so a rerun of an older run of the list counts by its last attempt.
- **Production is current** when the newest deploy run passed, and no push run of `ci.workflow` on the base ended after that deploy run started.
- **The production commit** is the `headSha` of the last push run of `ci.workflow` that ended before the newest passed deploy run started. When no deploy run passed, there is no production commit.
- **A run that is not completed.** While an active deploy exists, or a push run of `ci.workflow` on the base has a `status` other than `completed`, wait for it with the limits of [After each merge](#after-each-merge), then read again. This holds for `queued`, `pending`, `waiting`, `requested`, `in_progress` and each status that this file does not name. GitHub shows a run that a `concurrency` group holds as `pending`. A user merge can start these runs.

**Deploy check of preflight and Resume.** With merge on and `deploy.workflow`, read the deploy state. When the newest deploy run failed and the run has no `--hammer`, the run merges nothing onto a production that is behind. Stop, and name that run. With `--hammer`, name it in the message of preflight point 6 and continue.

## Merge gate

Each path to a merge, and each `REBASE` message for a merge, goes through the whole gate from point 1. These paths are an approved review, the `pr_open` report after a rebase, a Resume, a `--merge` flag on an approved pull request, a `deploy_behind` slice whose production is current, and each wait inside the gate. Each pass reads each value again. No value of an earlier pass counts. Between the last read and the action, wait for nothing.

**A merge of this run** is a merge of a pull request whose slice has `merge issued <id> <name>`, `merge checking <id> <name>` or merge point 9 in `next`. Point 8 writes `merge issued <id> <name>` before its command, so the ledger names each merge that this run can have started. A pass that starts while `next` is `merge issued <id> <name>` or `merge checking <id> <name>` keeps that `next` until point 2 reads the pull request. Each other merge is a merge of the user.

1. **Mode.** Read `merge` of the ledger. A `--no-merge` of a Resume wrote it before this point. False: set the status `approved` as "Merge off" of step 6 says. When `base_sha` is set and the `REBASE` message did not go out, set `base_sha` to null. Merge nothing, and send no `REBASE`.
2. **Pull request.** `gh pr view <number> --json state,baseRefName,headRefOid,autoMergeRequest,mergeCommit`.
   - `MERGED`: a merge of this run goes to point 9. A merge of the user gets the handling of Resume, point 5.
   - `CLOSED`: write `closed: true`, and park the slice with `pr_closed`.
   - `baseRefName` is not `base.branch`: park the slice with `needs_user`, with the base in `reason`.
   - `headRefOid` is not `approved_sha`: start a new round at point 1 of [review.md](review.md).
   - `autoMergeRequest` is not null: park the slice with `needs_user`. Auto-merge can merge the pull request later without this gate. The user decides.
3. **Merge queue.** `<owner>` and `<name>` are the two parts of `<repo>`:

   ```bash
   gh api --hostname <host> graphql -f query='query($o:String!,$r:String!,$b:String!){repository(owner:$o,name:$r){mergeQueue(branch:$b){id}}}' -f o=<owner> -f r=<name> -f b=<base.branch> \
     --jq 'if .data.repository == null then "unreadable" elif .data.repository.mergeQueue == null then "none" else "queue" end'
   ```

   Exit 0 with `none` passes. `queue` parks the slice with `needs_user`, because a queue merges after this gate, so the run never puts a pull request into a queue. Each other result is a failed read.
4. **User items.** The pull request has none of the items of the section `merge.user_items` of `rules.file` on the base branch. Check each item against `gh pr diff <number>` and the explanation of the last review. A "Scope" bullet that the approved plan gives to a later pull request is not a missing bullet. When an item applies, park the slice with `user_item`, name the item in `reason`, and leave the pull request open.
5. **Deploy.** With `ci.workflow`, read the CI push runs of the [deploy state](#deploy-state), and wait for each one that is not completed. Only with `deploy.workflow`, also read the deploy runs, and wait for each run that is not completed and for a deploy still to come. When the newest deploy run failed and the run has no `--hammer`, merge nothing, and write a `pause` with `deploy_failed`. With `--hammer` and production not current, apply [Guard for migrations](#guard-for-migrations).
6. **Base.** Read the tip of the base from GitHub, fetch that commit, and check that it is an ancestor of the head:

   ```bash
   tip=$(gh api --hostname <host> "repos/<repo>/git/ref/heads/<base.branch>" --jq .object.sha) && [ -n "$tip" ] || exit 1
   git fetch <base.remote> "$tip" || exit 1
   git merge-base --is-ancestor "$tip" <approved_sha>
   ```

   Exit 0 passes. Exit 1 of the last line means that the tip moved. Go to [Rebase](#rebase) with `<tip>`. Each other failure merges nothing, and writes a `pause` with `github_unreadable`.
7. **Checks.** `gh pr checks <number>` on `approved_sha`:
   - Exit 0 passes.
   - The output "no checks reported" passes only when the config has no `ci.workflow`. With `ci.workflow`, it is a failed check.
   - A pending check: wait with `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command, then start again at point 1.
   - Each other non-zero exit is a failed check. Send the `CHECKS` message and write `owner: sub_session`. The fix gives a new head and a new round.
8. **Merge.** Write `merge issued <id> merge-<number> <approved_sha>` in `next`, with a new action number. Run `gh pr merge <number> --repo <host>/<repo> --<merge.method> --match-head-commit <approved_sha>` through the [launcher](#actions-on-github) with the name `merge-<number>` and the needs `merge`. Exit 3 goes to point 1. The command has no `--auto`. `--match-head-commit` takes the SHA of 40 characters, and GitHub merges only when the head is that SHA.

After the merge:

9. **Confirm.** `gh pr view <number> --json state,mergeCommit,autoMergeRequest`. The merge happened only when the state is `MERGED` and `mergeCommit` has a SHA. Write `merged: true` and that `merge_sha`, with `owner: orchestrator` and the wait of point 10 in `next`. In each other case, when `autoMergeRequest` is not null, run `gh pr merge <number> --disable-auto`, and then park the slice with `needs_user` and the state.
10. **Waits.** With `ci.workflow`, follow [After each merge](#after-each-merge). Step 6 sends the `NEXT` message only after these waits passed, also for a merge of this run that Resume finds.

The plugin deletes no branch. The repository setting "Automatically delete head branches" (`delete_branch_on_merge`) deletes the branch of a pull request that GitHub merged. Preflight reads it and names it in its message.

Each merge with `deploy.workflow` deploys. The start of a run with merge on is the request of the user to merge and deploy each approved pull request.

## Rebase

Only merge point 6 starts a rebase, so the gate checked the mode before it.

1. In the worktree, `<old base>` is `git merge-base <tip> <approved_sha>`. The pull request has merge commits when `git rev-list --merges <old base>..<approved_sha>` prints a line. Write `base_sha` (`<old base>`), the `next` "send REBASE", and a new turn out prefix to the ledger, as [Turns](SKILL.md#turns), point 1, says. Send the `REBASE` message of [session-brief.md](session-brief.md) with `<approved_sha>`. Use the merge form when the pull request has merge commits, else the rebase form. Then write the `next` "compare the ranges after the pr_open report" and `owner: sub_session`.
2. A `pr_open` report of a pull request with `base_sha` comes back here, not to a review round. `<new base>` is `git merge-base <base.remote>/<base.branch> <new head>` after a fetch. The shortcut applies only when neither `<base_sha>..<approved_sha>` nor `<new base>..<new head>` has a merge commit, because `git range-diff` leaves out merge commits. With the shortcut, run `git range-diff <base_sha>..<approved_sha> <new base>..<new head>` in the worktree. When each patch is the same (each line of the output has `=`), read `gh pr checks <number>` on the new head with the rules of merge point 7. Exit 0 passes. The output "no checks reported" passes only when the config has no `ci.workflow`. While a check is pending, wait with `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command, then run this point again from its start. When the checks pass, write the new head to `approved_sha`, set `base_sha` to null, and start the gate at point 1. Each other result is a failed check, and a failed check is one of the other cases. In each other case, set `base_sha` to null and start a new round at point 1 of [review.md](review.md).
3. A `blocked` report after a `REBASE` message with a `DROPPED:` line parks the slice with `needs_user`, when the head on GitHub and the head of the worktree are both `<approved_sha>`. Put the line and the `range-diff` output of the report in `reason`. Another round on that head would get the same rebase. Each other `blocked` report after a `REBASE` message, for example a push that GitHub rejected because the branch has a commit that the worktree has not, sets `base_sha` to null and starts a new round at point 1 of [review.md](review.md).

## After each merge

**The `ci.workflow` run of the merge** is the push run of `gh run list --workflow "<ci.workflow>" --commit <merge_sha> --event push`.

**The deploy of the merge** is the first deploy run of the base that starts after the `ci.workflow` run of the merge ends. When another push run of `ci.workflow` on the base ended within 2 minutes of that run, the match is unsure. The report says so, names both `ci.workflow` runs, and treats a failure as a failure of both merges. A `skipped` run is not a deploy run. When no deploy run starts within `deploy.start_limit_minutes`, the deploy failed with the kind `not_started`.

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

**Merge off.** Read `merge` of the ledger before each step of these waits. When it is false, the waits only read GitHub. They run no `gh run rerun`, no `gh workflow run`, and no other command that can start `ci.workflow` or `deploy.workflow`. The launcher also refuses each of these when the ledger has merge off. A failed run then stops the whole run, as without `--hammer`.

**Without `--hammer`.** The next merge of the run starts only after the deploy passes. A failed run of `ci.workflow` or `deploy.workflow`, or a run that passes its limit, stops the whole run. Go to step 7 and put the failed run first in the report. The user decides the revert or the rollback.

**With `--hammer`.**

1. **`ci.workflow` fails.** Read `attempt` with `gh run view <workflow run id> --repo <host>/<repo> --json attempt`. Write `rerun issued <id> rerun-<workflow run id> attempt <attempt>` in `next`, with a new action number, and run `gh run rerun <workflow run id> --repo <host>/<repo> --failed` one time through the [launcher](#actions-on-github) with the name `rerun-<workflow run id>` and the needs `hammer`. Exit 3 handles the failure as without `--hammer`. Then wait again, because a test can be flaky. Only an attempt above the recorded one is the result of the rerun, so the wait loop reads `status,attempt`, and a status of an older attempt does not end the wait. A second failure, or a run that passes its limit, stops the whole run, because each later branch starts from a broken base.
2. **The deploy passes.** Write its run id to `cleared_by` of each record of `failures` that has none. The pass ships each earlier merge.
3. **The deploy fails.** A deploy failed when its run ends with a conclusion other than `success` or `skipped`, when no deploy run starts inside its limit, or when the run passes its limit. Add one record to `failures` of the ledger with the slice, the pull request, the merge SHA, the run id and URL, the kind (`failed`, `not_started` or `time_limit`), the failed job and step from `gh run view <workflow run id> --json jobs`, the last 20 lines of `gh run view <workflow run id> --log-failed`, the cause in one sentence, and `unsure` for an unsure match. Then continue with the next merge and the next slice. The user starts the deploy again and decides each revert.

## Guard for migrations

`deploy.guard` of the config. While production is not current, production runs a release that is several merges old. A deploy that fails after its migrations ran moves the schema and keeps the old code.

At merge point 5, read each file of `gh pr diff <number> --name-only` under a path of `deploy.guard.paths`. Park the slice with `deploy_behind` and leave the pull request open when a file does one of the things in `deploy.guard.rules`. `git show <production commit>:<deploy.guard.schema_file>` is the schema on production. When `deploy.guard` is set, a changed file matches `deploy.guard.paths`, and there is no production commit, the schema on production is unknown. Then park the slice with `needs_user` before the rules of `deploy.guard.rules`, leave the pull request open, and write in `reason` that no deploy run passed, so the guard has no schema to compare.

Each slice that needs the parked slice stays `waiting`. Each other slice continues. On a later turn, a slice with `deploy_behind` goes through the [merge gate](#merge-gate) from point 1 when production is current. The park holds nothing that another run waits for.

## Final report

With `--hammer`, the final report starts with a deploy section:

- The production commit and the tip of `<base>`, after a fetch.
- Each merged pull request of the run whose `merge_sha` is not an ancestor of the production commit. `git merge-base --is-ancestor <merge_sha> <production commit>` gives the answer.
- Each record of `failures`, with its cause, its run URL, `unsure` and `cleared_by`.
- Each slice that is parked with `deploy_behind`.
- The steps for the user after the fix: the deploy documentation of the repository, and `gh workflow run "<deploy.workflow>"` to deploy the tip again.
- The sentence that no slice of the run was tested on production.
