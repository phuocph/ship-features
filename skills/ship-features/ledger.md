# Ledger

The ledger of [ship-features](SKILL.md) is `run.json` in the run directory. [run.schema.json](schemas/run.schema.json) is its schema. A dry run writes the same schema to `dry-run.json`. The session of the lease is its only writer. It writes the whole file after each change of state, with `run.sh write` of [Coordination](#coordination).

## State directory

```
<state_dir>/
├── specs/                      specs from to-slice
└── runs/<run id>/
    ├── run.json                the ledger
    ├── probe/                  the files of the preflight probes
    ├── slice-<id>/
    │   ├── spec.md
    │   ├── brief.md
    │   ├── turn-<k>.*          the files of each sub session turn
    │   └── review-pr<n>-r<k>-t<try>.* the files of each review
    └── watchdog.log
```

[tests/fixtures/run.json](../../tests/fixtures/run.json) is a full ledger. CI checks it against the schema.

## Coordination

All runs of one clone share one store for coordination. It is the set of git refs under `refs/ship-features/` in the common git directory, `git rev-parse --git-common-dir`. Each linked worktree and each `state_dir` of the clone sees the same refs, and no flag and no config key moves them. Each ref points to a blob with the owner JSON.

| Ref | Script that takes it | Script that removes it |
|---|---|---|
| `runs/<run id>`, the lease of the run | `run.sh claim` | none. `run.sh takeover` moves it to a new session |
| `writing/<run id>`, a ledger write in progress | `run.sh write` | `run.sh write` |
| `locks/<name>`, a lock such as `merge` | `lock.sh acquire` | `lock.sh release`, `lock.sh break` |
| `slots/<n>`, one slot of `limits.slots` | `slot.sh acquire` | `slot.sh release`, `slot.sh sweep` |
| `probes/<run id>`, the probe worktree | `probe-worktree.sh create` | `probe-worktree.sh remove` |
| `sessions/<session id>`, the turn of a session | `send` of an adapter | the end of that turn |

The deploy record is `<git common dir>/ship-features/deploy.json`. [deploy.md](deploy.md) has its writer rule.

These rules hold for each ref:

1. **One change, one transaction.** Each change is one `git update-ref --stdin` transaction that names the old value. A create needs a missing ref. A delete or an update needs the value that the caller read. Git applies each line or none. So two callers cannot both take a ref, and no caller removes a ref that changed after it read it.
2. **Fencing.** `lock.sh`, `slot.sh` and `run.sh write` take the session id and check the lease of the run in the same transaction. A session that is not the session of the lease gets exit 3 with `result: "fenced"`, and nothing changes. After exit 3, stop each action on the run in this turn. Another session took it over.
3. **Takeover.** `run.sh takeover` moves the lease only while no ledger write runs. It removes the `writing` ref of a dead writer first. After it, each later change by the old session fails with exit 3.
4. **The ledger.** Write the new ledger to a file in the run directory, then run `run.sh write <state_dir> <run id> <session id> <file>`. It renames the file to `run.json` while it holds the `writing` ref and the lease.
5. **Taken.** After exit 1 with `taken` of `lock.sh acquire`, keep the action in `next`, go on with other slices, and try again on a later turn. After exit 1 with `full` of `slot.sh acquire`, the slice waits for a slot. After exit 1 with `taken` of `run.sh claim`, make a new run id and claim again.
6. **Stale.** A lock is stale only when its owner JSON reads, and the run directory of the owner is missing or its ledger has `ended_at`. A slot is stale only when its owner JSON reads, it is older than 60 seconds, and the run directory of the owner is missing, or its ledger has `ended_at` or has the slice in another status than `planning`, `building` or `reviewing`. An owner or a ledger that cannot be read is `unknown` and never stale. So is a run directory without `run.json`, which is a run in preflight. `lock.sh break` refuses it, and `slot.sh sweep` keeps it. Name it to the user.
7. **Storage.** Exit 70 with `result: "error"` is a failure of git or the disk, never a lock that another run holds. Stop and name the problem.
8. **A process dies.** A process that dies at any line leaves the old ref or the new ref, never a part of a change and never two holders. The lock or the slot of a dead run stays taken while its ledger is open. Resume with `--run <id>` takes the run over and releases it.

One case stays open. A takeover cannot stop a command that the old session already started, for example a `git push` or a `gh pr merge`. Each later step of the old session fails with exit 3. There are two smaller limits. A git process that dies inside a transaction leaves `<ref>.lock`, and each later change of that ref fails with exit 70 that names the file. A process with the pid and the start second of a dead process looks alive.

## Fields

- `ended_at` is null while the run works. The orchestrator writes the time with the final report, and Resume sets it to null again. The watchdog exits when it has a value. `slot.sh sweep` and `lock.sh status` treat a run with `ended_at` as gone.
- `orchestrator_session` is the session id that `self` of the main adapter printed. A session with another id that reads the ledger leaves it alone, unless the call has `--run <id>`.
- `agent` is the main agent. It names the adapter of the orchestrator and of each sub session.
- `pause` is null, or the reason why the whole run waits: `{"reason": "reviewer_quota", "slice": "order-export", "pr": 12, "since": "<time>", "detail": "<the reset time, or the two values that differ, or null>"}`.
- `watchdog_pid` is null before step 2 and in a dry run.
- `merge` is `merge.enabled` of the config until `--merge` or `--no-merge` changes it. `hammer` is true only with `--hammer`.
- `config` is the config with each default filled. Each step and each script reads the config from here, so no script reads YAML.
- `models` has the three roles. Each has only `agent`, `model`, `effort` and `confirmed`. Preflight writes the requested values. For `orchestrator`, take these three values of the `self` result and `confirmed: false`. Its `session_id` goes to `orchestrator_session`. The probes write the reported values and set `confirmed: true`. A model flag of a later call sets `confirmed: false` for its role.
- `order` is the build order. `requested` keeps the order of the user. Both hold slice ids.
- `answers` has one item for each open question of each requested slice. `source` is `user`, `proposal`, `deferred`, or `pending` in a dry run.
- Each SHA has 40 characters. `gh pr merge --match-head-commit` rejects a short SHA.

Each slice of `slices` is keyed by its id, a slug of lowercase ASCII with hyphens:

- `spec` is the path of the spec copy in the run directory. `source` comes from the spec.
- `parked_from` is the status before a park. A restart gives the slice this status when the park reasons name no other.
- `owner` is `orchestrator` or `sub_session`, the side that owes the next action. It is null for a slice that is `waiting`, `parked`, `approved` or `merged`.
- `next` is the one action that the orchestrator does next for the slice, with its step and point. Write it as a full sentence, because a compaction can leave it as the only record.
- `slot` is the number of the slot that the slice holds, or null.
- `turn` is the number of the last turn of the sub session. `out_prefix` is the out prefix of the last turn or review, relative to the run directory. Write both before the adapter starts, so each stop point has the files of the turn.
- `report_seen` is the `REPORT` number of the last report that the orchestrator handled. `no_report_turns` counts the turns in a row that ended without a new report.
- `wanted_changes` has each change to `protected_paths` that a report asks for. The final report gives them to the user.
- `gates_passed` has the name of each approved gate. `plan_rounds` counts the rounds of changes on the current gate. Set it to 0 after each approval.
- `pr_count` is the number of pull requests in the approved plan. `pr_branches` has the branch of each one in order.
- In `prs`, `round` counts the reviews that gave a verdict. `reviewed_sha` is the head of the last review. `approved_sha` is the head that the reviewer approved, and null when the last review did not approve its head. `base_sha` is the merge base before a `REBASE` message. `follow_ups` counts the findings in the pull request body. `sent_back` counts the `HEAD` and `CHECKS` messages. `failed_reviews` counts the failed review runs in a row. `closed` is true after someone closed the pull request without a merge. `merged` is true after the merge, and `merge_sha` is the commit on the base branch.

## Status values

| Status | The slice is in this state when |
|---|---|
| `queued` | Each slice that it needs is on the base branch, and its sub session has not started |
| `waiting` | A slice that it needs is not on the base branch. `reason` names it |
| `planning` | The sub session works on a gate |
| `building` | Each gate that applies is approved, and no pull request is in review |
| `reviewing` | A pull request is in the review loop or in the merge of [deploy.md](deploy.md) |
| `approved` | The run has merge off, and the head of each open pull request equals its `approved_sha`. The user merges |
| `merged` | Each pull request of the plan is on the base branch |
| `parked` | The run stopped work on the slice. `reason` starts with a park reason |

A slice holds a slot from step 2 until it gets the status `approved`, `merged` or `parked`. Release the slot with `slot.sh release` in the turn of that change, before the next action of the run. Before a slice without a slot gets `planning`, `building` or `reviewing` again, take a slot with `slot.sh acquire`. This holds after a merge with a later pull request, after a park, and at the end of a pause. On `full`, write `slot: null` and the action in `next`, and try again at the start of each later turn.

## Owner

A stop can come at each point of a turn, for example when an agent has no credit left. This table says who owes the next action at each stop point, and what Resume does.

| Status | The stop comes when | `owner` | Resume does |
|---|---|---|---|
| `queued` | The start of the sub session has not ended | `orchestrator` | Step 2, point 1. The files of `out_prefix` say whether the start ran |
| `planning`, `building`, `reviewing` | A turn runs, or a message to the sub session went out | `sub_session` | Resume, point 8: a live `.pid` waits, an `.exit` goes to step 3, each other case gets `CONTINUE` |
| `planning` | A `plan_ready` or `blocked` report is read, and no reply went out | `orchestrator` | The step of `next`: step 4, or step 3, point 3 |
| `reviewing` | A `pr_open` report is read, and the ledger has no verdict for the head | `orchestrator` | "Resume of a review" of [review.md](review.md) |
| `reviewing` | The ledger has the verdict of the head, and the comment or the review message did not go out | `orchestrator` | Review point 7 |
| `reviewing` | `approved_sha` equals the head, and the run has merge on | `orchestrator` | Step 6. No second review of this head starts |
| `building`, `reviewing` | A pull request is merged, and the result of its runs or the `NEXT` message is open | `orchestrator` | Resume, point 3, then the action of `next` |
| `approved` | The user owes the merge | null | Resume, point 2, after the user merges |
| `parked` | The user owes a decision | null | Park reasons |
| `waiting` | Nobody owes an action | null | Resume, point 5 |

A `pause` stops the whole run. The user owes the fix, and the slice of the pause keeps `owner: orchestrator` with the step that failed in `next`.

## Pause reasons

| Reason | Cause | `next` of the slice |
|---|---|---|
| `agent_quota` | A turn of the sub session ended with a non-zero exit and `limit: true` | The turn again: `CONTINUE` |
| `reviewer_quota` | The output of the reviewer shows a usage limit or a rate limit | Review point 1 |
| `review_failed` | Two review runs in a row failed for another cause, the preparation of point 2 gave the same exit 2 times in a row, or the reviewer loaded only a part of `rules.file` | Review point 1 |
| `reviewer_mismatch` | A review ran with another model or another effort than `models.reviewer` | Review point 1 |
| `session_model_mismatch` | A turn ran with another model or another effort than `models.sub_session` | The probe of the sub session again, then the turn |

## Park reasons

A parked slice starts again when the user names it in the arguments or answers its question. The last column says what the restart does.

| Reason | Cause | The restart |
|---|---|---|
| `needs_user` | The sub session reported `blocked`, and only the user can remove the blocker. Or a pull request got 3 `HEAD` or `CHECKS` messages | Write the answer of the user to `answers` and send it. Set `sent_back` to 0. The status is `parked_from` |
| `no_report` | Two turns in a row ended without a new report | Send `CONTINUE` |
| `plan_rounds` | The third round of changes on one gate still failed | Set `plan_rounds` to 0 and send the answer of the user with the failed checks |
| `review_cap` | Round `review.max_rounds` did not approve the pull request | Set `round` and `sent_back` to 0 and go to review point 1 |
| `deploy_behind` | The run has `--hammer`, production is behind the base branch, and the pull request has a file that the guard of [deploy.md](deploy.md) holds back | No name is necessary. The slice continues at merge point 1 when `behind` is false |
| `user_item` | The reviewer approved the head, and the pull request has an item of `merge.user_items` | The user merges the pull request, and Resume, point 2, reads the merge |
| `disputed_finding` | The reviewer gave a finding again after the orchestrator found it false | Send the decision of the user to the sub session. The next `pr_open` report starts a round |
| `pr_closed` | Someone closed the pull request without a merge | Set the status `building` and send `CONTINUE`. The sub session opens a new pull request from its branch |
