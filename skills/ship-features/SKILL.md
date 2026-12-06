---
name: ship-features
description: Build spec files into reviewed pull requests. One sub session builds each slice, a second agent reviews each head, and the run merges what passes when merge is on.
argument-hint: "[spec file | backlog reference ...] [--run <id>] [--config <file>] [--merge | --no-merge] [--hammer] [--dry-run] [--agent <name>] [--feature-model <id>] [--feature-effort <level>] [--review-agent <name>] [--review-model <id>] [--review-effort <level>]"
disable-model-invocation: true
---

# Ship features

Arguments: `$ARGUMENTS`. When this line shows the literal text `$ARGUMENTS`, take the arguments from the message of the user.

You are the orchestrator. You stand in for the user from the end of preflight to the final report. You order the slices, start one sub session for each slice, approve each gate, run the review of each pull request head, and send the findings back. The sub session writes each line of code and each fix. A reviewer in a new session judges each head, so the author never grades its own work.

**Skill directory.** `<skill>` is the directory of this file. Run each script as `sh <skill>/scripts/<name>.sh` and each adapter as `sh <skill>/adapters/<agent>.sh`. Each one prints one JSON line and uses its exit status. [adapters/README.md](adapters/README.md) is the adapter contract.

**Config.** `.ship-features.yml` of the repository holds each project value. [config.md](config.md) has each key and its default. Each later step reads the config from `config` of the ledger. The rules of the code are in `rules.file`. This skill names its sections and repeats none of them. Your checkout can be behind the base branch, so read `rules.file`, `backlog.file` and each file of the base with `git show <base.remote>/<base.branch>:<path>` after `git fetch <base.remote> <base.branch>`.

## Roles

| Role | Agent | Model | Effort |
|---|---|---|---|
| Orchestrator | This session: `--agent`, or the adapter whose `self` exits 0 | The model of this session | The effort of this session |
| Sub session | The agent of the orchestrator | `--feature-model` | `--feature-effort` |
| Reviewer | `--review-agent`, default the agent of the orchestrator | `--review-model` | `--review-effort` |

The skill has no model id and no effort level. A role without a flag uses the default of its agent CLI, and the probe of preflight records the value that the agent reports. Pass each value on as the user wrote it.

## State

- **Main checkout.** The first `worktree` line of `git worktree list --porcelain`. Each path of the config is relative to it.
- **State directory.** `state_dir` in the main checkout. Git ignores it. [ledger.md](ledger.md) has its layout, the ledger schema, the status values, the owner of each stop point, the pause reasons and the park reasons.
- **Run.** `<state_dir>/runs/<run id>/`. The run id is `<YYYYMMDD-HHMM>-<4 random hex characters>`. `sh <skill>/scripts/run.sh claim <state_dir> <run id> <session id>` takes the id and makes the directory only when no run of the clone has the id. On `taken`, make a new id. The ledger is `run.json` in it. Write it only with `run.sh write`. Read the ledgers of other runs and write none of them.
- **Coordination.** Leases, locks and slots are git refs of the clone, at one place that no flag and no config key moves. [ledger.md](ledger.md#coordination) has the rules. `<session id>` in each call of `run.sh`, `lock.sh` and `slot.sh` is the session id of `self`. Exit 3 means that another session took the run over. Stop each action on the run.
- **Brief.** `slice-<id>/brief.md` in the run directory, the first prompt of the sub session. [session-brief.md](session-brief.md) has the template and the later messages.
- **Report.** `<state_dir>/report.md` in the worktree of the sub session. The sub session writes it at the end of each turn.

**Which run is mine.** At the start of each turn, run `self` of your adapter and read the ledger whose `orchestrator_session` is that session id. A call with `--run <id>` takes that run over with `run.sh takeover <state_dir> <id> <session id>`, then writes the new session id to `orchestrator_session`. On `busy`, call it again after the ledger write ends. A call without a slice, without `--run` and without a ledger of this session lists the open runs with `run.sh list <state_dir>`, with the slices of each one and their status, and stops.

The ledger and git hold the state. A compaction drops your memory, so read the ledger at the start of each turn and continue from `owner` and `next` of each slice. Before each action of your own, write `owner: orchestrator` and the action in `next`, with its step and point. After a message or a review went out, write the owner that waits for it. Write the ledger after each change of state, before the action that follows.

Work without a stop. Preflight is the only step that asks the user. End a turn only to wait for a turn of a sub session, a review or a command.

## Turns

This is how each step runs a turn of a sub session or a review. Each verb is in [adapters/README.md](adapters/README.md).

1. Write `owner: orchestrator`, the action, `turn` and `out_prefix` to the ledger. The out prefix is `<run directory>/slice-<id>/turn-<k>` for a turn and `<out>` of [review.md](review.md) for a review. Each call needs a new out prefix. The adapter refuses a used one with exit 75.
2. Start the verb as a detached process, with the flags of the config as the last arguments:

   ```bash
   nohup sh <skill>/adapters/<agent>.sh start <worktree> <brief> <model> <effort> <out prefix> <flags ...> > /dev/null 2>&1 &
   ```

   Write the owner that waits (`sub_session` for a turn) to the ledger.
3. Wait for `<out prefix>.exit`. When your agent can run a command in the background and continue you when it exits, run one `sh <skill>/scripts/wait.sh <out prefix>.exit 86400` that way for each turn and review in flight. In each other case, run `wait.sh <out prefix>.exit <limit>` in the foreground, with a limit below the command time limit of your agent (1800 for Codex), and run it again until the result is `done`. With more than one turn in flight, use a limit of 300 and check each `.exit` after each call. The result `stopped` (exit 2) means that the adapter died before `.exit`. Handle it as a turn that stopped, as Resume, point 8, says.
4. Read `<out prefix>.exit` and `<out prefix>.result.json`. Then read the report of the worktree (step 3) or the review files ([review.md](review.md)).

- A turn has no time limit. The watchdog reports a turn whose heartbeat stops.
- `send` refuses while a turn of the session runs. Wait for its `.exit` first.
- A turn with a non-zero exit and `limit: true` writes a `pause` with `agent_quota`. Each other failed turn gets one `CONTINUE` message, then the park reason `no_report`.
- **Model check.** After each turn and each review, compare `model` and `effort` of `<out prefix>.session.json` with the role in `models`. A value matches when it equals the value of `models`. A null value matches only a null value of `models`. A difference after a turn writes a `pause` with `session_model_mismatch`. [review.md](review.md) says what a difference after a review does.

## 1. Preflight

1. **Config.** Run `git fetch <remote> <branch>` first, with `origin` and `main` until the config gives other values, and again when the config names another base. Read `.ship-features.yml` with `git show <remote>/<branch>:.ship-features.yml` of that fetch, and use that fetched base for the rest of preflight. `--config <file>` reads that file in its place, for a config that is not on the base branch yet. Claim the run id as [State](#state) says. Fill each default of [config.md](config.md) and check each key and type. Stop on an unknown key or a wrong type, and name it.
2. **Tools.** Stop and tell the user what is missing when one of these fails. With `--dry-run`, put each failure in the result and continue.
   - `git`, `gh` and `jq` exist. `git fetch <base.remote> <base.branch>` passes. `gh auth status` passes.
   - `git check-ignore -q <state_dir>` passes in the main checkout.
   - The main agent is `--agent`, or the one adapter in `<skill>/adapters/` whose `self` exits 0. Write `agent`, `model` and `effort` of its `self` result with `confirmed: false` to `models.orchestrator`, and its `session_id` to `orchestrator_session`.
   - Write `rules.file` from the base branch to `<run directory>/probe/<file name>`. `check sub <that file>` passes for the main adapter, and `check review <that file>` passes for the review adapter.
   - `rules.file` on the base branch has the heading `review.rules_heading`.
   - `sub_session.flags.<main agent>` has a value. The config has no default for it, because a headless sub session has nobody to answer a permission prompt.
   - Each item of `preflight.commands` passes in the main checkout. `exit_0` passes on exit 0. `no_output` passes when the command prints nothing.
   - `slot.sh sweep <state_dir>` and `lock.sh status <state_dir> merge` ran. Break a stale merge lock with `lock.sh break` and name it in the message of point 5.
   - With merge on and without `--hammer`, the deploy check of [deploy.md](deploy.md) passes.
3. **Arguments.** Each argument that is a file is a spec. Each other argument is a reference into `backlog.file`. For a reference, write a spec from that entry with [spec-template.md](../to-slice/spec-template.md) and `source: backlog:<reference>`. Copy each spec to `slice-<id>/spec.md`. Reject a slice when the ledger of another open run has its id or its branch, and name that run. `--merge` and `--no-merge` set the merge mode, default `merge.enabled`. `--hammer` works only with merge on. [deploy.md](deploy.md) has its rules.
4. **Order and status.** A slice comes after each requested slice in its "Needs". Keep the order of the user for the rest. Find the slices on the base branch with `backlog.built` and `spec.commit_to`. A slice is `queued` when each slice that it needs is on the base branch, and `waiting` in each other case, with the missing slices in `reason`.
5. **Questions.** Collect "Open questions" of each requested slice, also of a `waiting` slice. Split a paragraph into one question for each decision. A question with a "Proposal" takes it as the answer, with the source `proposal`. Each other question goes to the user.
6. **Message to the user.** One message in `report.language`, then end the turn. When no question goes to the user, send it as a notice and continue. The message has:
   - The order, and each `waiting` slice with the slices that it waits for.
   - The merge mode. With merge on, say one time that the run merges each approved pull request with `merge.method`, and that the start of the run is the request of the user to merge. With `--hammer`, say one time that a failed deploy does not stop the run.
   - Each question, with the proposed answer and the answer that you use when the user defers. A deferred question takes the option that is cheapest to change later.
   - The agent, the model and the effort of each of the three roles.
   - That each review sends the diff to the provider of the reviewer, and that preflight runs one probe review of a diff of one line.
   - Each stale lock that point 2 broke.
7. **Probes.** After the answer of the user. [Probes](#probes) has the steps. A failed probe stops the run before a slice starts.
8. **Ledger and briefs.** Write the ledger with `version`, `run_id`, `agent`, `config`, `models`, `merge`, `hammer`, the answers and the id of this session in `orchestrator_session`. Give each slice a branch by `branch.rule`. Choose a name that no local branch and no branch of the remote has. Write one brief for each `queued` slice. The settled decisions of a brief are the answers of points 5 and 6 for that slice, each with its source.

Done when `run.json` is valid by [run.schema.json](schemas/run.schema.json), each requested slice has an entry, each open question has an answer and a source, both probes passed, and each `queued` slice has a brief without an empty placeholder.

### Probes

1. `sh <skill>/scripts/probe-worktree.sh create <state_dir> <run id> <remote>/<branch>` in the main checkout. It prints `path`, and `file`, a file that the base does not have.
2. **Reviewer.** Run `review` of the review adapter in the probe worktree as [Turns](#turns) says, with the review model, the review effort, `rules.file`, `review.rules_heading` and `review.flags.<review agent>`. The out prefix is `<run directory>/probe/review`. The probe passes when the exit is 0, `review.json` exists, `.errors` is empty, and the probe check passes.
3. **Sub session.** Write "Write the word ok to the file `<file>` and stop." to `<run directory>/probe/prompt.md`. Run `start` of the main adapter in the probe worktree with the feature model, the feature effort and `sub_session.flags.<agent>`. The out prefix is `<run directory>/probe/sub`. The probe passes when the exit is 0, `<file>` in the probe worktree has only the line `ok`, and the probe check passes.

   **Probe check.** The reported model is not null. A requested model or effort that is set equals the reported value, when the reported value is not null.
4. Write the reported `agent`, `model` and `effort` of each probe to `models.reviewer` and `models.sub_session`, with `confirmed: true`.
5. `sh <skill>/scripts/probe-worktree.sh remove <state_dir> <path>`.

A failed probe stops the run. The message names the role, the requested values, the reported values and the content of `.errors`. With `--dry-run`, the probes use `fake.sh`.

## 2. Start a slice

Take each `queued` slice in `order`. Start as many as you get slots.

1. Write `owner: orchestrator` and the `next` "Step 2: start the sub session" to the ledger. When `out_prefix` is set and its `.claim` exists, a start ran before. Wait for it as [Turns](#turns) says and start no second turn. `done` goes to step 3. `stopped` with a session id in `.pid` gets the `CONTINUE` message. Each other `stopped` runs `start` again with the next turn number.
2. `sh <skill>/scripts/slot.sh acquire <state_dir> <limits.slots> <run id> <slice id> <session id>`. On exit 1, the slice stays `queued`. Write the owners of the slots to `next` and take the next action that needs no slot. On exit 0, write the slot number to `slot`.
3. Before the first sub session of the run, start the watchdog and write its pid to `watchdog_pid`:

   ```bash
   nohup sh <skill>/scripts/watchdog.sh <run directory> 30 300 "<notify.command>" > /dev/null 2>&1 &
   ```

   Each 5 minutes it looks for a file that changed in the run directory or in the worktree of a slice in flight. After 30 minutes without a change it writes `watchdog.log` and runs the notify command one time. It exits when the ledger has `ended_at`. Each heartbeat file is a change, so a running turn is not a stall.
4. Create the worktree: `git worktree add <worktree_dir>/<run id>-<slice id> -b <branch> <base.remote>/<base.branch>`. When the path exists from a stopped turn, use it. Write the path to `worktree`.
5. Run `start` with the brief as [Turns](#turns) says. Write the status `planning` and `owner: sub_session`.

Done when the ledger has `slot`, `worktree`, `out_prefix`, the status `planning` and `owner: sub_session` for the slice, and each slot of the run has a slice.

## 3. Read the report

1. Read `<out prefix>.result.json` of the turn and `session.json`. Write `session_id` after the first turn.
2. Read `<state_dir>/report.md` in the worktree. The report is new when its `REPORT` number is higher than `report_seen`. Write `report_seen`, `owner: orchestrator` and the step of point 3 in `next`. Add each change to `protected_paths` that the report asks for to `wanted_changes`, because the next report replaces the file.
3. Act on its `STATUS`:
   - `plan_ready` goes to step 4.
   - `pr_open` goes to step 5.
   - `blocked` gets a decision. A conflict with a settled decision, or a new question about the product, takes the option that is cheapest to change later. Write the answer to `answers` with the source `deferred` and send it. A failure of the machine takes its fix from `rules.file`. A blocker that only the user can remove parks the slice with `needs_user`.

A turn that ends without a new report gets one `CONTINUE` message. A second such turn parks the slice with `no_report`.

Done when `report_seen` equals the `REPORT` number, and the ledger has the next status or the park reason.

## 4. Gates

`gates` of the config is the list of gates in order. The first gate is the plan. A `plan_ready` report has `STAGE: <gate name>`. A gate applies to the slice when its `when` is true for the spec. Read `slice-<id>/spec.md` first.

1. Check the report against each check of the gate. A check passes when its `passes_when` is true.
2. Reply with `send` and a message of [session-brief.md](session-brief.md). After the message went out, write `owner: sub_session`.
   - **Approve** when each check passes. Answer each new question in the same message and write the answers to `answers`. Add the gate to `gates_passed`. After the first gate, set `plan_approved`, `pr_count` and `pr_branches` from the plan. Each later branch follows `branch.rule` and the name rule of step 1, point 8. After the last gate that applies, set the status `building`.
   - **Send changes** when a check fails. Name each failed check with the section of `rules.file` or the "Scope" bullet that it breaks. Add 1 to `plan_rounds`.
   - **Park** with `plan_rounds` when the third round of changes on one gate still fails.

Done when each gate that applies is in `gates_passed`, and the status is `building`.

## 5. Review

A `pr_open` report starts the review loop of [review.md](review.md). A report whose `HEAD` equals `approved_sha` starts no round. Go to step 6. A report of a pull request with `base_sha` goes to merge point 3 of [deploy.md](deploy.md).

Done when `approved_sha` equals the head of the pull request on GitHub, each finding that does not block is in the pull request body, or the slice is parked with its reason.

## 6. Finish the pull request

**Merge off.** Set the status `approved`, release the slot with `slot.sh release`, and leave the pull request open for the user. Each slice that needs this slice stays `waiting`. When the plan has a later pull request, write in `next` that the next pull request message goes out after the user merges. Resume, point 2, sends it.

**Merge on.** [deploy.md](deploy.md) has the merge lock, the rebase rule, the merge, the waits and hammer mode. Follow it for each slice whose head equals `approved_sha`.

After the merge of the last pull request of the plan, set the status `merged` and release the slot. For a plan with a later pull request, set the status `building`, send the `NEXT` message with the branch from `pr_branches`, write `owner: sub_session`, and wait for the next `pr_open` report. Then give each `waiting` slice whose slices are now on the base branch the status `queued`, and write its brief.

Done when the slice has the status `approved`, `merged` or `parked`, and the ledger has no `waiting` slice whose slices are all on the base branch.

## 7. Continue or stop

Go to step 2 while a slice is `queued` and a slot is free. At the start of each turn, handle each slice whose turn or review has ended, in the order of the ledger. A parked slice does not stop the run. Each park and each other end of a slice releases its slot, and each restart takes one, as [ledger.md](ledger.md#status-values) says. Each slice that needs a parked slice stays `waiting`.

Stop and write the final report when one of these is true:

- Each slice has the status `approved`, `merged`, `waiting` or `parked`.
- Without `--hammer`, a run of `ci.workflow` or `deploy.workflow` failed after a merge.
- With `--hammer`, `ci.workflow` failed two times after a merge.
- The ledger has a `pause`. [ledger.md](ledger.md) has the pause reasons and the `next` that each one leaves.

**Notices.** Send one notice for each of these events: the final report, a failed run of `ci.workflow` or `deploy.workflow`, a `pause`, and a slice parked with `needs_user`. An event that also ends the run gets one notice. Run `notify.command` with `{text}` replaced by the text, which has no quotation mark. When your agent has a tool that sends a notice to the user, send the text with it too.

Write `ended_at` with the final report, and release each slot and the merge lock of the run. The watchdog then exits.

The final report is one message in `report.language`. With `--hammer`, it starts with the deploy section of [deploy.md](deploy.md). Then comes this table, in the order of the ledger:

| Slice | Status | Pull request | The user decides |
|---|---|---|---|
| The id and the title | The status, with the park reason | The URL, with the round count. A count above `review.target_rounds` gets the words "the review rules need a fix" and the title of each blocking finding after that round | The merge, each item of `merge.user_items` that the pull request has, each deferred answer, each item of `wanted_changes`, the count of follow-ups, or the options for a parked slice |

Below the table, say how to continue: the user merges the open pull requests or answers, then calls the skill again with `--run <run id>`.

Done when each requested slice has a row, each pull request of the ledger has its URL, and each `parked` and `waiting` slice names what the user must decide.

## Dry run

`--dry-run` shows what a run does. It starts no sub session, runs no real review and merges nothing. Do step 1 with these changes:

- Point 2. Put each failed check in the result and continue. Run `slot.sh sweep <state_dir> --check` and `lock.sh status`, break no lock, and write no deploy record. The result names each slot and lock that a run would remove.
- Point 6. Print the message and continue. Each question for the user gets the proposed answer and the source `pending`.
- Point 7. The probes use `fake.sh` in place of both adapters.
- Point 8. Write the ledger to `dry-run.json` in the run directory, with `dry_run: true` and `ended_at` set. Write no brief.

Then print these parts and stop: the result of each check of point 2, the merge mode and the hammer mode, the agent, model and effort of each role, the slices on the base branch, the "Needs" of each requested slice, the order, the `queued` slices, the message of point 6, the result of each probe, and the content of `dry-run.json`.

Done when `dry-run.json` is valid by the schema, has one entry for each requested slice, and the result has each of these parts.

## Resume

A call for a run with a ledger continues it. When an agent has no credit left, the run stops in the middle of a turn. The ledger and git keep the state, and the sub session keeps its work in its worktree.

1. Take the run over as [Which run is mine](#state) says. Set `ended_at` to null. When no process has the pid of `watchdog_pid`, start the watchdog. Run `slot.sh sweep` and `lock.sh status <state_dir> merge`, and break a stale lock.
2. Bring the ledger up to date with GitHub. Read only the pull requests with `merged: false` and without `closed: true`: `gh pr view <number> --json state,headRefOid,mergeCommit`.
   - **Merged.** Write `merged` and `merge_sha`. After the last pull request of the plan, the slice gets the status `merged`, also when it was `parked` or `approved`. Before the last one, when `prs` has no later entry, the slice gets the status `building`, `owner: orchestrator` and the `NEXT` message in `next`.
   - **Closed without a merge.** Write `closed: true` and park the slice with `pr_closed`.
   - **Open, with an `approved_sha` that differs from the head.** Only for a slice that is `approved`, or `parked` with `user_item` or `deploy_behind`. The slice gets the status `reviewing`, `owner: orchestrator` and review point 1 in `next`.
3. With merge on, check the deploy of [deploy.md](deploy.md) before the first merge.
4. When the ledger has a `pause`, set `pause` to null and continue its slice from `next`. A new review attempt takes the next `<try>` of [review.md](review.md). The failed runs of the pause were not rounds.
5. Give each `waiting` slice whose slices are now on the base branch the status `queued`, and write its brief.
6. Add each new slice of the arguments with step 1, points 3 to 8. Keep the answers of the ledger. `--merge`, `--no-merge` and `--hammer` change `merge` and `hammer`. Each model flag of the call replaces its value in `models` and sets `confirmed` of that role to false. A role with `confirmed: false` runs its probe again before its next turn. `send` keeps the model and the effort of `start`, so after a change of `models.sub_session`, the next turn of each slice starts a new session as the last item of point 8 says.
7. A `parked` slice starts again only when the user names it or answers its question. [ledger.md](ledger.md) says what each restart does.
8. Continue each slice in flight from its `owner`:
   - **`orchestrator`.** Do the action of `next`. Send no message that `next` does not name.
   - **`sub_session`.** Wait for `<out_prefix>.exit` as [Turns](#turns) says. `done` goes to step 3. `stopped` means that the turn stopped. Send the `CONTINUE` message.
   - A `send` that fails because the agent has no such session, and each turn after a change of `models.sub_session`, starts a new session in the same worktree with the brief, and with "Setup" replaced by the replacement text of [session-brief.md](session-brief.md). The first report of the new session has the number `report_seen` plus 1. Write the new `session_id`.

Done when each status of the ledger agrees with GitHub and the base branch, and each slice in flight has a turn, a review or a wait that runs.

## Not proven by a run

No run has checked these points. On the first run that reaches one, compare it with what you see, correct this skill in a pull request, and name it in the final report. `docs/spikes.md` of the plugin repository has the checks that passed.

- A sub session through a headless CLI that builds a whole slice.
- Codex as the main agent, and Codex as the sub session agent.
- Claude as the reviewer.
- Two runs that hold slots and take the merge lock in turn.
- The rebase rule with `git range-diff`.
- The time limits, the failure record and the migration guard of [deploy.md](deploy.md).
- A usage limit of the sub session agent.
