# Ledger

The ledger of [ship-features](SKILL.md) is `run.json` in the run directory. [run.schema.json](schemas/run.schema.json) is its schema. A dry run writes the same schema to `dry-run.json`. The orchestrator of the run is its only writer. It writes the whole file to `run.json.tmp` after each change of state and renames it to `run.json`.

## State directory

```
<state_dir>/
├── specs/                          specs from to-slice
└── runs/<run id>/
    ├── run.json                    the ledger
    ├── notice.txt                  the text of the last notice
    ├── action-<name>-<id>.pid      the pid and start of launch <id>
    ├── probe-<k>-*                 the files of probe attempt k
    └── slice-<id>/
        ├── spec.md
        ├── brief.md
        ├── turn-<k>.*              the files of turn k of the sub session
        └── review-pr<n>-r<k>-t<t>.* the files of try t of review round k
```

[tests/fixtures/run.json](../../tests/fixtures/run.json) is a full ledger. CI checks it against the schema.

## Runs at the same time

Runs share no local state. Runs of one clone share the base branch on GitHub, the pull requests, the workflow runs and the git object store. Each run reads the ledgers of other runs only to reject a slice or a branch that another open run has. Each check that guards a merge or a deploy reads GitHub right before the action ([deploy.md](deploy.md)). No run keeps a copy of the state of another run.

## Fields

- `ended_at` is null while the run works. The orchestrator writes the time with the final report, after the end of each turn ([End of a run](SKILL.md#7-continue-or-stop)). Resume sets it to null again.
- `orchestrator` has `agent`, `session_id` and `updated_at`. `session_id` is the session id that `self` of the main adapter printed. `updated_at` is the time of the last ledger write. A session with another id that reads the ledger leaves it alone, unless the call has `--run <id>`. A null id matches no session.
- `probe` counts the probe attempts of the run. [Probes](SKILL.md#probes) adds 1 and writes the ledger before it creates the probe worktree. `probe_path` is null, or the canonical path of the probe worktree that exists now. `probe_head` is null, or the commit that the probe worktree should have as its `HEAD`: the base SHA of the add, then the probe commit. Probes writes both right after `git worktree add` passes, and `probe_head` again after the commit. At the end of the probe, passed or failed, the same process removes the worktree only when Git lists `probe_path` as detached with `HEAD` equal to `probe_head`, and the file `ship-features-probe` in the Git directory of that worktree has the line `<run id>.probe-<k>`. Else it names the path in its report. Then it sets both to null. A probe has no branch. Resume continues no probe attempt and removes no worktree. It names a `probe_path` that is not null in its report, for the user to check and remove, and sets `probe_path` and `probe_head` to null. `probe_launch` is null, or `{"out_prefix", "out_started"}` of the probe launch that runs now. The two launches of a probe run one after the other, so one record is enough. The end of its out prefix, `-review` or `-sub`, names the stage of the attempt.
- `action` counts the launches of [deploy.md](deploy.md#actions-on-github). Each launch adds 1 and uses the new value as its action number. Preflight writes 0.
- `failures` has one record for each failed deploy of a merge of this run, only with `--hammer`. [deploy.md](deploy.md#with---hammer) writes it.
- `agent` is the main agent. It names the adapter of the orchestrator and of each sub session.
- `pause` is null, or the reason why the whole run waits: `{"reason": "reviewer_quota", "slice": "order-export", "pr": 12, "since": "<time>", "detail": "<the reset time, or the two values that differ, or null>"}`.
- `hammer` is true only with `--hammer`. A Resume writes it again from its own flags. The ledger has no merge mode, because each run merges.
- `config` is the config with each default filled. Each step and each script reads the config from here, so no script reads YAML.
- `models` has the three roles. Each has only `agent`, `model`, `effort` and `confirmed`. Preflight writes the requested values. For `orchestrator`, take these three values of the `self` result and `confirmed: false`. Its `session_id` goes to `orchestrator`. The probes write the reported values and set `confirmed: true`. A model flag of a later call sets `confirmed: false` for its role.
- `order` is the build order. `requested` keeps the order of the user. Both hold slice ids.
- `answers` has one item for each open question of each requested slice. `source` is `user`, `proposal`, `deferred`, or `pending` in a dry run.
- Each SHA has 40 characters. `gh pr merge --match-head-commit` rejects a short SHA.

Each slice of `slices` is keyed by its id, a slug of lowercase ASCII with hyphens:

- `spec` is the path of the spec copy in the run directory. `source` comes from the spec.
- `parked_from` is the status before a park. A restart gives the slice this status when the park reasons name no other.
- `owner` is `orchestrator` or `sub_session`, the side that owes the next action. It is null for a slice that is `waiting`, `parked` or `merged`.
- `next` is the one action that the orchestrator does next for the slice, with its step and point. Write it as a full sentence, because a compaction can leave it as the only record.
- `turn` is the number of the last turn of the sub session. `out_prefix` is the out prefix of the last turn or review, relative to the run directory, for example `slice-order-export/turn-3`. `out_started` is the time in epoch seconds of the ledger write that named the out prefix. Write all three, and `next` with the out prefix, before the adapter starts, so each stop point has the files of the turn. `stall_notice` is the out prefix that got the stall notice, or null.
- `report_seen` is the `REPORT` number of the last report that the orchestrator handled. `no_report_turns` counts the turns in a row that ended without a new report. Each new report sets it to 0.
- `wanted_changes` has each change to `protected_paths` that a report asks for. The final report gives them to the user.
- `gates_passed` has the name of each approved gate. `plan_rounds` counts the rounds of changes on the current gate. Set it to 0 after each approval.
- `pr_count` is the number of pull requests in the approved plan. `pr_branches` has the branch of each one in order. `branch` is the branch of the current pull request. [Step 3](SKILL.md#3-read-the-report) writes it, and adds the entry of `prs`, when it accepts a `pr_open` report.
- In `prs`, `round` counts the reviews that gave a verdict, and never goes down. `cap_base` is the `round` at the last restart after `review_cap`, else 0. The cap of `review.max_rounds` counts the rounds after `cap_base`. `try` counts the review runs of the current round, and [review.md](review.md) sets it to 0 with each new round. `reviewed_sha` is the head of the last review. `approved_sha` is the head that the reviewer approved, and null when the last review did not approve its head. `base_sha` is the merge base before a `REBASE` message, and null when no rebase is open. `follow_ups` counts the findings in the pull request body. `sent_back` counts the `HEAD` and `CHECKS` messages. `failed_reviews` counts the failed review runs in a row. `closed` is true after someone closed the pull request without a merge. `merged` is true after the merge, and `merge_sha` is the commit on the base branch.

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

A slice is in flight while it has the status `planning`, `building` or `reviewing`. Step 2 starts a `queued` slice only while fewer than `limits.parallel` slices of the ledger are in flight. The count is of this ledger only.

## Owner

A stop can come at each point of a turn, for example when an agent has no credit left. This table says who owes the next action at each stop point, and what Resume does.

| Status | The stop comes when | `owner` | Resume does |
|---|---|---|---|
| `queued`, `planning`, `building`, `reviewing` | A launch is written to the ledger, and the turn, the review or the message can have started | `orchestrator`, with the out prefix in `next` | Resume, point 3. `wait.sh` on `out_prefix` says whether the launch ran |
| `planning`, `building`, `reviewing` | A turn runs, or a message to the sub session went out | `sub_session` | Resume, point 3. The result of `wait.sh` gives the action |
| `planning` | A `plan_ready` or `blocked` report is read, and no reply went out | `orchestrator` | The step of `next`: step 4, or step 3, point 3 |
| `reviewing` | A `pr_open` report is read, and the ledger has no verdict for the head | `orchestrator` | Resume, point 3, on the review of `out_prefix`, then "Resume of a review" of [review.md](review.md) |
| `reviewing` | The ledger has the verdict of the head, and the comment or the review message did not go out | `orchestrator` | Review point 7 |
| `reviewing`, `building` | `next` names an action `issued <id> "<name>"` or `checking <id> "<name>"` | `orchestrator` | Resume, point 2. Its outcome goes to point 5 or point 10 |
| `reviewing` | `approved_sha` equals the head | `orchestrator` | Resume, point 10. The merge gate runs again from point 1. No second review of this head starts |
| `reviewing` | `next` is "send REBASE" | `orchestrator` | Resume, point 3, on the out prefix of `next`. `not_started` goes through the merge gate from point 1, which sends a new `REBASE` only when the tip still moved |
| `building`, `reviewing` | A pull request is merged, and the result of its runs or the `NEXT` message is open | `orchestrator` | Resume, point 5, then the action of `next` |
| `parked` | The user owes a decision | null | Park reasons |
| `waiting` | Nobody owes an action | null | Resume, point 8 |

A `pause` stops the whole run. The user owes the fix, and the slice of the pause keeps `owner: orchestrator` with the step that failed in `next`.

## Pause reasons

| Reason | Cause | `next` of the slice |
|---|---|---|
| `agent_quota` | A turn of the sub session ended with a non-zero exit and `limit: true` | The turn again: `CONTINUE` |
| `reviewer_quota` | The output of the reviewer shows a usage limit or a rate limit | Review point 1 |
| `review_failed` | Two review runs in a row failed for another cause, the preparation of point 2 gave the same exit 2 times in a row, or the reviewer loaded only a part of `rules.file` | Review point 1 |
| `reviewer_mismatch` | A review ran with another model or another effort than `models.reviewer` | Review point 1 |
| `session_model_mismatch` | A turn ran with another model or another effort than `models.sub_session` | The probe of the sub session again, then the turn |
| `deploy_failed` | Merge point 5 of [deploy.md](deploy.md) found that the newest deploy run of the base failed, and the run has no `--hammer` | Merge gate point 1. The user fixes the deploy or calls the run again with `--hammer` |
| `github_unreadable` | A GitHub read of the deploy check or the merge gate of [deploy.md](deploy.md) failed or gave nothing, or merge point 6 could not fetch the tip of the base | Merge gate point 1 |

## Park reasons

A parked slice starts again when the user names it in the arguments or answers its question. The last column says what the restart does. A restart to the status `planning`, `building` or `reviewing` waits for a free place under `limits.parallel` ([step 7](SKILL.md#7-continue-or-stop)).

| Reason | Cause | The restart |
|---|---|---|
| `needs_user` | The sub session reported `blocked`, and only the user can remove the blocker. Or a pull request got 3 `HEAD` or `CHECKS` messages. Or step 2 could not create the branch, because another run has it. Or a rebase dropped a commit of the approved head. Or the guard of migrations found no production commit. Or `check sub` failed in the worktree. Or the merge gate found a merge queue, auto-merge, another base, or a merge that it could not confirm | A slice with `session_id` null never started, so run step 2 again from point 2. For each other slice, write the answer of the user to `answers` and send it. Set `sent_back` to 0. The status is `parked_from` |
| `no_report` | Two turns in a row ended without a new report, or a turn ended `dead` after its `CONTINUE` message | Send `CONTINUE` |
| `plan_rounds` | The third round of changes on one gate still failed | Set `plan_rounds` to 0 and send the answer of the user with the failed checks |
| `review_cap` | Round `review.max_rounds` after `cap_base` did not approve the pull request | Set `cap_base` to `round` and `sent_back` to 0, and go to review point 1. `round` and `try` keep their values, so no out prefix is used again |
| `deploy_behind` | The run has `--hammer`, production is not current, and the pull request has a file that the guard of [deploy.md](deploy.md) holds back | No name is necessary. The slice goes through the merge gate from point 1 when production is current |
| `user_item` | The reviewer approved the head, and the pull request has an item of `merge.user_items` | The user merges the pull request, and Resume, point 5, reads the merge |
| `disputed_finding` | The reviewer gave a finding again after the orchestrator found it false | Send the decision of the user to the sub session. The next `pr_open` report starts a round |
| `pr_closed` | Someone closed the pull request without a merge | Set the status `building` and send `CONTINUE`. The sub session opens a new pull request from its branch |
