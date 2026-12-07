# Spikes

Results of the checks that phase 0 and phase 3 of the plan ran on the machine of the owner. Each real agent call ran in a scratch git repository under a temporary directory, with a prompt of one line and the cheapest model: `gpt-6-luna` with effort `low` for Codex.

Versions: Claude Code 2.1.287 (`claude` on `PATH`), Claude Code 2.1.335 (inside the desktop app), Codex CLI 0.173.0-alpha.4.1, `gh` 2.106.0, `jq` 1.7.1, `git` 2.54.0.

## Blocker

`claude auth status` prints `"loggedIn": false` on 2026-12-06. Each check that needs a `claude -p` call waits for `claude auth login` by the owner. These rows have the status **pending**.

## Results

| # | Question | Status | Result |
|---|---|---|---|
| 1 | Where does `claude -p` report the model and the effort? | partly answered, pending | No `claude -p` call ran. The transcript of a desktop session (`<config dir>/projects/<project>/<session id>.jsonl`, Claude Code 2.1.335) has `message.model`, `requestedModel`, `effort` and `perTurnEffort` on each `assistant` entry. When `claude -p` writes the same transcript, `claude.sh` takes the effort from it, because the `init` event has no effort |
| 2 | Does `claude -p --resume` continue in the same worktree, and which key has the `--json-schema` result? | partly answered, pending | `claude --help` shows that `--json-schema` takes the schema text, not a path. `claude.sh` reads `structured_output` of the `result` event and falls back to `result` parsed as JSON. Call 13 put the result in `structured_output`. `--json-schema` reads the schema as draft-07: a schema that declares draft 2020-12 stops the call before the model call (call 12) |
| 3 | Which `claude` flags let a headless session run `git`, `gh` and project commands, and which flags make a review read-only? | partly answered, pending | `--permission-mode` takes `acceptEdits`, `auto`, `bypassPermissions`, `manual`, `dontAsk` and `plan`. `--allowedTools`, `--disallowedTools` and `--tools` exist. No call ran. `claude.sh` uses `--permission-mode dontAsk` with an allow list of read tools and `git` read commands for a review |
| 4 | What does `codex exec --json` print, and does `codex exec resume` keep the working directory? | answered | See "Codex sessions" |
| 5 | Which `codex exec` flags let a sub session push and call `gh`? | answered | See "Codex sandbox" |
| 6 | Does `codex exec review --output-schema` give the verdict in the last message? | answered: no | See "Codex review" |
| 7 | Which environment variables identify each agent session? | answered | See "Environment" |
| 8 | How does each agent find the directory of a plugin skill? | answered for Codex, pending for Claude | See "Plugin skills" |
| 9 | Does Codex replace `$ARGUMENTS`? | answered: no | See "Plugin skills" |
| 10 | What is the longest command that Codex waits for, and does it have background commands? | answered | See "Codex long command" |
| 11 | Does a `claude -p` child of a Claude Code session need a cleared environment? | pending | Each adapter clears the session variables of the parent. See "Environment" |

## Codex sessions

- `codex exec --json` prints `thread.started` with `thread_id`, then `turn.started`, `item.started` and `item.completed` for each command and message, then `turn.completed` with `usage`. The events have no model and no effort.
- The session record `~/.codex/sessions/<y>/<m>/<d>/rollout-*-<thread_id>.jsonl` has `session_meta` with `cwd`, `turn_context` with `model` and `effort`, and the event `thread_settings_applied` with `thread_settings.model`, `thread_settings.reasoning_effort`, `cwd`, `approval_policy` and `permission_profile`.
- `codex exec resume <thread_id> <prompt>` keeps the working directory of the session. A resume from a directory outside a git repository stops with "Not inside a trusted directory" and calls no model, so `codex.sh` runs `resume` from the worktree. `resume` has no `-C` and no `-s`. A sandbox goes through `-c sandbox_mode=...`.
- The resumed session wrote a second `thread_settings_applied` event to the same record.

## Codex sandbox

One call in a worktree with `-s workspace-write -c sandbox_workspace_write.network_access=true --add-dir <main .git>`:

- `gh auth status` exit 0, and `git push` exit 0.
- `git commit` exit 128: the sandbox denied `index.lock`. The permission profile keeps each `.git` path read-only, also with `--add-dir`.

So a Codex sub session needs `-c 'sandbox_mode="danger-full-access"'` and `-c 'approval_policy="never"'`. The flags go in `sub_session.flags.codex`, by default D2. The `-c` form works for `exec` and for `exec resume`. The user config of the owner already has `danger-full-access` and `never`, so a call without flags inherits them.

## Codex review

One review of a probe worktree with `codex exec review --base origin/main --output-schema schemas/review.schema.json -o <file>`:

- Exit 0. The last message is plain text: the explanation and each finding as a bullet. `--output-schema` has no effect on a review.
- The session record has the verdict in the item with `payload.item.type == "ExitedReviewMode"`, with `findings`, `overall_correctness`, `overall_explanation` and `overall_confidence_score`. A finding has `title`, `body`, `confidence_score`, `priority` and `code_location` with `absolute_file_path` and `line_range`. This matches section 3 of the plan.
- The review thread starts a child thread. Both records have `thread_settings_applied` with the requested model and effort.
- `codex.sh` keeps reading the session record.

## Environment

- **Claude Code** (desktop app, from `env` in this session): `CLAUDECODE=1`, `CLAUDE_CODE_SESSION_ID` (the session id), `CLAUDE_EFFORT` (the effort), `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_CODE_CHILD_SESSION`, `CLAUDE_CODE_HOST_SESSION_ID`, `CLAUDE_CODE_MESSAGING_SOCKET`, `CLAUDE_CODE_MESSAGING_TOKEN`, `CLAUDE_PID`, `AI_AGENT`. No variable has the model. The transcript has it (row 1).
- **Codex** (`env` inside a `codex exec` session): `CODEX_THREAD_ID` and `CODEX_SESSION_ID` (the session id), `CODEX_SANDBOX`, `CODEX_SANDBOX_NETWORK_DISABLED`, `CODEX_CI`, `CODEX_TOOL_CALL_ID`, `CODEX_VERSION`. No variable has the model or the effort. The session record has both.

## Plugin skills

A test plugin with `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` and one skill with `allow_implicit_invocation: false` was added to Codex with `codex plugin marketplace add <path>` and `codex plugin add <plugin>@<marketplace>`, then removed. The Codex config was the same as before.

- Codex copies the plugin to `~/.codex/plugins/cache/<marketplace>/<plugin>/<version>/`.
- A skill with `allow_implicit_invocation: false` is not in the skill list of a session. `$<skill>` alone did not load it. `$<plugin>:<skill> <arguments>` loaded it.
- Codex gives the skill text with the path of its `SKILL.md`. The session used that directory, and `sh <directory>/scripts/hello.sh` ran. So each `SKILL.md` names a script by a path from its own directory and runs it with `sh`.
- Codex does not replace `$ARGUMENTS` or `${CLAUDE_SKILL_DIR}`. Both stayed as literal text. The session took the arguments from the message, as the sentence of section 10 of the plan tells it to.
- Claude Code: pending. No call ran.

## Codex long command

One `codex exec` session ran `sh scripts/wait.sh /never/appears 900 <heartbeat>`.

- The session waited the whole 900 seconds. `wait.sh` printed `{"result":"timeout",...,"waited":900}` and exited 1. The session then ended with exit 0 after 916 seconds.
- Codex started the command as an exec session and read it with `write_stdin` and `yield_time_ms` 30000: 27 reads in 15 minutes. Each read is one model request.
- The session used 659436 input tokens, 635520 of them cached, and 2719 output tokens.
- Codex has background commands, but no notice when a command ends. The session polls.

Effect: a Codex orchestrator can call `wait.sh` with a long limit, but each 30 seconds of a wait cost one model request. Section 10.4, point 3 of the plan stays as it is: Codex calls `wait.sh` again until the result is `done`. `SKILL.md` gives Codex a limit of 1800 seconds for one call.

## Adapter checks

| Adapter | `check sub` | `check review` | `start` | `send` | `review` |
|---|---|---|---|---|---|
| `codex.sh` | pass | pass | pass, call 9 | pass, call 10 | pass, call 11 |
| `claude.sh` | fails as expected: `problem` "not signed in", `fix` "Run: claude auth login" | pass | pending | pending | pass, call 13 |

`claude.sh self` inside this desktop session printed the session id, the model `claude-opus-5-5` from the transcript and the effort `high` from `CLAUDE_EFFORT`. `codex.sh self` and `fake.sh self` exit 1 here, so the detection of preflight finds one agent.

`codex.sh start` and `send` ran with `-c sandbox_mode="workspace-write"`, because the prompts write only a file of the worktree.

## Lock primitive

Version 2 removed each lock, slot, lease and ref of this section. Runs share no local state now. The section stays as history.

The first CI run of the pull request failed in `lock_test.sh` on `ubuntu-latest` (Ubuntu 26.04.1): two parallel `lock.sh acquire` calls of different runs both printed `"result":"acquired"`. Ubuntu ships `mkdir` of uutils coreutils since 25.10.

A check of 200 rounds of two parallel calls on one path, in containers and on the Mac. Each cell counts the rounds in which both calls exited 0:

| System | `mkdir` | `mkdir x` | `ln <file> x` | `set -C` and `>` |
|---|---|---|---|---|
| `ubuntu:26.04` | uutils coreutils 0.10.0 | 199 | 0 | 0 |
| `ubuntu:24.04` | GNU coreutils 9.4 | 0 | 0 | 0 |
| macOS 26 | BSD | 0 | 0 | 0 |

A second `mkdir x` after the first one ends exits 1 on uutils too, so the defect is a race between the existence check and the create call inside uutils `mkdir`.

`lock.sh` and `slot.sh` now take a lock or a slot with `ln`. `link(2)` is one system call that fails when the path exists, and the file has the full owner JSON from the moment it exists. `set -C` also passed, but it creates the file empty and writes the owner after, so a reader can see a lock without an owner. `ln` into an existing directory creates the link inside the directory, so both scripts stop with exit 70 when a directory is at the path. With the old scripts, `lock_test.sh` and `slot_test.sh` fail in round 0 in `ubuntu:26.04`. With the new scripts, `tests/run.sh` passes 5 runs of 5 in `ubuntu:26.04` and in `ubuntu:24.04`, and 3 of 3 on macOS. CI runs the tests on `ubuntu-latest`, `ubuntu-24.04` and `macos-latest`.

The first review of the pull request found more races of the files: a release or a break that removes the lock of the next owner, and locks in a `state_dir` that `--config` can move. The scripts now keep each lease, lock, slot, probe and session as a git ref under `refs/ship-features/` of the common git directory, and change it with one `git update-ref --stdin` transaction that names the old value. [ledger.md](../skills/ship-features/ledger.md#coordination) has the rules. Each test of a race holds one process at a named point with `SHIP_FEATURES_TEST_PAUSE_DIR`, runs the other process, and then lets the first one go on, so the order is the same in each run. Each test was proven once against a copy of the scripts with the guard removed, and failed there.

## Mutation checks (version 2)

Each row is one change to a scratch copy of `wait.sh` or of an adapter. W rows run `tests/wait_test.sh`. A and R rows run `tests/adapter_contract_test.sh`, except R1 to R5, R26 and R27, which run `tests/wait_test.sh`. R1 to R25 are the fixes of review round 1, R26 to R47 the fixes of round 2, R48 to R53 the fixes of round 3, R54 to R62 the fixes of round 4, R63 to R65 the fixes of round 5, R66 to R72 the launcher of round 5, R73 the fix of round 6, and R74 and R75 the fixes of round 7. Each of the 114 mutations makes its test fail on macOS, except R25, which fails in `ubuntu:26.04`. R26 and R27 fail on both. Round 4 ran again only the rows of the tests that it changed, on macOS: R16 to R19, R27 to R29 and R48 to R62. Round 5 ran R16, R19 and R63 to R72 on macOS. R66 to R74 run `tests/action_test.sh`. Round 6 ran R29 and R73 on macOS. R29 fails again, because the test of an agent that another process killed now requires the `TERM` marker. Round 7 ran R29 and R66 to R75 on macOS. R74 passes with the tests of round 6. R75 hangs the whole suite at the case of a failed stop marker write, because no TERM ends that agent. So R75 ran with the setup and the case of an agent that another process killed only. That case passes R75 with the test of round 6 and fails with the test of round 7. Round 5 replaced the Codex flag denylist with an allowlist, so R17 and R55 to R58 name code that is gone. It moved the KILL proof to its own `.kill` marker, so R28 and R49 name a compare that is gone, and R29 changes a marker that no test reads now. The last column names the first case that fails.

| # | File | Mutation | First failing case |
|---|---|---|---|
| W1 | `wait.sh` | Done is never reported | an exit file of 0 |
| W2 | `wait.sh` | Exit 143 is not stopped | an exit file of 143 |
| W3 | `wait.sh` | Dead is never reported | an exit file that is a directory |
| W4 | `wait.sh` | A live adapter shell does not count | a live adapter after its agent ended |
| W5 | `wait.sh` | A live agent does not count | a live agent after its adapter shell died |
| W6 | `lib.sh` | The start time is ignored | a pid whose start time is of another process |
| W7 | `wait.sh` | Not_started is never reported | no pid file 121 seconds after the start |
| W8 | `wait.sh` | Not_started without the grace | an exit file of 0 |
| W9 | `wait.sh` | Stalled is never reported | no change in the worktree and the out files |
| W10 | `wait.sh` | The stall check ignores the worktree | a file of the worktree changed |
| W11 | `wait.sh` | The stall check ignores the out files | an out file changed |
| W12 | `wait.sh` | Stall minutes 0 still checks | an exit file of 0 |
| W13 | `wait.sh` | A young turn can stall | a turn younger than the stall minutes |
| W14 | `wait.sh` | The limit is late | a turn younger than the stall minutes |
| W15 | `wait.sh` | A missing worktree is not a usage error | the usage error of a missing worktree |
| A1 | `lib.sh` | Sf_run gives the agent no input | start did not give the agent the prompt file |
| A2 | `codex.sh` | Codex start and send give no input | codex start did not give the agent the prompt file |
| A3 | `claude.sh` | Claude start and send give no input | claude start did not give the agent the prompt file |
| A4 | `claude.sh` | Claude send names another session | claude send did not resume the session |
| A5 | `codex.sh` | Codex send names no session | codex send did not resume the session |
| A6 | `lib.sh` | Stop sends no signal | stop |
| A7 | `lib.sh` | Stop does not wait for the pid file | stop before the pid file |
| A8 | `lib.sh` | The exit status of the agent is lost | start fail exit 0 |
| A9 | `lib.sh` | The pid file names the adapter shell | the pid file names the adapter shell, not the agent |
| A10 | `lib.sh` | A failed write is not recorded | a failed write of session.json |
| A11 | `lib.sh` | A failed pid write does not kill the child | a failed write of the pid file left the adapter running |
| A12 | `lib.sh` | A failed result write keeps the exit | a failed write of result.json |
| A13 | `lib.sh` | A failed exit write keeps the exit | a failed write of exit |
| A14 | `fake.sh` | Fake ignores the file of the prompt | the agent did not write the file that the prompt names |
| A15 | `lib.sh` | The child keeps the parent session | child sees the session variables of the parent |
| A16 | `claude.sh` | Claude check sub takes any mode | claude check sub AGENTS.md --model haiku |
| A17 | `codex.sh` | Codex check sub needs no approval policy | codex check sub AGENTS.md -c sandbox_mode="workspace-write" |
| A18 | `codex.sh` | Codex check review takes any rules file | codex check review docs/AGENTS.md |
| A19 | `codex.sh` | Codex check has no byte budget | codex check with an AGENTS.md larger than the budget |
| A20 | `codex.sh` | Codex check ignores AGENTS.override.md | codex check review AGENTS.md |
| A21 | `lib.sh` | An invalid review is published | a review with an invalid result |
| A22 | `lib.sh` | A usage limit is not found | start limit limit is not true |
| A23 | `lib.sh` | Send does not keep the model | send keeps the session and its model |
| A24 | `lib.sh` | The agent runs outside the worktree | the agent did not run in the worktree |
| R1 | `wait.sh` | CDPATH changes the script directory | a relative script path with CDPATH |
| R2 | `wait.sh` | A leading zero is not a usage error | the usage error of the limit `08` |
| R3 | `wait.sh` | The stall check takes the prefix as a pattern | an out file of a prefix with brackets changed |
| R4 | `wait.sh` | Any exit file is done | an exit file that is a empty |
| R5 | `wait.sh` | Done always carries exit 0 | done does not carry the exit status 1 |
| R6 | `lib.sh` | Failed paths split on spaces | a failed write of log under a directory with a space |
| R7 | `claude.sh` | Claude drops a failed write of errors | claude with a failed write of errors |
| R8 | `codex.sh` | Codex drops a failed write of errors | codex with a failed write of errors |
| R9 | `fake.sh` | Fake drops a failed write of errors | fake with a failed write of errors |
| R10 | `lib.sh` | Review.json moves into a directory | a failed write of review.json |
| R11 | `codex.sh` | Codex drops unreadable thread records | codex review with an unreadable session record |
| R12 | `lib.sh` | Stop needs the out directory | stop before the pid file |
| R13 | `lib.sh` | Stop sends no KILL | stop of an agent that ignores TERM |
| R14 | `lib.sh` | The agent starts before its pid file | the agent started before its pid file |
| R15 | `lib.sh` | A failed pid write neither kills nor waits | a failed write of the pid file left the agent running |
| R16 | `claude.sh` | Claude reads permission flags from the flat list | claude check sub AGENTS.md --append-system-prompt --dangerously-skip-permissions |
| R17 | `codex.sh` | Codex takes -s as a sandbox | codex check sub AGENTS.md -c sandbox_mode="workspace-write" -c approval_policy="never" --sandbox=read-only |
| R18 | `codex.sh` | Codex takes any sandbox value | codex check sub AGENTS.md -c sandbox_mode="bogus" -c approval_policy="never" |
| R19 | `codex.sh` | Codex reads settings from the flat list | codex check sub AGENTS.md -m -c sandbox_mode="workspace-write" -c approval_policy="never" |
| R20 | `claude.sh` | Claude review publishes no verdict | claude review result: |
| R21 | `codex.sh` | Codex review publishes no verdict | codex review result: |
| R22 | `claude.sh` | Claude send starts a new session | claude send did not resume the session |
| R23 | `codex.sh` | Codex send starts a new session | codex send did not resume the session |
| R24 | `codex.sh` | Codex start names no worktree | codex start arguments |
| R25 | `lib.sh` | `sf_begin` uses the special builtin `:` | a failed write of log (Ubuntu 26.04 only) |
| R26 | `wait.sh` | Wait counts only four suffixes | a new out file with another suffix |
| R27 | `lib.sh` | A zombie counts as alive | an agent that ended and is not reaped |
| R28 | `lib.sh` | Any stop file relabels a failure | a turn that another process killed |
| R29 | `lib.sh` | Stop writes no signal marker | stop wrote no TERM marker for an agent that ignores TERM |
| R30 | `claude.sh` | Claude takes a permission option at any place | claude check sub AGENTS.md --permission-mode acceptEdits |
| R31 | `codex.sh` | Codex reads options after `--` | codex check sub AGENTS.md -- --dangerously-bypass-approvals-and-sandbox |
| R32 | `lib.sh` | Any check role passes | claude check subb AGENTS.md --permission-mode acceptEdits |
| R33 | `claude.sh` | Claude drops the errors array | claude limit in the errors array |
| R34 | `lib.sh` | A session limit is not a limit | claude limit in the errors array |
| R35 | `claude.sh` | Claude drops the model | claude-start arguments |
| R36 | `claude.sh` | Claude drops the effort | claude-start arguments |
| R37 | `codex.sh` | Codex start and send drop the model | codex-start arguments |
| R38 | `codex.sh` | Codex start and send drop the effort | codex-start arguments |
| R39 | `claude.sh` | Claude drops the flags | claude-start arguments |
| R40 | `codex.sh` | Codex start and send drop the flags | codex-start arguments |
| R41 | `claude.sh` | Claude review has no schema | claude-review arguments |
| R42 | `codex.sh` | Codex review is a plain exec | codex-review arguments |
| R43 | `codex.sh` | Codex review drops the model | codex-review arguments |
| R44 | `lib.sh` | Send drops the flags | claude-send arguments |
| R45 | `lib.sh` | Start drops the flags | claude-start arguments |
| R46 | `claude.sh` | Claude review drops its default flags | claude-review arguments |
| R47 | `codex.sh` | Codex review is not read-only | codex-review arguments |
| R48 | `lib.sh` | Stop ignores a failed write of the marker | stop with a failed write of the stop marker |
| R49 | `lib.sh` | A marker that says `ended` relabels a failure | a turn that another process killed |
| R50 | `claude.sh` | The Claude review prompt is blank | claude review prompt lacks git diff origin/main...HEAD |
| R51 | `codex.sh` | Codex threads drop the effort | codex review threads |
| R52 | `codex.sh` | The Codex session drops the effort | codex review threads |
| R53 | `codex.sh` | Codex check review takes a rules file below the root | codex check review docs/AGENTS.md |
| R54 | `lib.sh` | Each non-zero status with `TERM` is a stop | a turn that failed on its own before the signal |
| R55 | `codex.sh` | Codex check takes `--` and an argument alone | codex check sub AGENTS.md ... extra |
| R56 | `codex.sh` | Codex check takes a value attached to a short option | codex check sub with -mgpt-x |
| R57 | `codex.sh` | Codex check reads no option value | codex check sub AGENTS.md ... -m gpt-x |
| R58 | `codex.sh` | Codex check takes an option without its value | codex check sub AGENTS.md ... -m |
| R59 | `claude.sh` | The Claude review prompt names a fixed base | claude review prompt lacks git diff upstream/release...HEAD |
| R60 | `claude.sh` | The Claude review prompt names fixed rules | claude review prompt lacks the section "## Checks" of docs/RULES.md |
| R61 | `claude.sh` | The Claude review prompt names a fixed history | claude review prompt lacks each file in var/rounds |
| R62 | `codex.sh` | Codex threads take each session record | codex review threads |
| R63 | `codex.sh` | Codex check takes `-c` with a value without `=` | codex check sub AGENTS.md ... -c novalue |
| R64 | `codex.sh` | Codex check takes each argument | codex check sub AGENTS.md ... --json |
| R65 | `codex.sh` | Codex check takes `--json` | codex check sub AGENTS.md ... --json |
| R66 | `action.sh` | The launcher runs with the mode off | merge with merge off gives exit 0, 3 expected |
| R67 | `action.sh` | The launcher ignores hammer | hammer with hammer off gives exit 0, 3 expected |
| R68 | `action.sh` | The launcher ignores merge | merge with merge off gives exit 0, 3 expected |
| R69 | `action.sh` | The launcher writes no pid file | merge with merge on wrote no pid file |
| R70 | `action.sh` | The launcher writes its pid file after the mode read | merge with merge off wrote no pid file |
| R71 | `action.sh` | The launcher runs the command as a child | the pid file names another process than the command |
| R72 | `action.sh` | The launcher runs on an unreadable ledger | merge with no ledger gives exit 0, 70 expected |
| R73 | `action.sh` | The launcher reads the mode before it writes its pid file | at the mode read, the pid file names another process than the launcher |
| R74 | `action.sh` | The launcher keeps an existing pid file | at the mode read, the pid file names another process than the launcher |
| R75 | `lib.sh` | `stop` sends `kill -0` in place of TERM | the agent got no TERM from stop |

Notes:

- W3 fails first at "an exit file that is a directory". W8 and W12 fail first at "an exit file of 0", because that case writes the exit file 2 seconds after the start. The cases that name them fail on the same mutation.
- W14 fails at "a turn younger than the stall minutes", because the later limit lets that turn reach its stall minutes.
- R25 passes on macOS, because `sh` of macOS does not exit when the redirect of `:` fails. dash exits there, so the adapter printed no result.
- R14 and R15 use a `ps` that sleeps 2 seconds, so the adapter writes the pid file late.
- R66, R68 and R70 used merge off. A later change removed the merge option. The launcher tests now reach exit 3 through hammer off or an old action number.
- R35 to R47 fail at the exact argument lists of the stub CLI, which the test builds with a model, an effort and flags that are not the defaults.

## Real calls

| # | Agent | Command | Purpose | Result |
|---|---|---|---|---|
| 1 | codex | `exec --json -C <repo> -s workspace-write` | Rows 4 and 7 | exit 0 |
| 2 | codex | `exec resume` from a directory outside git | Row 4 | stopped before a model call |
| 3 | codex | `exec resume --skip-git-repo-check` | Row 4 | exit 0, same `cwd` |
| 4 | codex | `exec` in a worktree with `workspace-write` and network | Row 5 | `gh` and push pass, commit fails |
| 5 | codex | `exec review --base origin/main --output-schema` | Row 6 | exit 0, plain text message |
| 6 | codex | `exec '$sf-probe ...'` | Rows 8 and 9 | skill not found |
| 7 | codex | `exec '$sf-probe-plugin:sf-probe alpha beta --flag x'` | Rows 8 and 9 | skill ran |
| 8 | codex | `exec` that runs `wait.sh` with 900 seconds | Row 10 | exit 0 after 916 seconds |
| 9 | codex | `codex.sh start` with "Write the word ok to the file probe.txt and stop." | Phase 3 | exit 0, `probe.txt` has `ok`, `session.json` has `gpt-6-luna` and `low` from the session record |
| 10 | codex | `codex.sh send` with "Append the word again to probe.txt and stop." | Phase 3 | exit 0, same session id, `probe.txt` has a second line |
| 11 | codex | `codex.sh review` of a worktree of `probe-worktree.sh create` | Phase 3 | exit 0, `review.json` valid by the schema with verdict `correct`, `threads` has one model and effort |
| 12 | claude | `claude.sh review` of 0.3.0 with `haiku`, diff of one line | Row 2 | exit 1 before a model call: `--json-schema is not a valid JSON Schema: no schema with key or ref "https://json-schema.org/draft/2020-12/schema"` |
| 13 | claude | `claude.sh review` with the draft-07 schema, `haiku`, diff of one line | Row 2 | exit 0, `review.json` valid by the schema, `session.json` has `claude-haiku-4-5-20251001` |
