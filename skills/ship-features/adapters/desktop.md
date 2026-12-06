# Desktop runner

With `sub_session.runner: desktop` in the [config](../config.md), each sub session is a session of the Claude Desktop app. The user sees it in the sidebar, opens it and steers it. This file is the only file that names a tool of the desktop app. The orchestrator must be `claude` in a Claude Desktop chat. Reviews and the review probe are the same as with the runner `cli`, and use the review adapter.

The sub session takes the permission mode of the orchestrator chat. `sub_session.flags` is not used, and `check sub` does not run.

## Steps

| Step | Tool | Use |
|---|---|---|
| Check | each tool of this table | Preflight point 2 |
| Start | `mcp__ccd_session__start_session` | The first turn of a slice, and the sub session probe |
| Read | `mcp__ccd_session_mgmt__get_session` | The worktree, the state, the model and the effort of a session |
| Send | `SendMessage` | Each later message |
| Stop | `mcp__ccd_session_mgmt__stop_session` | Each `stop` of the orchestrator |
| End | `mcp__ccd_session_mgmt__archive_session` | The probe session after its check |

**Check.** Load each tool of the table with `ToolSearch` when it is deferred. Stop preflight when one is missing, with this message: "`sub_session.runner` is `desktop`, and this chat has no tool `<name>`. Run the skill in a Claude Desktop chat, or set `sub_session.runner` to `cli`."

**Start.** Call `mcp__ccd_session__start_session` with these values:

- `initiation: "user_asked"`, `context: "fresh"` and `use_worktree: true`.
- `title`: `<run id> <slice id>`. `name`: the last 8 characters of the run id, a hyphen and the slice id, cut to 24 characters, with no hyphen at the end.
- `prompt`: the content of the brief. `background`: "A ship-features run started this session. The orchestrator chat answers in place of the user. The prompt is the whole brief."
- `model` and `effort`: the feature model and the feature effort, when they are set. The app takes only a model and an effort at or below those of the orchestrator chat, so the model check of [Turns](../SKILL.md#turns) compares the values of the read step.
- No `permission_mode`, so the session takes the mode of the orchestrator chat.

Write the session id of the result to `session_id`. Then call the read step and write `worktreePath` to `worktree`. The app makes the worktree and names its branch. The worktree is not under `worktree_dir`. When `worktreePath` is empty, read it again up to 3 times, 10 seconds apart, then park the slice with `needs_user`.

The app can refuse a start on a turn that no user message started, for example a turn that a finished background command started. Then keep the start in `next`, send one notice that asks the user for a message in the orchestrator chat, and start the slice on the next turn of a user message.

**Branch.** The app can cut the worktree from a stale local branch. So "Setup" of the brief starts with this line for the runner `desktop`: "First run `git fetch {{base.remote}} {{base.branch}}` and `git checkout --no-track -B {{branch}} {{base.remote}}/{{base.branch}}` in your worktree." `{{worktree}}` of the brief is "the worktree of this session".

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

**Resume.** For a pending launch of a desktop slice, run the wait above with the limit 1 and the stall minutes 0, then call the read step. A session that does not exist or is archived parks the slice with `needs_user` and names the session. The runner has no replacement session, because the worktree belongs to the session. A change of `models.sub_session` applies to each slice that starts after it.

**Probe.** Probes point 3 runs the start step with `name` `<last 8 characters of the run id>-probe-<k>` and the prompt of the probe, with "Write the line `REPORT: 1` to the file `ship-features-ok-<run id>-<k>.txt` and stop." as its first line. Wait with `--report "<worktree of the probe session>/ship-features-ok-<run id>-<k>.txt" 0`. The probe passes when that file has only the line `REPORT: 1`, and the probe check passes with the model and the effort of the read step. Then call the end step on the probe session.
