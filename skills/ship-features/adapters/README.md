# Adapter contract

An adapter is one POSIX `sh` script that drives one agent CLI. The orchestrator of [ship-features](../SKILL.md) calls only the verbs of this file, so a new agent needs only a new adapter. Each adapter needs `git` and `jq`, and sources [lib.sh](lib.sh) for the parts that each adapter shares.

| Adapter | Agent | CLI |
|---|---|---|
| `claude.sh` | Claude Code | `claude -p`. `SHIP_FEATURES_CLAUDE` sets another path |
| `codex.sh` | Codex | `codex exec`. `SHIP_FEATURES_CODEX` sets another path. Without it, `codex` on `PATH`, then the CLI inside the ChatGPT app on macOS |
| `fake.sh` | none | Calls no agent. The tests and `--dry-run` use it |

## Verbs

Each verb prints one JSON object on its last line and uses its exit status.

| Verb | Arguments | Result |
|---|---|---|
| `check` | `<role> <rules file>` | `role` is `sub` or `review`. Exit 0 with `ok: true` when the CLI exists, is signed in and can load the rules file whole. Each other case: exit 1 with `problem` and `fix`, both for the user |
| `self` | none | `agent`, `session_id`, `model`, `effort` and `source` of the session that runs the command. Exit 1 when the environment is not a session of this agent. A value that the agent does not expose is null |
| `start` | `<worktree> <prompt file> <model> <effort> <out prefix> [flags]` | Runs the first turn of a new sub session in the worktree. Returns when the turn ends |
| `send` | `<session id> <worktree> <message file> <out prefix> [flags]` | Runs one more turn of the session. Exit 75 with `result: "refused"` when a turn of the session still runs or starts at the same time. The ref `refs/ship-features/sessions/<session id>` holds the session for one turn |
| `review` | `<worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> [flags]` | Runs one review of `HEAD` against the merge base with the base ref, in a new session |
| `stop` | `<out prefix>` | Stops the agent process of a turn or a review that still runs, with `result: "stopped"`. A turn with `.exit` gives `ended` and signals nothing. An out prefix without `.claim` gives `absent` |

- Each path can be relative to the directory of the call. The adapter makes it absolute before it changes into the worktree.
- Each out prefix is for one call. `start`, `send` and `review` exit 75 with `result: "refused"` when `<out prefix>.claim`, `.pid` or `.exit` exists, and change no file of the old call.
- `<model>` and `<effort>` take an empty string or `default` for the default of the agent CLI.
- `[flags]` are CLI flags that go to the agent as they are: `sub_session.flags.<agent>` for `start` and `send`, `review.flags.<agent>` for `review`. Without flags, `review` uses the read-only flags of the adapter.
- `send` uses the model and the effort that `start` requested for the session. It reads them from `requested` of a `.session.json` with the same `session_id` in the directory of the out prefix.
- `review` of `claude.sh` takes the history directory from `SHIP_FEATURES_REVIEW_HISTORY`, default `tmp/review`.
- `SHIP_FEATURES_HEARTBEAT_SECONDS` sets the heartbeat interval, default 20.

## Files

A verb that runs an agent writes these files. The directory of the out prefix is created when it is missing. Each file that the table marks as atomic is written to a temporary file and renamed, so a reader sees no part of it.

| File | Content |
|---|---|
| `<out prefix>.claim` | `<pid> <start time>` of the adapter process. It is made with `ln` before each other file, so one call owns the out prefix |
| `<out prefix>.pid` | `<pid> <session id> <start time>` of the agent process, atomic, written when it starts. The session id is `-` while it is unknown. The start time is `ps -o lstart=` with `_` for each space, so `stop` signals only this process |
| `<out prefix>.heartbeat` | One time stamp right after `.pid` is written, then one more after each heartbeat interval while the agent runs |
| `<out prefix>.log` | The standard error of the agent. Created empty before the agent starts |
| `<out prefix>.events.jsonl` | The standard output of the agent. Created empty before the agent starts |
| `<out prefix>.session.json` | Atomic. `agent`, `session_id`, `model`, `effort`, `source` and `requested`. `model` and `effort` are the values that the agent reports, not the values of the call. `source.model` and `source.effort` say where each value came from. A value that the agent does not report is null. `codex.sh` adds `threads`, one model and effort for each thread of a review |
| `<out prefix>.errors` | One line for each error of the agent. Empty after a clean run |
| `<out prefix>.review.json` | `review` only, and only when the result passes [review.jq](../schemas/review.jq), the check of [review.schema.json](../schemas/review.schema.json). An invalid result writes a line to `.errors` and no `review.json`, and the exit is not 0 |
| `<out prefix>.result.json` | Atomic. The result object that the verb prints as its only line |
| `<out prefix>.exit` | Atomic. The exit status of the agent, or 70 when the adapter could not write a file of this table. Written last |

The result object has `verb`, `agent`, `exit`, `limit`, `errors` (the line count of `.errors`), `out_prefix` and `session`. `limit` is true when `.log` or `.errors` shows a usage limit or a rate limit.

When `.exit` exists, each other file of the verb exists. Without `.exit`, a live adapter process in `.claim` means the turn runs, and a dead one means the turn stopped. `wait.sh <out prefix>.exit` gives `stopped` with exit 2 in that case, so a wait does not run to its limit.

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

- `start` runs `codex exec --json -C <worktree> [-m <model>] [-c model_reasoning_effort="<effort>"] [flags] -` with the prompt on stdin. `send` runs `codex exec resume --json [-m] [-c] [flags] <session id> -` from the worktree, because `resume` keeps the directory of the session and refuses a directory outside git.
- `resume` has no `-s`. Give a sandbox as `-c sandbox_mode="..."`, which `exec` and `exec resume` both take.
- A sub session that commits needs `-c sandbox_mode="danger-full-access"`. The `workspace-write` sandbox keeps each `.git` path read-only. See `docs/spikes.md` of the plugin repository.
- `review` runs `codex exec review --base <base ref> -c project_doc_max_bytes=<budget> --json`. The budget is `SHIP_FEATURES_CODEX_DOC_BYTES`, default 65536. A Codex review reads its rules from `AGENTS.md` of the worktree and takes no prompt, so `<rules heading>` has no effect, and `check review` fails for another rules file or a file over the budget. The default flags are `-c sandbox_mode="read-only"`.
- The verdict is in the session record `$CODEX_HOME/sessions/<y>/<m>/<d>/rollout-*-<thread_id>.jsonl`, in the item with `payload.item.type == "ExitedReviewMode"`. `--output-schema` has no effect on a review. The adapter maps `overall_correctness` to `verdict` and `code_location` to `file`, `start_line` and `end_line` without the worktree prefix.
- `model` and `effort` of `session.json` come from the last `thread_settings_applied` event of the session record.
- `self` reads `CODEX_THREAD_ID`.

**`claude.sh`**

- `start` runs `claude -p --session-id <new uuid> [--model] [--effort] --output-format stream-json --verbose [flags]` in the worktree, with the prompt on stdin. `send` uses `--resume <session id>` in the same worktree.
- `review` starts a new session with a fixed prompt and `--json-schema` with the text of `review.schema.json`. The prompt gives four orders: review the diff of `HEAD` against the merge base with `<base ref>`, apply the section `<rules heading>` of `<rules file>`, read the earlier rounds in the history directory, and change no file. The default flags are `--permission-mode dontAsk` with an allow list of read tools and `git` read commands.
- `model` of `session.json` comes from the `init` event. `effort` comes from the `effort` field of the last `assistant` entry of the transcript `<config dir>/projects/<project>/<session id>.jsonl`.
- `check` fails when `claude auth status` has `"loggedIn": false` and `ANTHROPIC_API_KEY` is empty. The fix is `claude auth login`.
- `self` reads `CLAUDECODE`, `CLAUDE_CODE_SESSION_ID` and `CLAUDE_EFFORT`, and the model from the transcript.

**`fake.sh`**

`SHIP_FEATURES_FAKE_CASE` selects the case: `approve` (the default), `findings`, `fail`, `limit`, `hang` or `invalid`, which gives a review result that breaks the schema. `start` writes `ok` to the file `SHIP_FEATURES_FAKE_PROBE_FILE`, default `probe.txt`, in the worktree. `self` passes only when `SHIP_FEATURES_FAKE_SELF` has a session id. A default model or effort is reported as `fake-model` or `fake-effort`.

## Permission flags

[config.md](../config.md#flags) has the rule for `sub_session.flags` and `review.flags`. These values work:

| Agent | Sub session that commits and pushes | Read-only review, the default of the adapter |
|---|---|---|
| `codex` | `["-c", "sandbox_mode=\"danger-full-access\"", "-c", "approval_policy=\"never\""]` | `["-c", "sandbox_mode=\"read-only\""]` |
| `claude` | `["--permission-mode", "acceptEdits", "--allowedTools", "Bash(git:*),Bash(gh:*),<project commands>"]`, or `["--permission-mode", "bypassPermissions"]` | `["--permission-mode", "dontAsk", "--allowedTools", "Read,Grep,Glob,Bash(git diff:*),Bash(git log:*),Bash(git show:*),Bash(git merge-base:*),Bash(git status:*)"]` |

The Codex `workspace-write` sandbox keeps each `.git` path read-only, so a sub session in it cannot commit. Use the `-c` form for Codex, because `codex exec resume` takes no `-s`.

## A new adapter

1. Copy `fake.sh` to `<agent>.sh`. The file name is the agent name of the config and of `--agent`.
2. Replace the child of each verb with the CLI call.
3. Fill `session.json` from what the agent reports, never from the arguments.
4. Run `tests/adapter_contract_test.sh` with the new script in place of `fake.sh`, and one real call of each verb in a scratch repository.
