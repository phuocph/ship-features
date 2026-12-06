# Desktop runner

With `sub_session.runner: desktop` in the [config](../config.md), each sub session is a session of the Claude Desktop app. The user sees it in the sidebar, opens it and steers it. This file is the only file that names a tool of the desktop app. The orchestrator must be `claude` in a Claude Desktop chat. Reviews and the review probe are the same as with the runner `cli`, and use the review adapter.

The sub session takes the permission mode of the orchestrator chat. `sub_session.flags` is not used, and `check sub` does not run.

## Steps

| Step | Tool | Use |
|---|---|---|
| Check | each tool of this table | Preflight point 2 |
| Start | `mcp__ccd_session__start_session` | One session for each slice and the sub session probe, only on a user turn |
| Read | `mcp__ccd_session_mgmt__get_session` | The worktree, the state, the model and the effort of a session |
| Send | `SendMessage` | The `GO` message and each later message, on each turn |
| Stop | `mcp__ccd_session_mgmt__stop_session` | Each `stop` of the orchestrator |
| End | `mcp__ccd_session_mgmt__archive_session` | The probe session after its check, and a session that a model change replaces |

**Check.** Load each tool of the table with `ToolSearch` when it is deferred. Stop preflight when one is missing, with this message: "`sub_session.runner` is `desktop`, and this chat has no tool `<name>`. Run the skill in a Claude Desktop chat, or set `sub_session.runner` to `cli`."

**User turn.** A turn that a message of the user started, for example the call of the skill, a Resume that the user typed, or any other message of the user in the orchestrator chat. The app refuses a start on each other turn, for example a turn that a background command, a message of another session or an app event started. So only a user turn calls the start step.

**Start.** On a user turn, after the ledger and the briefs are written, start one session for each slice that needs one, in the order of the ledger:

- each `queued` slice with `session_id` null, also beyond `limits.parallel`
- each slice parked with `needs_user` and the reason "no desktop session". It gets back the status of `parked_from`.

Call `mcp__ccd_session__start_session` with these values:

- `initiation: "user_asked"`, `context: "fresh"` and `use_worktree: true`.
- `title`: `<run id> <slice id>`. `name`: the last 8 characters of the run id, a hyphen and the slice id, cut to 24 characters, with no hyphen at the end.
- `prompt`: the content of the brief. `background`: "A ship-features run started this session. The orchestrator chat answers in place of the user. The prompt is the whole brief."
- `model` and `effort`: the feature model and the feature effort, when they are set. The app takes only a model and an effort at or below those of the orchestrator chat, so the model check of [Turns](../SKILL.md#turns) compares the values of the read step.
- No `permission_mode`, so the session takes the mode of the orchestrator chat.

Write the session id of the result to `session_id`. Then call the read step and write `worktreePath` to `worktree`. The app makes the worktree and names its branch. The worktree is not under `worktree_dir`. When `worktreePath` is empty, read it again up to 3 times, 10 seconds apart, then park the slice with `needs_user`. The slice keeps its status, and its session runs the setup turn of the brief: the setup, a report with `STATUS: waiting`, and the end of the turn. It does no slice work before the `GO` message.

**No session on another turn.** When a turn that is not a user turn needs a new session, park the slice with `needs_user` and the reason "no desktop session". Examples are a slice that becomes `queued` after a merge, and a slice whose session is gone before its `GO` message. The notice asks the user to type any message in the orchestrator chat. That turn is a user turn, and the start step starts the missing sessions. A slice whose session is gone after its `GO` message parks with `needs_user` and names the session, because its work is in the worktree of that session. The runner has no replacement session.

**Go.** Step 2 starts a slice under the [parallel cap](../SKILL.md#2-start-a-slice) with the `GO` message of [session-brief.md](../session-brief.md), sent with the send step as a turn of [Turns](../SKILL.md#turns). The message fetches the base and creates the branch of the ledger with `git checkout --no-track -B <branch> <base.remote>/<base.branch>`, so the branch starts at the newest base, after the merges of the earlier slices. The app can cut the worktree from a stale local branch, and this step replaces that start.

**Wait.** The orchestrator does not wait for the messages that the app sends when a session ends a turn. The app holds those messages after many of them in a row without a user message. Run `wait.sh` in the background with the limit 86400, on the report file of the worktree:

```bash
sh <skill>/scripts/wait.sh --report "<worktree>/<state_dir>/report-<run id>-<slice id>.md" <report_seen> "<out prefix>" <out_started> 86400 <limits.stall_minutes> "<worktree>"
```

`done` means that the report has a `REPORT` number above `report_seen`. Go to step 3. On `stalled`, call the read step:

- `working`: the turn still runs. Handle it as `stalled` of the table of [Turns](../SKILL.md#turns).
- `needs_input`: the session waits for the user. Send one notice that names the session, then wait again with the stall minutes 0.
- `idle` or `unread`: the turn ended without a new report. Handle it as **No report** of [Turns](../SKILL.md#turns).
- `failed`, or no session: handle it as `dead`.

A message of the app about the session is the same signal as the end of `wait.sh`. Read the report, and act only on a `REPORT` number above `report_seen`.

**Send.** Call `SendMessage` with `to` set to `session_id` and the text of the message file. A message to a session in another permission mode waits for the approval of the user. Then wait as above.

**Stop.** Call `mcp__ccd_session_mgmt__stop_session` with `session_id`. It ends the turn, and the session stays open. Then act as on `stopped` of the table of [Turns](../SKILL.md#turns).

**Resume.** For a pending launch of a desktop slice, run the wait above with the limit 1 and the stall minutes 0, then call the read step. A gone session is handled as **No session on another turn** says. A Resume that the user typed is a user turn, so it ends with the start step. A change of `models.sub_session` calls the end step on each session that has not got its `GO` message, writes `session_id` and `worktree` null, and the start step starts a new session for each of these slices. A slice after its `GO` message keeps its session.

**Probe.** Probes point 3 runs the start step with `name` `<last 8 characters of the run id>-probe-<k>` and the prompt of the probe, with "Write the line `REPORT: 1` to the file `ship-features-ok-<run id>-<k>.txt` and stop." as its first line. Wait with `--report "<worktree of the probe session>/ship-features-ok-<run id>-<k>.txt" 0`. The probe passes when that file has only the line `REPORT: 1`, and the probe check passes with the model and the effort of the read step. Then call the end step on the probe session.
