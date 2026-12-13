# Desktop runner

With the runner `desktop` of the [config](../config.md), or `auto` that chooses `desktop`, each sub session is a session of the Claude Desktop app. The user sees it in the sidebar, opens it and steers it. This file is the only file that names a tool of the desktop app, and it has the whole turn loop of a Desktop sub session. The orchestrator must be `claude` in a Claude Desktop chat. Reviews and the review probe run as [Turns](../SKILL.md#turns) says, with the review adapter.

The sub session takes the permission mode of the orchestrator chat. `sub_session.flags` is not used, and `check sub` does not run.

## Steps

| Step | Tool | Use |
|---|---|---|
| Check | each tool of this table | Preflight point 2 |
| Start | `mcp__ccd_session__start_session` | One session for each slice and the sub session probe, only on a user turn |
| Read | `mcp__ccd_session_mgmt__get_session` | The worktree, the state, the model and the effort of a session |
| Send | `SendMessage` | The `GO` message and each later message, on each turn |
| Stop | `mcp__ccd_session_mgmt__stop_session` | Each `stop` of a turn |
| End | `mcp__ccd_session_mgmt__archive_session` | The probe session after its check, and a session that a model change replaces |
| Title | `mcp__ccd_session_mgmt__set_session_title` | The title of the chat that runs a skill, with each runner |

**Check.** Load each tool of the table except Title with `ToolSearch` when it is deferred. Stop preflight when one is missing, with this message: "`sub_session.runner` is `desktop`, and this chat has no tool `<name>`. Run the skill in a Claude Desktop chat, or set `sub_session.runner` to `cli`." With `sub_session.runner: auto`, a missing tool does not stop preflight, and [Runner](../config.md#runner) says which runner the run gets. [Resume](../SKILL.md#resume), point 1, has its own message.

**Title.** Load the tool with `ToolSearch` when it is deferred, and call it with `session_id: "self"` and the title `sf: <name>`. The name is 2 to 4 words that say what the work is, and the whole title has at most 40 characters. When the tool is missing, or the app refuses or the user declines, skip the step and say nothing. The skill that calls this step makes the name.

**User turn.** A turn that a message of the user started, for example the call of the skill, a Resume that the user typed, or any other message of the user in the orchestrator chat. The app refuses a start on each other turn, for example a turn that a background command, a message of another session or an app event started. So only a user turn calls the start step. Preflight runs each of its waits in the foreground, as point 3 of [Turns](../SKILL.md#turns) says for an agent without background commands, so it ends on the user turn with the start step of point 8.

**Order of a turn.** A turn first calls the start step for each slice that needs a session, when it is a user turn. Then it sends `GO` to each ready slice that fits under `limits.parallel`, and each other message that is due. Only then it runs the waits of **Wait** in the background, one for each pending turn of a Desktop slice, and ends. Each wait wakes the orchestrator when it ends, and the other waits keep running. `wait.sh` needs no change for this. A second wait on the same out prefix does no harm, because only a `REPORT` number above `report_seen` changes the ledger.

## Start

On a user turn, after the ledger and the briefs are written, start one session for each slice that needs one, in the order of the ledger:

- each `queued` slice with `session_id` null, also beyond `limits.parallel`
- each `waiting` slice with `session_id` null whose slices in `needs` are all on the base branch or slices of this run. A slice that needs a slice that is neither on the base branch nor in this run gets no session, because this run never sends it `GO`.
- each slice parked with `needs_user` and the reason "no desktop session". It gets back the status of `parked_from`.

So preflight point 8 writes a brief for each such `waiting` slice too, and step 6 writes no second brief for it. A session waits for `GO`, and the `GO` turn checks out the newest base, after the merges of the slices that it needs.

For each slice, run point 1 of [Turns](../SKILL.md#turns) for its first turn, then call `mcp__ccd_session__start_session` with these values:

- `initiation: "user_asked"`, `context: "fresh"` and `use_worktree: true`.
- `title`: `<run id> <slice id>`. `name`: the last 8 characters of the run id, a hyphen and the slice id, cut to 24 characters, with no hyphen at the end.
- `prompt`: the content of the brief. `background`: "A ship-features run started this session. The orchestrator chat answers in place of the user. The prompt is the whole brief."
- `model` and `effort`: the feature model and the feature effort, when they are set. The app takes only a model and an effort at or below those of the orchestrator chat, so the model check compares the values of the read step.
- No `permission_mode`, so the session takes the mode of the orchestrator chat.

Write the session id of the result to `session_id` and `owner: sub_session`. Then call the read step and write `worktreePath` to `worktree`. The app makes the worktree and names its branch. The worktree is not under `worktree_dir`. When `worktreePath` is empty, read it again up to 3 times, 10 seconds apart, then park the slice with `needs_user`.

The first turn only writes the report with `REPORT: 1` and `STATUS: waiting`, and ends. After the last start of the turn, wait for each first turn as **Order of a turn** says, with `report_seen` 0. A `waiting` report sets `report_seen` to 1, `owner: orchestrator`, and the `next` "Step 2: Go". The slice keeps its status. A `queued` slice is then ready for **Go**, and a `waiting` slice is ready when step 6 gives it the status `queued`. Each other report goes to step 3 as **Read** says.

**No session on another turn.** A turn that is not a user turn needs a new session only when a session is gone before its `GO` message, or when a slice that needs a slice outside the run becomes `queued`. Then park the slice with `needs_user` and the reason "no desktop session". While the run lives, the notice asks the user to type any message in the orchestrator chat. That turn is a user turn, and the start step starts the missing sessions. When step 7 ends the run first, the final report asks for a Resume, as for each other `needs_user` slice. A slice whose session is gone after its `GO` message parks with `needs_user` and names the session, because its work is in the worktree of that session. The runner has no replacement session.

## Go

This replaces points 2 to 4 of step 2. Step 2 takes a `queued` slice only when `report_seen` is 1 or more, under the [parallel cap](../SKILL.md#2-start-a-slice). Send the `GO` message of [session-brief.md](../session-brief.md) with the send step, and write the status `planning`. Send `GO` to each ready slice that fits before the waits of **Order of a turn**.

The `GO` turn fetches the base, creates the branch of the ledger with `git checkout --no-track -B <branch> <base.remote>/<base.branch>`, and runs `sub_session.setup` on that checkout. A failed fetch, checkout or setup gives a `blocked` report of the slice. So the branch and the setup start at the newest base, after the merges of the earlier slices. This also replaces the stale local branch that the app can cut the worktree from.

## Wait

The orchestrator does not wait for the messages that the app sends when a session ends a turn. The app holds those messages after many of them in a row without a user message. Run `wait.sh` on the report file of the worktree, in the background with the limit 86400, except in preflight:

```bash
sh "<skill>/scripts/wait.sh" --report "<worktree>/<state_dir>/report-<run id>-<slice id>.md" <report_seen> "<out prefix>" <started at> 86400 <limits.stall_minutes> "<worktree>"
```

`<started at>` is `out_started` for the first wait of a turn.

- `done`: the report has a `REPORT` number above `report_seen`. Go to **Read**.
- `stopped`: the stop step stopped the turn. Act as on `stopped` of the table of [Turns](../SKILL.md#turns).
- `timeout`: wait again.
- `stalled`: call the read step, and act on its state:
  - `working` or `needs_input`: the turn still runs, or it waits for the user, for example for a permission prompt. When `stall_notice` is not this out prefix, send the stall notice of step 7, which names the session, and write the out prefix to `stall_notice`. Then wait again with the time of now as `<started at>`, so the stall check stays on and reads the state again after `limits.stall_minutes`.
  - `idle` or `unread`: the turn ended without a new report. Handle it as **No report** of [Turns](../SKILL.md#turns).
  - `failed`, or no session: handle it as `dead`.

A message of the app about the session is the same signal as the end of `wait.sh`. Read the report, and act only on a `REPORT` number above `report_seen`.

## Read

This replaces point 1 of step 3. A report with `STATUS: waiting` ends the first turn, as **Start** says. For each other report, the session id is in the ledger since the start, and the turn writes no `.result.json` and no `.session.json`. Do the model check of [Turns](../SKILL.md#turns) with `model` and `effort` of the read step. Then do step 3 from point 2.

## Send and stop

**Send.** Each send is a turn. First run point 1 of [Turns](../SKILL.md#turns), so the ledger has the new out prefix, `out_started` and the message with that out prefix in `next`. Write the message to `slice-<id>/message-<turn>.md`. Then call `SendMessage` with `to` set to `session_id` and the text of that file, write `owner: sub_session`, and wait as **Order of a turn** says. A message to a session in another permission mode waits for the approval of the user.

**Stop.** Call `mcp__ccd_session_mgmt__stop_session` with `session_id`. It ends the turn, and the session stays open. Then write `143` to `<run directory>/<out prefix>.exit`, so each later wait of that out prefix gives `stopped`, also in a Resume.

## End of a run and Resume

A pending turn of a Desktop slice has an out prefix `slice-<id>/turn-<turn>`. A review of a Desktop slice is a launch of the review adapter, and follows the text of [SKILL.md](../SKILL.md).

**End of a run.** Call the stop step on each pending turn, and read no report. `report_seen`, `out_prefix` and `next` keep their values, so a Resume reads each unread report through step 3, and a `pr_open` report adds its pull request to `prs` there. The final report names each slice whose turn was pending, and says that a Resume handles it. For each such slice, it also names each branch of the slice (`branch` and `pr_branches`) and the open pull request of that branch, from `gh pr list --repo <host>/<repo> --head <branch> --state open --json number,url`.

**Resume.** For each pending turn, run **Wait** with the limit 1 and the stall minutes 0. `done` and `stopped` follow **Wait**. For `timeout`, call the read step, and handle its state as `stalled` of **Wait** says. A Resume that the user typed is a user turn, so it ends with the start step. A change of `models.sub_session` calls the end step on each session without its `GO` message, writes `session_id` and `worktree` null, and the start step starts a new session for each of these slices.

## Probe and dry run

**Probe.** Probes point 3 runs the start step with `name` `<last 8 characters of the run id>-probe-<k>` and the prompt of the probe, with "Write the line `REPORT: 1` to the file `ship-features-ok-<run id>-<k>.txt` and stop." as its first line. Wait in the foreground with `--report "<worktree of the probe session>/ship-features-ok-<run id>-<k>.txt" 0`. The probe passes when that file has only the line `REPORT: 1`, and the probe check passes with the model and the effort of the read step. Then call the end step on the probe session.

**Dry run.** Point 7 runs the check step in place of `check sub`. The sub session probe is the probe of the runner `cli` with `fake.sh`, so `models.sub_session.agent` is `fake`, which the schema allows with `dry_run: true`. A dry run starts no session.
