# Ledger

The ledger of [ship-features](SKILL.md) is `run.json` in the run directory. [run.schema.json](schemas/run.schema.json) is its schema. A dry run writes the same schema to `dry-run.json`. The orchestrator of the run is its only writer. It writes the whole file to `run.json.tmp` after each change of state and renames it to `run.json`.

## State directory

```
<state_dir>/
├── specs/                          specs from to-slice
└── runs/<run id>/
    ├── run.json                    the ledger
    ├── notice.txt                  the text of the last notice
    ├── production.out, .err        the stdout and the stderr of the last read of deploy.version_command
    ├── probe-<k>-*                 the files of probe attempt k
    ├── deploy-<k>.*                the files of deploy k: .pid, .log, .out, .result.json, .exit
    └── slice-<id>/
        ├── spec.md
        ├── brief.md
        ├── turn-<k>.*              the files of turn k of the sub session
        ├── review-pr<n>-r<k>-t<t>.* the files of try t of review round k
        └── review-pr<n>-replies.md  the replies to findings outside real use
```

[tests/fixtures/run.json](../../tests/fixtures/run.json) is a full ledger. CI checks it against the schema.

## Runs at the same time

Runs of one clone share the [merge lock](deploy.md#merge-lock). The lock is `refs/ship-features/merge-lock` in the common Git directory, across worktrees and values of `state_dir`. The ref points to a JSON blob. When held, the blob records `run_id`, `slice`, `pr`, `acquired_at` in UTC, `session_id` of the acquiring orchestrator, and the absolute path `ledger` of the holder's `run.json`. When free, the ref holds a new value that marks the last release. Each acquisition and release changes the ref value.

Each run reads the ledgers of other runs to find slice or branch conflicts. The lock status reads the holder's `ended_at` and `orchestrator.updated_at`. It gives `health` as `ended` if the holder ended, `stalled` if its last write is at least the waiting run's `limits.stall_minutes` old, and `active` otherwise. When it cannot read that ledger time, it uses the acquisition time. No run clears another run's lock.

### Pull request membership

For [one pull request](merge-pr.md), check every pull request in each open ledger. Use the `url` from GitHub. Read the [merge lock](deploy.md#merge-lock) first. Set `owner` to its compact `owner` JSON when held, or to `null` when free. An ended holder counts only for its recorded `slice` and `pr`.

```sh
sh "<skill>/scripts/pr-membership.sh" "<main checkout>/<state_dir>/runs" "<pull request URL>" "$owner"
```

The script matches the host, repository and pull request number. It returns the matching run ids as one JSON list. An empty list lets the call continue. A non-zero exit stops the call. Report the error.

## Fields

- `ended_at` is null while the run works. The orchestrator writes the time with the final report, after the end of each turn ([End of a run](SKILL.md#7-continue-or-stop)). Resume sets it to null again.
- `orchestrator` has `agent`, `session_id` and `updated_at`. `session_id` is the session id that `self` of the main adapter printed. `updated_at` is the time of the last ledger write in `YYYY-MM-DDTHH:MM:SSZ` format. A session with another id that reads the ledger leaves it alone, unless the call has `--run <id>`. A null id matches no session.
- `probe` counts the probe attempts of the run. `probe_path` is null, or the path of the probe worktree that exists now. [Probes](SKILL.md#probes) writes and removes it, and so does [Resume](SKILL.md#resume), point 4. `probe_launch` is null, or `{"out_prefix", "out_started"}` of the probe launch that runs now. The two launches of a probe run one after the other, so one record is enough. The end of its out prefix, `-review` or `-sub`, names the stage of the attempt.
- `failures` has one record for each failed deploy of a merge of this run, only with hammer on. [After the merge](deploy.md#after-the-merge) writes it. For a [deploy by command](deploy.md#deploy-by-command), `workflow_run_id` and `workflow_run_url` are null, `log` is the path of its log, and `cleared_by` is `k` of the deploy that passed.
- `deploy` counts the deploys by command of the run. `deploys` has one record for each of them: `k`, `slice`, `pr`, `merge_sha`, `started` and `ended` in epoch seconds, the `exit` of the command, the stdout of the read of `deploy.version_command` in `version`, `result` and the absolute path of the log. `result` is null while the deploy runs, then `passed`, `failed` or `time_limit`. The record is never the source of the production commit. [Deploy by command](deploy.md#deploy-by-command) writes it.
- `agent` is the main agent. It names the adapter of the orchestrator and of each sub session.
- `pause` is null, or the reason why the whole run waits: `{"reason": "reviewer_quota", "slice": "order-export", "pr": 12, "since": "<time>", "detail": "<the reset time, or the two values that differ, or null>"}`.
- `hammer` is true only with `--hammer`. A Resume writes it again from its own flags.
- `no_merge` is true while the run merges no pull request. A new run writes true only with `--no-merge`. A Resume without `--merge` and without `--no-merge` keeps the value. `--merge` writes false, and `--no-merge` writes true. The [merge gate](deploy.md#merge-gate) reads it, and says what a run with true does.
- `no_deploy` is true while the run starts no deploy by command. A new run writes true only with `--no-deploy`. A Resume without `--deploy` and without `--no-deploy` keeps the value. `--deploy` writes false, and `--no-deploy` writes true. [Deploy by command](deploy.md#deploy-by-command) reads it, and says what a run with true does.
- `merge_lock_wait` is null until a wait first sees a holder. It keeps the last observed holder's `oid`, `run_id`, `slice`, `pr` and `acquired_at`, and `stale_notice`, which is true after a notice that the holder ended or stalled. `oid` is the Git object id of that acquisition. [Waiting for the merge lock](SKILL.md#waiting-for-the-merge-lock) writes the record and keeps it for the final report.
- `config` is the config with each default filled. Each step and each script reads the config from here, so no script reads YAML.
- `models` has the three roles. Each has `agent`, `model` and `effort`. `sub_session` and `reviewer` also have `confirmed`. Preflight writes the requested values. For `orchestrator`, take the three values of the `self` result. Its `session_id` goes to `orchestrator`. The probes write the reported values and set `confirmed: true`. A model flag of a later call sets `confirmed: false` for its role.
- `order` is the build order. `requested` keeps the order of the user. Both hold slice ids.
- `answers` has one item for each open question of each requested slice. `source` is `user`, `proposal`, `deferred`, or `pending` in a dry run.
- Each SHA has 40 characters. `gh pr merge --match-head-commit` rejects a short SHA.

Each slice of `slices` is keyed by its id, a slug of lowercase ASCII with hyphens:

- `spec` is the path of the spec copy in the run directory. `source` comes from the spec. A [run for one pull request](merge-pr.md) has one entry in `slices`. Its `spec` and `session_id` are null, `source` is `pull-request`, and `prs` has one entry.
- `parked_from` is the status before a park. A restart gives the slice this status when the park reasons name no other.
- `owner` is `orchestrator` or `sub_session`, the side that owes the next action. It is null for a slice that is `waiting`, `parked` or `merged`.
- `next` is the one action that the orchestrator does next for the slice, with its step and point. Write it as a full sentence, because a compaction can leave it as the only record.
- `turn` is the number of the last turn of the sub session. `out_prefix` is the out prefix of the last turn or review, relative to the run directory, for example `slice-order-export/turn-3`. `out_started` is the time in epoch seconds of the ledger write that named the out prefix. Write all three, and `next` with the out prefix, before the adapter starts, so each stop point has the files of the turn. `stall_notice` is the out prefix that got the stall notice, or null.
- `report_seen` is the `REPORT` number of the last report that the orchestrator handled. `no_report_turns` counts the turns in a row that ended without a new report. Each new report sets it to 0.
- `wanted_changes` has each change to `protected_paths` that a report asks for. The final report gives them to the user.
- `gates_passed` has the name of each approved gate. `plan_rounds` counts the rounds of changes on the current gate. Set it to 0 after each approval.
- `pr_branches` has the branch of each pull request of the approved plan, in order. Its length is the number of pull requests. `branch` is the branch of the current pull request. [Step 3](SKILL.md#3-read-the-report) writes it, and adds the entry of `prs`, when it accepts a `pr_open` report.
- In `prs`, `round` counts the reviews that gave a verdict, and never goes down. `cap_base` is the `round` at the last restart after `review_cap`, else 0. The cap of `review.max_rounds` counts the rounds after `cap_base`. `try` counts the review runs of the current round, and [review.md](review.md) sets it to 0 with each new round. `reviewed_sha` is the head of the last review. `approved_sha` is the head approved for merge. It is null when no head is approved. `base_sha` is the merge base of the approved head before rebase. It is null when no rebase is open. `follow_ups` counts the follow-up findings that the run records. `replies` counts the replies of **Real use** of [review.md](review.md). `sent_back` counts the `HEAD` and `CHECKS` messages. `failed_reviews` counts the failed review runs in a row. `closed` is true after someone closed the pull request without a merge. `merged` is true after the merge, and `merge_sha` is the commit on the base branch.
- In `prs`, `rebase` records a [standalone rebase](merge-pr.md#rebase) before push. It has the new `head`, the base `tip` used for the rebase, the `source_repo` as `<owner>/<name>`, and the full `source_ref` under `refs/heads/`. Its `published` is true once GitHub confirms the candidate on that source. The `rebase` field is null or absent when there is no recorded candidate.
- In a standalone `prs` entry, `check_wait` is null or has `head` and `deadline`. `head` is a rebase candidate that expects GitHub checks. `deadline` is null before publish. Once GitHub shows the candidate, the deadline is the Unix time when the wait for registration ends. Keep the record when the candidate is approved.
- In a standalone `prs` entry, `local_ci` is null or has `head`, `attempt` and `started`. It is the last local CI launch. `attempt` goes up before each launch. `started` is the Unix time that names the launch before it starts. [Local CI](merge-pr.md#local-ci) gives the out prefix and reads the process outcome. The last launch stays in the ledger after its result is read. A ledger from an earlier release can omit both fields.

## Status values

| Status | The slice is in this state when |
|---|---|
| `queued` | Each slice that it needs is on the base branch, and its sub session has not started |
| `waiting` | A slice that it needs is not on the base branch. `reason` names it |
| `planning` | The sub session works on a gate |
| `building` | Each gate that applies is approved, and no pull request is in review |
| `reviewing` | A pull request is in the review loop or in the merge of [deploy.md](deploy.md) |
| `merged` | Each pull request of the plan is on the base branch |
| `parked` | The run stopped work on the slice. `reason` starts with a park reason |

A slice is in flight while it has the status `planning`, `building` or `reviewing`. The [parallel cap](SKILL.md#2-start-a-slice) counts these slices.

## Pause reasons

A `pause` stops the whole run. The user owes the fix, and the slice of the pause keeps `owner: orchestrator` with the step that failed in `next`.

| Reason | Cause | `next` of the slice |
|---|---|---|
| `agent_quota` | A turn of the sub session ended with a non-zero exit and `limit: true` | The turn again: `CONTINUE` |
| `reviewer_quota` | The output of the reviewer shows a usage limit or a rate limit | Review point 1 |
| `review_failed` | Two review runs in a row failed for another cause, the preparation of point 2 gave the exit 93, 94 or 95, or the reviewer loaded only a part of `rules.file` | Review point 1 |
| `reviewer_mismatch` | A review ran with another model or another effort than `models.reviewer` | Review point 1 |
| `session_model_mismatch` | A turn ran with another model or another effort than `models.sub_session` | The probe of the sub session again, then the turn |
| `deploy_failed` | The **Deploy** point of the [merge gate](deploy.md#merge-gate) found a failed deploy or a production commit behind the base tip with hammer off. Or [CI rerun](deploy.md#ci-rerun) or [Deploy by command](deploy.md#deploy-by-command) found a newer merge on the base and production still lacks the older merge | The merge gate or `After the merge`, as recorded in `next`. The user fixes the deploy |
| `production_unreadable` | A read of `deploy.version_command` failed, gave no SHA of 40 characters, or gave a commit that is not on the base. `detail` has the command and its output, or the SHA | The merge gate or the recorded step after the merge |
| `github_unreadable` | A read of GitHub or a fetch of the base failed in [deploy.md](deploy.md), or a read of the [CI status](deploy.md#ci-status) failed at point 1 of [review.md](review.md) | The merge gate, the recorded step after the merge, or review point 1 |
| `merge_lock_error` | A [merge lock](deploy.md#merge-lock) read or write failed | The recorded lock step. `detail` gives the error |

## Park reasons

A parked slice starts again when the user names it in the arguments or answers its question. The last column says what the restart does. A restart to the status `planning`, `building` or `reviewing` waits for the [parallel cap](SKILL.md#2-start-a-slice). A parked entry for a [run for one pull request](merge-pr.md) uses the continuation in that file.

| Reason | Cause | The restart |
|---|---|---|
| `needs_user` | The sub session reported `blocked`, and only the user can remove the blocker. Or a pull request got 3 `HEAD` or `CHECKS` messages. Or step 2 could not create the branch, because another run has it. Or a rebase dropped a commit of the approved head. Or the guard of migrations found no production commit. Or `check sub` failed in the worktree. Or the runner `desktop` needs a session on a turn that is not a user turn, with the reason "no desktop session". Or the merge gate found a merge queue, auto-merge, another base, or a merge that it could not confirm | A slice with `session_id` null never started, so run step 2 again from point 2. For the reason "no desktop session", the start step of [desktop.md](adapters/desktop.md) restarts the slice on the next user turn. For each other slice, write the answer of the user to `answers` and send it. Set `sent_back` to 0. The status is `parked_from` |
| `no_report` | `no_report_turns` reached 2, by **No report** of [Turns](SKILL.md#turns) | Set `no_report_turns` to 0 and send `CONTINUE` |
| `plan_rounds` | The third round of changes on one gate still failed | Set `plan_rounds` to 0 and send the answer of the user with the failed checks |
| `review_cap` | Round `review.max_rounds` after `cap_base` did not approve the pull request | Set `cap_base` to `round` and `sent_back` to 0, and go to review point 1. `round` and `try` keep their values, so no out prefix is used again |
| `deploy_behind` | Hammer is on, production is not current, and the pull request has a file that the guard of [deploy.md](deploy.md) holds back | No name is necessary. The slice runs the merge gate when production is current |
| `user_item` | The reviewer approved the head, and the pull request has an item of `merge.user_items` | No name is necessary. The user merges the pull request, and Resume, point 5, runs [After the merge](deploy.md#after-the-merge) |
| `merge_off` | `no_merge` is true, the reviewer approved the head, and the pull request has no item of `merge.user_items` | No name is necessary. The user merges the pull request, and Resume, point 5, runs [After the merge](deploy.md#after-the-merge). Or a Resume with `--merge` writes `no_merge: false`. Then Resume, point 5, gives the slice the status `reviewing`, and point 10 runs the merge gate from its start |
| `disputed_finding` | The reviewer gave a finding again after the orchestrator found it false | Send the decision of the user to the sub session. The next `pr_open` report starts a round |
| `pr_closed` | Someone closed the pull request without a merge | Set the status `building` and send `CONTINUE`. The sub session opens a new pull request from its branch |
