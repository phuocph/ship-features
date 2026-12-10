# Merge, deploy and hammer mode

Step 6 of [ship-features](SKILL.md). The run merges each approved pull request, unless `no_merge` of the ledger is true. Then the [merge gate](#merge-gate) leaves each approved pull request open. Without `ci.workflow`, a merge has no CI wait. Without `deploy.workflow` and `deploy.command`, the run has no deploy wait and no hammer mode. Preflight rejects `--hammer` without one of them, so the rerun of hammer mode and the deploy section of the final report run only with one of them. With `no_deploy` of the ledger true, the run starts no [deploy by command](#deploy-by-command), and the deploy check and the merge gate read no production commit. Preflight rejects `--no-deploy` with `deploy.workflow`, because GitHub starts that workflow after each merge, and the plugin cannot turn it off. Preflight also rejects `--hammer` with `no_deploy` true, so such a run has no hammer mode. With `ci.workflow`, the deploy of a merge is found through its `ci.workflow` run. Without `ci.workflow`, it is found by the merge SHA.

`<base>` is `<base.remote>/<base.branch>`. With `deploy.workflow`, no run keeps a record of the deploy, and each read asks GitHub. With `deploy.command`, [Production by command](#production-by-command) has the reads.

**GitHub reads.** Each `gh` command names the repository as [State](SKILL.md#state) says. In the deploy check and in the merge gate, a read that exits non-zero, prints nothing or prints an empty list is a stop and never a pass, unless its point says what that exit means. The deploy list of [Deploy state](#deploy-state) says what its empty list means. Merge nothing, and write a `pause` with `github_unreadable`, the command and its output. In preflight, the stop ends the preflight with the same text.

## Actions on GitHub

The run starts `gh pr merge` and, with hammer on, `gh run rerun`. It dispatches no workflow. With `no_merge` true, it starts no `gh pr merge`. Before each command, write the action and its target to `next`: `merge <number> at <approved_sha>` or `rerun <workflow run id> from attempt <attempt>`. Then run the command. A merge runs with `--match-head-commit <approved_sha>`, so a second try of the same merge changes nothing. A rerun runs only while `hammer` of the ledger is true. Resume, point 2, reads the outcome of each action from GitHub.

## Deploy state

With `ci.workflow`, read the CI push runs with the first command. Only with `deploy.workflow`, also read the deploy runs with the second command, and apply the rules of the deploy runs. With neither key, the run reads no workflow state.

```bash
gh run list --workflow "<ci.workflow>" --branch <base.branch> --event push --limit 100 --json databaseId,headSha,status,conclusion,startedAt,updatedAt,url
gh run list --workflow "<deploy.workflow>" --limit 100 --json databaseId,headBranch,headSha,status,conclusion,attempt,startedAt,updatedAt,url
```

The deploy read has no `--branch`, because GitHub records a `workflow_run` deploy on the default branch, also when the CI run that started it ran on another base branch. A run starts at `startedAt`, and a completed run ends at `updatedAt`. A run can wait in a concurrency queue after GitHub creates it, so no rule uses `createdAt`.

- **Order.** Read the push runs of `ci.workflow` first, then the deploy runs. A CI run that is not completed at the first read makes the gate wait. The seconds between the end of a CI run and the deploy run that GitHub creates for it are a limit of [SKILL.md](SKILL.md#limits).
- **One read.** The second command reads all states of the deploy runs in one call, so a run that changes its status between two reads is never lost. An empty list from the second command that exits 0 means that no deploy run exists. Then no deploy is active, and no deploy failed. A command that exits non-zero is a failed read.
- **An active deploy** is a run of the deploy list whose `status` is not `completed`, on any branch.
- **Deploy runs** are the runs of the deploy list with the status `completed`, the `headBranch` `base.branch`, and no conclusion `skipped`, whatever their trigger. A skipped run deployed nothing, so it hides no failed deploy. A run of another branch, for example a manual run on a feature branch, is never a deploy run, so it hides no failed deploy of the base.
- **The newest deploy run** is the deploy run with the latest `updatedAt`. A rerun keeps the id of its run and gets a new `attempt` and new times, so a rerun of an older run of the list counts by its last attempt. Get it from the output of the second command with this filter. Null means that the base has no deploy run:

  ```bash
  jq --arg base "<base.branch>" '[.[] | select(.status == "completed" and .headBranch == $base and .conclusion != "skipped")] | max_by(.updatedAt)' <deploy list>
  ```
- **Production is current** with `ci.workflow` when the newest deploy run passed, and no push run of `ci.workflow` on the base ended after that deploy run started. Without `ci.workflow`, production is current when the production commit is the tip of the base, and no active deploy exists. The first line of the **Base** point of the [merge gate](#merge-gate) reads the tip.
- **The production commit** with `ci.workflow` is the `headSha` of the last push run of `ci.workflow` that ended before the newest passed deploy run started. Without `ci.workflow`, it is the `headSha` of the newest passed deploy run of the base. Get it from the output of the second command with this filter. `none` means that no deploy run passed:

  ```bash
  jq -r --arg base "<base.branch>" '[.[] | select(.status == "completed" and .headBranch == $base and .conclusion == "success")] | max_by(.updatedAt) | .headSha // "none"' <deploy list>
  ```

  When no deploy run passed, there is no production commit.
- **A run that is not completed.** While an active deploy exists, or a push run of `ci.workflow` on the base has a `status` other than `completed`, wait for it with the limits of [After the merge](#after-the-merge), then read again. This holds for `queued`, `pending`, `waiting`, `requested`, `in_progress` and each status that this file does not name. GitHub shows a run that a `concurrency` group holds as `pending`. A user merge can start these runs.

**Deploy check of preflight and Resume.** The check guards a merge, so it runs only with `no_merge` false. A Resume with `--merge` runs it before the first merge. With `no_deploy` true, the check does not run, so a production that is behind stops no call. A Resume with `--deploy` runs it before the first merge. With `deploy.workflow`, read the deploy state. When the newest deploy run failed and the run has no `--hammer`, the run merges nothing onto a production that is behind. Stop, and name that run. With `--hammer`, name it in the message of preflight point 6 and continue.

With `deploy.command`, read the production commit as [Production by command](#production-by-command) says. `current` passes. With `behind` and without `--hammer`, the run merges nothing onto a production that is behind. Stop, and name the production commit and the tip. With `--hammer`, name both in the message of preflight point 6 and continue.

## Production by command

With `deploy.command`, `deploy.version_command` gives the production commit. Each read runs the command again. `deploys` of the ledger records the deploys of the run, and is never the source of the production commit. So a failed deploy of an earlier run, a deploy by hand and a rollback show in the next read.

`<tip>` is the commit that production must run. It is the tip of `<base>` after `git fetch <base.remote> <base.branch>`, and the merge SHA in the check of a [deploy by command](#deploy-by-command). Put the command as the config gives it in place of `<deploy.version_command>`. The line `SHIP_FEATURES_COMMAND` ends it:

```bash
sh "<skill>/scripts/production.sh" "<main checkout>" <tip> "<run directory>/production" <<'SHIP_FEATURES_COMMAND'
<deploy.version_command>
SHIP_FEATURES_COMMAND
```

[production.sh](scripts/production.sh) runs the command with `sh -c` in the main checkout, with its stdout in `production.out` and its stderr in `production.err` of the run directory. At 120 seconds, or at `SHIP_FEATURES_READ_LIMIT` seconds, it stops the command as `deploy.sh` stops a [deploy by command](#deploy-by-command). It prints one JSON line with `result`, `sha`, `tip`, `exit`, `time_limit`, `output` (the stdout) and `errors` (the stderr):

| `result` | Exit | Meaning |
|---|---|---|
| `current` | 0 | The production commit is `<tip>`. Production is current |
| `behind` | 1 | The production commit is an ancestor of `<tip>` |
| `off_base` | 2 | The production commit is not `<tip>` and not an ancestor of it, or the clone does not have it |
| `unreadable` | 3 | The command exited non-zero, passed its time limit, or its stdout is not one SHA of 40 lowercase hex characters. Stderr does not count |

`unreadable` and `off_base` are failed reads. A failed read merges nothing, and writes a `pause` with `production_unreadable`. `detail` has the command, `output`, `errors` and `time_limit`, or the SHA that is not on the base. In preflight and Resume, a failed read ends the call with the same text. The check of a deploy by command has its own rule.

The orchestrator runs `deploy.command` and `deploy.version_command` as the config gives them. It reads, prints and copies no file that they read.

## CI status

With `ci.status_context`, the CI result of a head is the commit status of that context. `gh pr checks` and the checks of GitHub Actions do not count. The sub session runs `ci.command` on the pushed head, as its brief says, and the command writes the status. The orchestrator never runs `ci.command`.

Read the status of the head `<sha>` with these lines:

```bash
s=$(gh api --hostname <host> "repos/<repo>/commits/<sha>/status") || exit 1
printf '%s\n' "$s" | jq -r --arg c "$(jq -r .config.ci.status_context "<run directory>/run.json")" '[.statuses[] | select(.context == $c) | .state] | first // "missing"'
```

GitHub gives the newest status of each context. The output is its state, or `missing` when the head has no status of that context. Only `success` passes. `missing`, `pending`, `failure` and `error` fail, and nothing waits, because the command writes its last status before it exits. A read that exits non-zero or prints nothing is a stop by **GitHub reads**, also at point 1 of [review.md](review.md). The `pause` keeps the point that read in `next`.

## Merge gate

Each approved pull request runs the merge gate, always from its start. It runs after an approved review, after the `pr_open` report of a rebase, on a Resume, for a `deploy_behind` slice whose production is current, and after each wait inside the gate. Each run reads each value again, so a repeat is safe. No value of an earlier run counts. Between the last read and the merge, wait for nothing.

**Merge off.** Read `no_merge` of the ledger at the start of each run of the gate, because a Resume can change it. With `no_merge` true, the gate runs only point 1 and point 3. When no case of point 1 applies and point 3 finds no item, park the slice with `merge_off` and leave the pull request open. Points 2 and 4 to 7 do not run, so the run starts no `gh pr merge` and sends no `REBASE`. The park reasons of [ledger.md](ledger.md#park-reasons) say how the slice continues.

1. **Pull request.** `gh pr view <number> --json state,baseRefName,headRefOid,autoMergeRequest,mergeCommit`.
   - `MERGED`: run [After the merge](#after-the-merge).
   - `CLOSED`: write `closed: true`, and park the slice with `pr_closed`.
   - `baseRefName` is not `base.branch`: park the slice with `needs_user`, with the base in `reason`.
   - `headRefOid` is not `approved_sha`: start a new round at point 1 of [review.md](review.md).
   - `autoMergeRequest` is not null: park the slice with `needs_user`. Auto-merge can merge the pull request later without this gate. The user decides.
2. **Merge queue.** `<owner>` and `<name>` are the two parts of `<repo>`:

   ```bash
   gh api --hostname <host> graphql -f query='query($o:String!,$r:String!,$b:String!){repository(owner:$o,name:$r){mergeQueue(branch:$b){id}}}' -f o=<owner> -f r=<name> -f b=<base.branch> \
     --jq 'if .data.repository == null then "unreadable" elif .data.repository.mergeQueue == null then "none" else "queue" end'
   ```

   Exit 0 with `none` passes. `queue` parks the slice with `needs_user`, because a queue merges after this gate, so the run never puts a pull request into a queue. Each other result is a failed read.
3. **User items.** The pull request has none of the items of the section `merge.user_items` of `rules.file` on the base branch. Check each item against `gh pr diff <number>` and the explanation of the last review. A "Scope" bullet that the approved plan gives to a later pull request is not a missing bullet. When an item applies, park the slice with `user_item`, name the item in `reason`, and leave the pull request open.
4. **Deploy.** With `ci.workflow`, read the CI push runs of the [deploy state](#deploy-state), and wait for each one that is not completed. Only with `deploy.workflow`, also read the deploy runs, and wait for each run that is not completed. When the newest deploy run failed and hammer is off, merge nothing, and write a `pause` with `deploy_failed`. With `deploy.command`, when `deploys` has a record whose `result` is null, wait until that deploy ends, then run the merge gate again. Else read `no_deploy` of the ledger, because a Resume can change it. With `no_deploy` false, read the production commit as [Production by command](#production-by-command) says. When it is `behind` and hammer is off, merge nothing, and write a `pause` with `deploy_failed`. With `no_deploy` true, the point reads no production commit, so a production that is behind stops no merge and writes no `pause`. With hammer on and production not current, apply [Guard for migrations](#guard-for-migrations).
5. **Base.** Read the tip of the base from GitHub, fetch that commit, and check that it is an ancestor of the head:

   ```bash
   tip=$(gh api --hostname <host> "repos/<repo>/git/ref/heads/<base.branch>" --jq .object.sha) && [ -n "$tip" ] || exit 1
   git fetch <base.remote> "$tip" || exit 1
   git merge-base --is-ancestor "$tip" <approved_sha>
   ```

   Exit 0 passes. Exit 1 of the last line means that the tip moved. Go to [Rebase](#rebase) with `<tip>`. Each other failure merges nothing, and writes a `pause` with `github_unreadable`.
6. **Checks.** With `ci.status_context`, read the [CI status](#ci-status) of `approved_sha`. `success` passes, and each other output is a failed check. Without `ci.status_context`, run `gh pr checks <number>` on `approved_sha`:
   - Exit 0 passes.
   - The output "no checks reported" passes only when the config has no `ci.workflow`. With `ci.workflow`, it is a failed check.
   - A pending check: wait with `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command, then run the merge gate again.
   - Each other non-zero exit is a failed check.

   A failed check merges nothing. Send the `CHECKS` message and write `owner: sub_session`. The fix gives a new head and a new round.
7. **Merge.** Write `merge <number> at <approved_sha>` in `next`. Then run `gh pr merge <number> --repo <host>/<repo> --<merge.method> --match-head-commit <approved_sha>`. The command has no `--auto`. `--match-head-commit` takes the SHA of 40 characters, and GitHub merges only when the head is that SHA. Then run [After the merge](#after-the-merge).

The plugin deletes no branch. The repository setting "Automatically delete head branches" (`delete_branch_on_merge`) deletes the branch of a pull request that GitHub merged. Preflight reads it and names it in its message.

Each merge with `deploy.workflow` deploys. The start of a run is the request of the user to merge and deploy each approved pull request, unless `no_merge` is true. Then a Resume with `--merge` is that request.

## Rebase

Only the **Base** point of the [merge gate](#merge-gate) starts a rebase.

1. In the worktree, `<old base>` is `git merge-base <tip> <approved_sha>`. The pull request has merge commits when `git rev-list --merges <old base>..<approved_sha>` prints a line. Write `base_sha` (`<old base>`), the `next` "send REBASE", and a new turn out prefix to the ledger, as [Turns](SKILL.md#turns), point 1, says. Send the `REBASE` message of [session-brief.md](session-brief.md) with `<approved_sha>`. Use the merge form when the pull request has merge commits, else the rebase form. Then write the `next` "compare the ranges after the pr_open report" and `owner: sub_session`.
2. A `pr_open` report of a pull request with `base_sha` comes back here, not to a review round. `<new base>` is `git merge-base <base.remote>/<base.branch> <new head>` after a fetch. The shortcut applies only when neither `<base_sha>..<approved_sha>` nor `<new base>..<new head>` has a merge commit, because `git range-diff` leaves out merge commits. With the shortcut, run `git range-diff <base_sha>..<approved_sha> <new base>..<new head>` in the worktree. When each patch is the same (each line of the output has `=`), check the new head by the **Checks** point of the [merge gate](#merge-gate), with the new head in place of `approved_sha`. A pending check waits as that point says, and then this point runs again from its start. When the checks pass, write the new head to `approved_sha`, set `base_sha` to null, and run the merge gate. A failed check sends no `CHECKS` message here. It is one of the other cases. In each other case, set `base_sha` to null and start a new round at point 1 of [review.md](review.md).
3. A `blocked` report after a `REBASE` message with a `DROPPED:` line parks the slice with `needs_user`, when the head on GitHub and the head of the worktree are both `<approved_sha>`. Put the line and the `range-diff` output of the report in `reason`. Another round on that head would get the same rebase. Each other `blocked` report after a `REBASE` message, for example a push that GitHub rejected because the branch has a commit that the worktree has not, sets `base_sha` to null and starts a new round at point 1 of [review.md](review.md).

## After the merge

Run this procedure for each merged pull request of a slice, also for a merge by the user. A repeat is safe, because it reads the state again.

1. **Confirm.** `gh pr view <number> --json state,baseRefName,mergeCommit,autoMergeRequest`. The merge happened only when the state is `MERGED` and `mergeCommit` has a SHA. Then, when `baseRefName` is not `base.branch`, park the slice with `needs_user` and the base in `reason`. Else write `merged: true` and that `merge_sha`, with `owner: orchestrator` and "After the merge" in `next`. When the merge did not happen and `autoMergeRequest` is not null, run `gh pr merge <number> --disable-auto`. Then park the slice with `needs_user` and the state.
2. **Waits.** With `ci.workflow` or `deploy.workflow`, wait for the runs of the merge as the rest of this section says. With `deploy.command`, the [deploy by command](#deploy-by-command) is the last wait. It starts after the `ci.workflow` run of the merge passed, or right away without `ci.workflow`. With `no_deploy` true, the route filter of that section starts no deploy for a merge without a record. Then the `ci.workflow` run of the merge is the only wait, when the config has that key. Continue with [step 6](SKILL.md#6-finish-the-pull-request), also for a slice that is parked, when the waits pass, without a wait, or with hammer on after a failed deploy that **Hammer on** wrote to `failures`. Step 6 then sends `NEXT` for the next pull request of the slice. Each other failure stops the whole run, as **Hammer off** and **Hammer on** say.

**The `ci.workflow` run of the merge** is the push run of `gh run list --workflow "<ci.workflow>" --commit <merge_sha> --event push`.

**The deploy of the merge** with `ci.workflow` is the first deploy run of the base that starts after the `ci.workflow` run of the merge ends. When another push run of `ci.workflow` on the base ended within 2 minutes of that run, the match is unsure. The report says so, names both `ci.workflow` runs, and treats a failure as a failure of both merges. A `skipped` run is not a deploy run. When no deploy run starts within `deploy.start_limit_minutes`, the deploy failed with the kind `not_started`.

**The deploy of the merge without `ci.workflow`** is the run of `deploy.workflow` for the merge SHA. A rerun or a dispatch gives the merge SHA more than one run, and the run with the latest `updatedAt` counts. Read the runs with the first line, and get the state of the deploy from its output with the filter of the second line:

```bash
gh run list --workflow "<deploy.workflow>" --commit <merge_sha> --limit 100 --json databaseId,status,conclusion,startedAt,updatedAt,url
jq -r 'max_by(.updatedAt) | if . == null then "not_started" elif .status != "completed" then "pending" elif .conclusion == "success" then "success" elif .conclusion == "skipped" then "skipped" else "failed" end' <merge deploy list>
```

Read both lines every 30 seconds, as [Turns](SKILL.md#turns) waits for a command, until the filter gives `success`, `skipped` or `failed`, or the limit of the table passes. A read that exits non-zero gives no state, and the wait reads again. `success` passes. `skipped` is a failed deploy with the kind `skipped`, because the merge is not on production. `failed` is a failed deploy with the kind `failed`. At the limit, the deploy failed with the kind `not_started` when no read found a run, and with the kind `time_limit` in each other case. The match is never unsure.

With `ci.workflow`, wait for each run with this loop, as [Turns](SKILL.md#turns) waits for a command:

```bash
END=$(( $(date +%s) + <limit in seconds> ))
until [ "$(gh run view <workflow run id> --json status --jq .status)" = completed ] || [ "$(date +%s)" -ge "$END" ]; do sleep 30; done
gh run view <workflow run id> --json status,conclusion,headSha,url
```

| Wait for | Limit |
|---|---|
| The `ci.workflow` run of the merge ends | `ci.limit_minutes` after the merge |
| The deploy run of the merge starts | `deploy.start_limit_minutes` after `ci.workflow` passes, or after the merge without `ci.workflow` |
| The deploy run ends | `deploy.limit_minutes` after it starts |

Without `deploy.workflow`, only the first row applies, and a passed `ci.workflow` run ends the wait. Without `ci.workflow`, the first row does not apply.

**Hammer mode.** Read `hammer` of the ledger before each step of these waits, because a Resume can change it.

**Hammer off.** The waits of the workflows only read GitHub. They run no `gh run rerun`, no `gh workflow run`, and no other command that can start `ci.workflow` or `deploy.workflow`. The next merge of the run starts only after the deploy passes. A failed run of `ci.workflow` or `deploy.workflow`, a run that passes its limit, or a failed [deploy by command](#deploy-by-command), stops the whole run. Each other failed deploy of point 3 of **Hammer on** also stops the whole run. Go to step 7 and put the failed run or deploy first in the report. The user decides the revert or the rollback.

**Hammer on.**

1. **`ci.workflow` fails.** Read `attempt` with `gh run view <workflow run id> --repo <host>/<repo> --json attempt`. Write `rerun <workflow run id> from attempt <attempt>` in `next`. Then run `gh run rerun <workflow run id> --repo <host>/<repo> --failed` one time. Then wait again, because a test can be flaky. Only an attempt above the recorded one is the result of the rerun, so the wait loop reads `status,attempt`, and a status of an older attempt does not end the wait. A second failure, or a run that passes its limit, stops the whole run, because each later branch starts from a broken base.
2. **The deploy passes.** Write its run id, or `k` of a deploy by command, to `cleared_by` of each record of `failures` that has none. The pass ships each earlier merge.
3. **The deploy fails.** A deploy failed when its run ends with a conclusion other than `success` or `skipped`, when no deploy run starts inside its limit, or when the run passes its limit. Without `ci.workflow`, a deploy run of the merge that ends as `skipped` also failed. Add one record to `failures` of the ledger with the slice, the pull request, the merge SHA, the run id and URL, the kind (`failed`, `not_started`, `time_limit` or `skipped`), the failed job and step from `gh run view <workflow run id> --json jobs`, the last 20 lines of `gh run view <workflow run id> --log-failed`, the cause in one sentence, and `unsure` for an unsure match. Then continue with the next merge and the next slice. The user starts the deploy again and decides each revert. [Deploy by command](#deploy-by-command) has the record of a failed deploy by command.

## Deploy by command

With `deploy.command`, the run deploys each merge from the machine, unless `no_deploy` of the ledger is true. [After the merge](#after-the-merge) runs these points one time for each `merge_sha`. When `deploys` has a record with this `merge_sha`, continue that record at the point that this filter prints. `1` means that no record exists. `0` means that the run starts no deploy for this merge, and the wait of [After the merge](#after-the-merge), point 2, passes. Never start a second deploy of one merge:

```bash
jq -r --arg m "<merge_sha>" '.no_deploy as $off | [.deploys[] | select(.merge_sha == $m)] | first | if . == null then (if $off then 0 else 1 end) elif .started == null then 2 elif .result == null then 4 elif .result == "passed" then 7 elif $off then 0 else 8 end' "<run directory>/run.json"
```

**Deploy off.** The filter reads `no_deploy` at each run, because a Resume can change it. With `no_deploy` true, it prints `0` for a merge without a record, and for a record with `failed` or `time_limit`, so point 8 reads no production commit. A record whose `result` is null continues to its result at point 2 or point 4, because the ledger names that deploy. Its point 5 reads the production commit one time. A merge whose "After the merge" ended with `0` gets no deploy later. No later call runs "After the merge" for it, also after a Resume with `--deploy`. The merge section of the [final report](#final-report) says when the user deploys the tip of the base.

1. **Record.** Add 1 to `deploy` of the ledger. `<k>` is the new value. `<deploy worktree>` is the absolute path `<main checkout>/<worktree_dir>/<run id>.deploy-<k>`, by the pattern of a [probe](SKILL.md#probes). `<out prefix>` is `<run directory>/deploy-<k>`. Add a record to `deploys` with `k`, `slice`, `pr`, `merge_sha`, `<out prefix>.log` in `log`, and null in `started`, `ended`, `exit`, `version` and `result`. Write `deploy <k> of <merge_sha>` in `next`, and write the ledger.
2. **Worktree.** Run `git fetch <base.remote> <base.branch>`. Then create a detached worktree at the merge SHA. No Git hook of the repository runs. When the path exists from an earlier try of this deploy, use it. A failure is a failed deploy, with the output in the cause:

   ```bash
   git -C "<main checkout>" -c core.hooksPath=/dev/null worktree add --detach "<deploy worktree>" <merge_sha>
   ```

3. **Start.** Write the time in epoch seconds to `started` of the record, and write the ledger. Then run [deploy.sh](scripts/deploy.sh) as a detached process. `<limit seconds>` is `deploy.limit_minutes` times 60:

   ```bash
   nohup sh "<skill>/scripts/deploy.sh" "<run directory>/run.json" "<out prefix>" "<deploy worktree>" <limit seconds> > "<out prefix>.out" 2>&1 &
   ```

   `deploy.sh` runs `deploy.command` of the ledger with `sh -c` in the worktree, with its output in `<out prefix>.log`. The command starts only after `<out prefix>.pid` exists, in the format of the [adapter contract](adapters/README.md). At the time limit, `deploy.sh` reads `ps -A -o pid= -o ppid=` one time and sends TERM to the command and to each process below it. After `SHIP_FEATURES_STOP_GRACE` seconds, default 30, it sends KILL to each of them that still runs with the same start. Then it writes `<out prefix>.result.json` with `exit`, `time_limit` and `log`, and last `<out prefix>.exit`. Its own exit is 124 at the time limit, else the exit of the command.
4. **Wait.** Run `sh <skill>/scripts/wait.sh "<out prefix>" <started> <limit> 0` as [Turns](SKILL.md#turns), point 3, says. `done` and `stopped` go to point 5. `timeout` waits again, because `deploy.sh` keeps its own time limit. `not_started` runs points 2 and 3 again, because the command never runs without its `.pid`. `dead` is a failed deploy with the cause "the deploy process ended without an exit", and never a second start. `unknown` follows its row of the table of [Turns](SKILL.md#turns).
5. **Check.** Read the production commit as [Production by command](#production-by-command) says, with `<merge_sha>` as `<tip>`. The deploy passed when `<out prefix>.result.json` has `exit` 0 and `time_limit` false, and the read gives `current`. Each other case is a failed deploy, also a failed read, which writes no `pause` here. Write the time in epoch seconds to `ended`, `exit` of `.result.json` to `exit`, `output` of the read to `version`, and `passed`, `time_limit` or `failed` to `result`.
6. **Remove.** Remove the worktree, also after a failed deploy. When the remove fails, name the path in the final report for the user to remove:

   ```bash
   git -C "<main checkout>" worktree remove --force "<deploy worktree>"
   ```

7. **Result.** A passed deploy is a passed wait of [After the merge](#after-the-merge), point 2. With hammer on, it also writes `<k>` to `cleared_by` of each record of `failures` that has none. With hammer off, a failed deploy stops the whole run, as **Hammer off** says. With hammer on, a failed deploy adds one record to `failures`, when `failures` has none with this merge SHA, with the slice, the pull request, the merge SHA, the kind `time_limit` or `failed`, null in `workflow_run_id` and `workflow_run_url`, its log in `log`, the cause in one sentence, `unsure` false and `cleared_by` null. Then the run continues.
8. **Repair.** A record with `failed` or `time_limit` comes from an earlier call. Read the production commit as [Production by command](#production-by-command) says. `current` means that production runs the tip of the base, and so the merge, for example after a deploy by hand. Then the wait of [After the merge](#after-the-merge), point 2, passes, and the record keeps its result. Each other result is the failed deploy of point 7 again.

## Guard for migrations

`deploy.guard` of the config. While production is not current, production runs a release that is several merges old. A deploy that fails after its migrations ran moves the schema and keeps the old code.

At the **Deploy** point of the [merge gate](#merge-gate), read each file of `gh pr diff <number> --name-only` under a path of `deploy.guard.paths`. Park the slice with `deploy_behind` and leave the pull request open when a file does one of the things in `deploy.guard.rules`. `git show <production commit>:<deploy.guard.schema_file>` is the schema on production. When `deploy.guard` is set, a changed file matches `deploy.guard.paths`, and there is no production commit, the schema on production is unknown. Then park the slice with `needs_user` before the rules of `deploy.guard.rules`, leave the pull request open, and write in `reason` that no deploy run passed, so the guard has no schema to compare.

Each slice that needs the parked slice stays `waiting`. Each other slice continues. On a later turn, a slice with `deploy_behind` runs the [merge gate](#merge-gate) when production is current. The park holds nothing that another run waits for.

## Final report

With `deploy.workflow` and `deploy.command` null, or with `no_deploy` true, the run deploys nothing. The final report has a merge section right after the run id:

- Each merged pull request of the run, with its `merge_sha`, or the line that the run merged nothing.
- The tip of `<base>` after a fetch, and whether it is ready to deploy. The tip is ready only when it is the `merge_sha` of a pull request of the run and, with `ci.workflow`, the newest run of `gh run list --workflow "<ci.workflow>" --commit <tip> --event push --json status,conclusion` has the status `completed` and the conclusion `success`. Then the user deploys this commit. With `no_deploy` true and `deploy.command`, the section says that `--no-deploy` turned the deploy off, and that the user runs `deploy.command` in a checkout of this commit. In each other case, the section says that the tip is not ready to deploy, and names the cause: a run of `ci.workflow` that failed or did not end, a read that failed, or a tip that the run did not merge.

With hammer on, or with `deploy.command` and `no_deploy` false, the final report has a deploy section right after the run id:

- The production commit and the tip of `<base>`, after a fetch. With `deploy.command`, a new read of [Production by command](#production-by-command) gives the production commit.
- Each merged pull request of the run whose `merge_sha` is not an ancestor of the production commit. `git merge-base --is-ancestor <merge_sha> <production commit>` gives the answer.
- Each record of `failures`, with its cause, its run URL, `unsure` and `cleared_by`.
- With `deploy.command`, each record of `deploys` whose `result` is not `passed`, with its `result`, its `exit` and the path of its log. The report copies no line of the log. After `time_limit`, it says that the deploy tool can keep a lock on the server.
- Each slice that is parked with `deploy_behind`.
- The steps for the user after the fix: the deploy documentation of the repository, and `gh workflow run "<deploy.workflow>"` to deploy the tip again. With `deploy.command`, run `deploy.command` in a checkout of the tip.
- With hammer on, the sentence that no slice of the run was tested on production.
