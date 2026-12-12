# Adapter contract

An adapter is one POSIX `sh` script that drives one agent CLI. The orchestrator of [ship-features](../SKILL.md) calls only the verbs of this file, so a new agent needs only a new adapter. Each adapter needs `git` and `jq`, and sources [lib.sh](lib.sh) for the parts that each adapter shares.

| Adapter | Agent | CLI |
|---|---|---|
| `claude.sh` | Claude Code | `claude -p`. `SHIP_FEATURES_CLAUDE` sets another path |
| `codex.sh` | Codex | `codex exec`. `SHIP_FEATURES_CODEX` sets another path. Without it, `codex` on `PATH`, then the CLI inside the ChatGPT app on macOS |
| `fake.sh` | none | Calls no agent. The tests and `--dry-run` use it |

This contract is for the runner `cli` of `sub_session.runner` and for each review. The runner `desktop` has no script. [desktop.md](desktop.md) has its steps.

## Verbs

Each verb prints one JSON object on its last line and uses its exit status.

| Verb | Arguments | Result |
|---|---|---|
| `check` | `<role> <rules file> [flags]` | `role` is `sub` or `review`, and another role fails the check. Exit 0 with `ok: true` when the CLI exists, is signed in and can load the rules file whole. For the role `review`, `codex` fails when the flags set a `sandbox_mode` other than `read-only`, or have an option that starts with `-s` or `--sandbox`, `--full-auto`, `--dangerously-bypass-approvals-and-sandbox` or `--yolo`. `claude` fails when the flags have an option that starts with `--tools`, `--mcp-config`, `--settings` or `--plugin-dir`. For the role `sub`, the flags must start with the options that set the permissions of the agent. The check reads only that first part, because an earlier option can take a permission option as its value. For `claude`, `--permission-mode <mode>` or `--permission-mode=<mode>` with a mode of `claude --help`, or `--dangerously-skip-permissions`. For `codex`, `-c sandbox_mode=<mode>` with `read-only`, `workspace-write` or `danger-full-access`, and `-c approval_policy=<policy>` with `untrusted`, `on-failure`, `on-request` or `never`, or `--dangerously-bypass-approvals-and-sandbox`. After these options, each flag is the pair `-c <key>=<value>`, with the value as its own argument. Each other argument fails the check, for example `--json`, `-p dev`, `-m x`, `--config=k=v`, `-ck=v`, `--` and a word alone. `start` and `send` add their own options, and `codex exec resume` takes fewer options than `codex exec`, so only `-c` works for both. The rules file is the file at the root of the worktree that the agent runs in. Each other case: exit 1 with `problem` and `fix`, both for the user |
| `self` | none | `agent`, `session_id`, `model`, `effort` and `source` of the session that runs the command. Exit 1 when the environment is not a session of this agent. A value that the agent does not expose is null |
| `start` | `<worktree> <prompt file> <model> <effort> <out prefix> [flags]` | Runs the first turn of a new sub session in the worktree, with the prompt file on standard input. Returns when the turn ends |
| `send` | `<session id> <worktree> <message file> <out prefix> [flags]` | Runs one more turn of the session, with the message file on standard input |
| `review` | `<worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> [flags]` | Runs one review of `HEAD` against the merge base with the base ref, in a new session |
| `stop` | `<out prefix>` | Creates the directory of the out prefix when it is missing and writes an empty `<out prefix>.stop`. It sends TERM to the agent of `<out prefix>.pid` and then writes `TERM` into that file, or `ended` when the agent was not alive or the signal failed. A failed write of the marker gives `error` and the exit 70. It sends KILL after `SHIP_FEATURES_STOP_GRACE` seconds, default 30. Before KILL it writes an empty `<out prefix>.kill`, and after KILL it writes `KILL` into that file, or `none` when the signal failed. A failed write of a marker gives `error` and the exit 70. When `.pid` is missing, it waits up to 120 seconds for it. `stopped` when it ended the agent, `ended` when the agent was not alive, `absent` (exit 1) when no `.pid` came. It writes no `.exit` |

- Each path can be relative to the directory of the call. The adapter makes it absolute before it changes into the worktree.
- The adapter takes no claim and holds no session. The orchestrator gives each call a new out prefix from the counters of the ledger, and it sends a turn to a session only after the last turn of that session gave `done`, `stopped` or `dead` from `wait.sh`.
- `<model>` and `<effort>` take an empty string or `default` for the default of the agent CLI.
- `[flags]` are CLI flags that go to the agent as they are: `sub_session.flags.<agent>` for `start` and `send`, `review.flags.<agent>` for `review`. `review` adds the read-only flags of the adapter after `review.flags.<agent>`, also when that list has values.
- `send` uses the model and the effort that `start` requested for the session. It reads them from `requested` of a `.session.json` with the same `session_id` in the directory of the out prefix.
- `review` of `claude.sh` takes the history directory from `SHIP_FEATURES_REVIEW_HISTORY`, default `tmp/review`.
- A [standalone review](../review.md#review-a-standalone-pull-request) gives `SHIP_FEATURES_REVIEW_HEAD` to both review adapters. They run in the trusted base checkout and review the diff between the merge base and that exact commit. Codex uses the review prompt on stdin. Claude includes the diff in its prompt.

## Files

A verb that runs an agent writes these files. The directory of the out prefix is created when it is missing. Each file that the table marks as atomic is written to a temporary file and renamed, so a reader sees no part of it.

| File | Content |
|---|---|
| `<out prefix>.pid` | Atomic: `<agent pid> <agent start> <adapter pid> <adapter start>`. A start is `ps -o lstart=` under `TZ=UTC0` and `LC_ALL=C`, with `_` for each space, so a reader knows a process by its pid and its start. The child process waits until this file exists before it starts the agent, and gives up after 30 seconds. So no agent runs without its pid file. `wait.sh` counts the turn as live while the agent or the adapter shell is alive, and `stop` signals only the agent. When `ps` cannot read the start of the agent or of the adapter shell, the adapter writes no `.pid`, stops the child, writes the cause to `.errors`, and the exit is 70. A failed write stops the child, and the exit is 70 |
| `<out prefix>.log` | The standard error of the agent. Created empty before the agent starts |
| `<out prefix>.events.jsonl` | The standard output of the agent. Created empty before the agent starts |
| `<out prefix>.session.json` | Atomic. `agent`, `session_id`, `model`, `effort`, `source` and `requested`. `model` and `effort` are the values that the agent reports, not the values of the call. `source.model` and `source.effort` say where each value came from. A value that the agent does not report is null. `codex.sh` adds `threads`, one model and effort for each thread of a review |
| `<out prefix>.errors` | One line for each error of the agent. Empty after a clean run. A failed write of a line gives the exit 70 |
| `<out prefix>.review.json` | `review` only, and only when the result passes [review.jq](../schemas/review.jq), the check of [review.schema.json](../schemas/review.schema.json). An invalid result writes a line to `.errors` and no `review.json`, and the exit is not 0. A failed write of a valid result, also to a directory at the path, gives the exit 70 |
| `<out prefix>.result.json` | Atomic. The result object, written before `.exit` |
| `<out prefix>.exit` | Atomic. The exit status of the agent, 143 when KILL of `stop` ended the agent (status 137, and `.kill` has `KILL`), or 70 when the adapter could not write a file of this table. Only the adapter writes it, and it writes it last. For the runner `desktop`, only the stop step of [desktop.md](desktop.md) writes it |

The result object has `verb`, `agent`, `exit`, `limit`, `errors` (the line count of `.errors`), `out_prefix`, `session` and `failed`, the list of files that the adapter could not write, one path for each item. `limit` is true when `.log` or `.errors` shows a usage limit, a session limit or a rate limit. `.errors` has the error messages of the agent output too, such as each item of `errors` of a Claude result. The adapter prints the result after it wrote `.exit`. When the write of `.exit` fails, the printed result has the exit 70 and names `.exit` in `failed`.

When `.exit` exists, each other file of the verb exists. [wait.sh](../scripts/wait.sh) reads these files and gives `done`, `stopped`, `dead`, `not_started`, `stalled`, `timeout` or `unknown`. `dead` means that the agent and the adapter shell ended without `.exit`. A zombie process, which ended and was not reaped, counts as ended. `unknown` means that `kill -0` finds a pid of the file alive, and the one `ps` read of its state and its start fails or gives no start. Then `wait.sh` cannot tell whether the agent still runs.

`wait.sh --report <report file> <report seen> <out prefix> ...` is the wait of the runner `desktop`. It gives `done` when the first `REPORT: <n>` line of the report file has a number above `<report seen>`, and `stopped` when `<out prefix>.exit` is 143, which the stop step of [desktop.md](desktop.md) writes. It reads no `.pid`. `stalled` and `timeout` work as above.

## Review result

```json
{
  "verdict": "correct | incorrect",
  "explanation": "string",
  "findings": [
    { "title": "string", "body": "string", "priority": 0, "file": "path from the repository root", "start_line": 1, "end_line": 1 }
  ]
}
```

`priority` is 0 to 3 or null. The orchestrator reads a null priority from a `[P0]` to `[P3]` tag in the title, and counts a finding with neither as 1.

## Environment of the child

Each adapter removes the session variables of a parent agent session (`CLAUDECODE`, `CLAUDE_CODE_SESSION_ID`, the messaging socket of the desktop app, `CODEX_THREAD_ID` and the other names in `sf_clear_session_env` of `lib.sh`) before it starts the agent. A child must not report to the session of its parent. Authentication variables stay.

## Per adapter

**`codex.sh`**

- `start` runs `codex exec --json -C "<worktree>" -c project_doc_max_bytes=<budget> [-m <model>] [-c model_reasoning_effort="<effort>"] [flags] -` with the prompt on stdin. `send` runs `codex exec resume --json -c project_doc_max_bytes=<budget> [-m] [-c] [flags] <session id> -` from the worktree, because `resume` keeps the directory of the session and refuses a directory outside git.
- `resume` has no `-s`. Give a sandbox as `-c sandbox_mode="..."`, which `exec` and `exec resume` both take.
- A sub session that commits needs `-c sandbox_mode="danger-full-access"`. The `workspace-write` sandbox keeps each `.git` path read-only. See `docs/spikes.md` of the plugin repository.
- `review` runs `codex exec review --base <base ref> -c project_doc_max_bytes=<budget> --json`. The budget is `SHIP_FEATURES_CODEX_DOC_BYTES`, default 65536. A Codex review reads its rules from `AGENTS.md` of the worktree. The `<rules heading>` has no effect, and `check review` fails for another rules file. `check` of each role fails when `AGENTS.md` at the root of the worktree is over the budget, or when `AGENTS.override.md` exists. The last flag is always `-c sandbox_mode="read-only"`, after `review.flags.codex`, so the reviewer cannot write files or call GitHub with write access.
- The verdict is in the session record `$CODEX_HOME/sessions/<y>/<m>/<d>/rollout-*-<thread_id>.jsonl`, in the item with `payload.item.type == "ExitedReviewMode"`. `--output-schema` has no effect on a review. The adapter maps `overall_correctness` to `verdict` and `code_location` to `file`, `start_line` and `end_line` without the worktree prefix.
- `model` and `effort` of `session.json` come from the last `thread_settings_applied` event of the session record. For a review, `threads` has the settings of each record in the directory of that record whose `session_meta` names the thread or has it as `parent_thread_id`. A record that the adapter cannot read gives the exit 70.
- `self` reads `CODEX_THREAD_ID`.

**`claude.sh`**

- `start` runs `claude -p --session-id <new uuid> [--model] [--effort] --output-format stream-json --verbose [flags]` in the worktree, with the prompt on stdin. `send` uses `--resume <session id>` in the same worktree.
- `review` starts a new session with a fixed prompt and `--json-schema` with the text of `review.schema.json`. The prompt gives four orders: review the diff of `HEAD` against the merge base with `<base ref>`, apply the section `<rules heading>` of `<rules file>`, read the earlier rounds in the history directory, and change no file. A last line says to report only cases that happen in real use. The adapter runs `git diff <base ref>...HEAD` in the worktree and puts its output at the end of the prompt. After `review.flags.claude`, it always adds `--tools Read,Grep,Glob --strict-mcp-config --permission-mode dontAsk`. The reviewer has no tool that runs a command or writes, and no MCP server.
- `model` of `session.json` comes from the `init` event. `effort` comes from the `effort` field of the last `assistant` entry of the transcript `<config dir>/projects/<project>/<session id>.jsonl`.
- `check` fails when `claude auth status` has `"loggedIn": false` and `ANTHROPIC_API_KEY` is empty. The fix is `claude auth login`.
- `self` reads `CLAUDECODE`, `CLAUDE_CODE_SESSION_ID` and `CLAUDE_EFFORT`, and the model from the transcript.

**`fake.sh`**

`SHIP_FEATURES_FAKE_CASE` selects the case: `approve` (the default), `findings`, `fail`, `limit`, `hang`, `deaf`, an agent that ignores TERM, or `invalid`, which gives a review result that breaks the schema. The agent of `fake.sh` is `fake.sh agent`. It reads standard input and prints it in `input` of its event. When the input is "Write the word ok to the file `<name>` and stop.", it writes `ok` to that file in the worktree, as the probe of preflight asks. `self` passes only when `SHIP_FEATURES_FAKE_SELF` has a session id. A default model or effort is reported as `fake-model` or `fake-effort`. `check` takes no flags into account.

## Permission flags

[config.md](../config.md#flags) has the rule for `sub_session.flags` and `review.flags`. These values work:

| Agent | Sub session that commits and pushes | Read-only flags that the adapter adds to each review |
|---|---|---|
| `codex` | `["-c", "sandbox_mode=\"danger-full-access\"", "-c", "approval_policy=\"never\""]` | `["-c", "sandbox_mode=\"read-only\""]`, as the last flag |
| `claude` | `["--permission-mode", "acceptEdits", "--allowedTools", "Bash(git:*),Bash(gh:*),<project commands>"]`, or `["--permission-mode", "bypassPermissions"]` | `["--tools", "Read,Grep,Glob", "--strict-mcp-config", "--permission-mode", "dontAsk"]`, as the last flags |

The Codex `workspace-write` sandbox keeps each `.git` path read-only, so a sub session in it cannot commit. Use the `-c` form for Codex, because `codex exec resume` takes no `-s`.

## A new adapter

1. Copy `fake.sh` to `<agent>.sh`. The file name is the agent name of the config and of `--agent`.
2. Replace the child of each verb with the CLI call.
3. Fill `session.json` from what the agent reports, never from the arguments.
4. Run `tests/adapter_contract_test.sh` with the new script in place of `fake.sh`, and one real call of each verb in a scratch repository.
