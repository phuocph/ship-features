# Ledger

The ledger of [ship-features](SKILL.md) is `run.json` in the run directory. [run.schema.json](schemas/run.schema.json) is its schema. A dry run writes the same schema to `dry-run.json`. The orchestrator of the run is its only writer, and it writes the whole file after each change of state.

## State directory

```
<state_dir>/
├── specs/                      specs from to-slice
├── runs/<run id>/
│   ├── run.json                the ledger
│   ├── probe/                  the files of the preflight probes
│   ├── slice-<id>/
│   │   ├── spec.md
│   │   ├── brief.md
│   │   ├── turn-<k>.*          the files of each sub session turn
│   │   └── review-pr<n>-r<k>.* the files of each review
│   └── watchdog.log
├── locks/merge                 the merge lock, a file with the owner JSON
├── slots/<n>                   one file with the owner JSON for each taken slot
└── deploy.json                 the deploy record of the clone
```

`lock.sh` and `slot.sh` write the owner JSON with the run id to a temporary file, then take the lock or the slot with `ln <temporary file> <path>`. `link(2)` fails when the path exists, so two runs cannot take one lock or one slot, and each lock and each slot has its owner from the moment it exists. An external `mkdir` is no lock: `mkdir` of uutils coreutils, the default of Ubuntu since 25.10, exits 0 in both of two parallel calls. See [docs/spikes.md](../../docs/spikes.md).

## Example

```json
{
  "version": 2,
  "run_id": "20261206-0930-a3f1",
  "started_at": "2026-12-06T09:30:00Z",
  "ended_at": null,
  "orchestrator_session": "6f1c2d3e-0000-4000-8000-000000000001",
  "agent": "claude",
  "dry_run": false,
  "pause": null,
  "watchdog_pid": 48213,
  "merge": false,
  "hammer": false,
  "config": { "base": { "remote": "origin", "branch": "main" }, "...": "each key of config.md, with its default filled" },
  "models": {
    "orchestrator": { "agent": "claude", "model": "claude-opus-5-5", "effort": "high", "confirmed": false },
    "sub_session": { "agent": "claude", "model": "claude-sonnet-5-5", "effort": "medium", "confirmed": true },
    "reviewer": { "agent": "codex", "model": "gpt-6.2-sol", "effort": "high", "confirmed": true }
  },
  "requested": ["order-export", "order-filters"],
  "order": ["order-export", "order-filters"],
  "answers": [
    { "slice": "order-export", "question": "Which time zone do the dates use?", "answer": "The time zone of the store.", "source": "proposal" }
  ],
  "slices": {
    "order-export": {
      "title": "Export orders as CSV",
      "spec": "slice-order-export/spec.md",
      "source": "context",
      "needs": [],
      "status": "reviewing",
      "reason": null,
      "parked_from": null,
      "owner": "orchestrator",
      "next": "Review point 3: read the files of review-pr12-r2 when its .exit exists.",
      "session_id": "0b7e2c1a-0000-4000-8000-000000000002",
      "branch": "feature/order-export",
      "worktree": "/work/shop.worktrees/20261206-0930-a3f1-order-export",
      "brief": "slice-order-export/brief.md",
      "slot": 1,
      "turn": 3,
      "out_prefix": "slice-order-export/review-pr12-r2",
      "report_seen": 3,
      "wanted_changes": [],
      "gates_passed": ["plan"],
      "plan_approved": true,
      "plan_rounds": 0,
      "pr_count": 1,
      "pr_branches": ["feature/order-export"],
      "prs": [
        {
          "number": 12, "url": "https://github.com/example/shop/pull/12", "branch": "feature/order-export",
          "base_sha": null, "round": 1, "reviewed_sha": "2222222222222222222222222222222222222222",
          "verdict": "incorrect", "approved_sha": null, "follow_ups": 0, "sent_back": 0, "failed_reviews": 0,
          "closed": false, "merged": false, "merge_sha": null
        }
      ]
    }
  }
}
```

## Fields

- `ended_at` is null while the run works. The orchestrator writes the time with the final report, and Resume sets it to null again. The watchdog exits when it has a value. `slot.sh sweep` and `lock.sh status` treat a run with `ended_at` as gone.
- `orchestrator_session` is the session id that `self` of the main adapter printed. A session with another id that reads the ledger leaves it alone, unless the call has `--run <id>`.
- `agent` is the main agent. It names the adapter of the orchestrator and of each sub session.
- `pause` is null, or the reason why the whole run waits: `{"reason": "reviewer_quota", "slice": "order-export", "pr": 12, "since": "<time>", "detail": "<the reset time, or the two values that differ, or null>"}`.
- `watchdog_pid` is null before step 2 and in a dry run.
- `merge` is `merge.enabled` of the config until `--merge` or `--no-merge` changes it. `hammer` is true only with `--hammer`.
- `config` is the config with each default filled. Each step and each script reads the config from here, so no script reads YAML.
- `models` has the three roles. Each has `agent`, `model`, `effort` and `confirmed`. Preflight writes the requested values. The probes write the reported values and set `confirmed: true`. A model flag of a later call sets `confirmed: false` for its role.
- `order` is the build order. `requested` keeps the order of the user. Both hold slice ids.
- `answers` has one item for each open question of each requested slice. `source` is `user`, `proposal`, `deferred`, or `pending` in a dry run.
- Each SHA has 40 characters. `gh pr merge --match-head-commit` rejects a short SHA.

Each slice of `slices` is keyed by its id, a slug of lowercase ASCII with hyphens:

- `spec` is the path of the spec copy in the run directory. `source` comes from the spec.
- `parked_from` is the status before a park. A restart gives the slice this status when the park reasons name no other.
- `owner` is `orchestrator` or `sub_session`, the side that owes the next action. It is null for a slice that is `waiting`, `parked`, `approved` or `merged`.
- `next` is the one action that the orchestrator does next for the slice, with its step and point. Write it as a full sentence, because a compaction can leave it as the only record.
- `slot` is the number of the slot that the slice holds, or null.
- `turn` is the number of the last turn of the sub session. `out_prefix` is the out prefix of the last turn or review, relative to the run directory.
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

A slice holds a slot from step 2 until it gets the status `approved`, `merged` or `parked`.

## Owner

A stop can come at each point of a turn, for example when an agent has no credit left. This table says who owes the next action at each stop point, and what Resume does.

| Status | The stop comes when | `owner` | Resume does |
|---|---|---|---|
| `queued` | The start of the sub session has not ended | `orchestrator` | Step 2. A worktree that exists is used again. A `.pid` with a live process is a turn that runs |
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
