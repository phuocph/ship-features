# Config

`.ship-features.yml` is in the root of the repository that uses [ship-features](SKILL.md), and it is committed. Preflight reads it from the base branch, fills each default of this file, checks it against [config.schema.json](schemas/config.schema.json), and writes the result to `config` of the ledger. An unknown key or a wrong type stops preflight. Each path is relative to the main checkout.

The smallest config has the flags of the sub session for the main agent. [adapters/README.md](adapters/README.md#permission-flags) has a working value for each agent:

```yaml
sub_session:
  flags:
    <agent>: ["<flag>", "<value>"]
```

With `sub_session.runner: desktop`, the config needs no key. `sub_session.runner: auto` chooses the runner from the main agent, and needs `sub_session.flags.<agent>` whenever it chooses `cli`. See [Runner](#runner).

A run merges each approved pull request, unless the call has `--no-merge`. That flag is the choice of one run, and the ledger keeps it in `no_merge`. With `deploy.command`, a run deploys each merge, unless the call has `--no-deploy`. The ledger keeps that choice in `no_deploy`, and the config stays as it is.

## Keys

| Key | Default | Meaning |
|---|---|---|
| `base.remote`, `base.branch` | `origin`, `main` | The branch that each pull request targets |
| `state_dir` | `tmp/ship-features` | The state directory, a relative path without `..`. The run is in the main checkout, and the report of each sub session is in its own worktree. Git must ignore it |
| `worktree_dir` | `../<repository name>.worktrees` | The parent directory of each sub session worktree |
| `spec.dir` | `<state_dir>/specs` | Where `to-slice` writes |
| `spec.headings` | see below | The heading text of each part of a spec |
| `spec.commit_to` | null | A file of the repository. With a value, the sub session adds the spec as a section of that file in its first commit |
| `backlog.file` | null | A file with numbered or named slices. A reference argument names an entry of it |
| `backlog.built` | null | One sentence that says how to find the slices that are on the base branch |
| `rules.file` | `AGENTS.md` | The rules of the code, a path from the root of the repository without `..` |
| `workflow` | null | The name of the section of `rules.file` that a sub session follows from start to pull request |
| `gates` | one gate `plan` | The gates in order. See below |
| `branch.rule` | `<type>/<slug>` | The pattern of a branch name, or the name of the section of `rules.file` that has the rule |
| `sub_session.setup` | null | The commands that a sub session runs in a new worktree, as text |
| `sub_session.rules` | null | Extra rules for the brief, as text with one rule on each line |
| `sub_session.runner` | `cli` | How each sub session runs. `cli` runs the agent CLI through its adapter. `desktop` runs a session of the Claude Desktop app that the user can open and steer, and needs the main agent `claude` in a Claude Desktop chat. See [adapters/desktop.md](adapters/desktop.md). `auto` chooses `cli` or `desktop` in preflight. See [Runner](#runner) |
| `sub_session.flags.<agent>` | none, required with the runner `cli` | The CLI flags that give a sub session its permissions. See below. The runner `desktop` does not use them |
| `protected_paths` | `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.ship-features.yml` | A sub session reports a wanted change to these paths and commits none |
| `review.rules_heading` | `## Review guidelines` | The heading of the section of `rules.file` with the review rules. Preflight checks that it exists |
| `review.history_dir` | `tmp/review` | The directory in the worktree that gets the comment of each earlier round. Git must ignore it. A relative path without a `.` or `..` part |
| `review.blocking` | `[0, 1]` | The priorities that block an approval |
| `review.max_rounds`, `review.target_rounds` | 10, 3 | The cap and the target of rounds for one pull request |
| `review.agent`, `review.model`, `review.effort` | null, null, null | The adapter name, the model id and the effort of the reviewer. `--review-agent`, `--review-model` and `--review-effort` of a call replace them. `review.model` and `review.effort` need `review.agent`, and apply only while the reviewer agent is `review.agent`. Null takes the agent of the orchestrator and the defaults of the agent CLI, as the [Roles](SKILL.md#roles) table says |
| `review.flags.<agent>` | none | More CLI flags of a review session. The adapter adds its read-only flags after them, and `check review` fails on a flag that gives the reviewer write access |
| `merge.method` | `squash` | How the run merges: `squash`, `merge` or `rebase`. The plugin deletes no branch. Turn on "Automatically delete head branches" of the repository on GitHub to delete each merged branch |
| `merge.user_items` | null | The name of the section of `rules.file` that lists what the user decides before a merge |
| `ci.workflow`, `ci.limit_minutes` | null, 15 | The GitHub Actions workflow that runs on the base branch after a merge, and its time limit |
| `ci.command`, `ci.status_context` | null, null | A CI command that the sub session runs on the machine, and the context of the commit status that the command writes on the head. The two keys come together, and `ci.status_context` needs `ci.workflow` null. The merge gate then reads that status in place of the checks of the pull request. See [CI status](deploy.md#ci-status) |
| `deploy.workflow`, `deploy.start_limit_minutes`, `deploy.limit_minutes` | null, 5, 35 | The workflow that deploys, and its two time limits. With `ci.workflow`, it starts after `ci.workflow` passes, through `workflow_run`. Without `ci.workflow`, it starts on each push to the base branch. It needs a `concurrency` group with `cancel-in-progress: false`, so that GitHub runs one deploy at a time. Preflight warns when the workflow file has no `concurrency` key. `deploy.limit_minutes` is also the time limit of `deploy.command` |
| `deploy.command`, `deploy.version_command` | null, null | A deploy command that the orchestrator runs on the machine after each merge, and a command that prints the SHA of the production commit. The two keys come together, and `deploy.command` needs `deploy.workflow` null. See [Deploy by command](deploy.md#deploy-by-command) and [Production by command](deploy.md#production-by-command) |
| `deploy.guard.paths`, `deploy.guard.rules`, `deploy.guard.schema_file` | null | The migration guard of hammer mode. See [deploy.md](deploy.md) |
| `preflight.commands` | empty | Commands that must pass before a run. Each item has `name`, `run` and `expect`: `exit_0`, or `no_output` for exit 0 and no output |
| `limits.parallel` | 2 | The number of slices in flight in one run. Runs do not share the limit |
| `limits.stall_minutes` | 20 | A turn whose worktree and out files do not change for this time is a stall. The orchestrator sends one notice for it |
| `notify.command` | null | A shell command that reads the text of the notice as `"$1"`. Step 7 runs it |
| `report.language` | `en` | The language of each message to the user |

## Spec headings

`spec.headings` maps each part of a spec to its heading text. A repository can write them in its own language. `to-slice` writes these headings, and the orchestrator reads them.

| Key | Default |
|---|---|
| `scope` | `Scope` |
| `out_of_scope` | `Out of scope` |
| `needs` | `Needs` |
| `open_questions` | `Open questions` |
| `proposal` | `Proposal` |
| `evidence` | `Evidence` |

`proposal` is the label of the proposed answer inside "Open questions", not a heading.

## Gates

A gate is a point where the sub session stops and the orchestrator approves or sends changes. The first gate is the plan. Its approval fixes the number of pull requests and their branches.

```yaml
gates:
  - name: plan
    when: Each slice.
    checks:
      - name: Scope
        passes_when: Each Scope bullet of the spec is one line of the plan, and the plan has no work that the spec leaves out.
      - name: Tests
        passes_when: Each line of the plan names the test that proves it.
  - name: design
    when: The slice adds a screen.
    checks:
      - name: States
        passes_when: The design covers each state of each new screen.
```

- `name` is a lowercase word. The report names it in `STAGE`.
- `when` is one sentence about the spec. The gate applies when the sentence is true.
- `passes_when` is one sentence that the orchestrator checks against the report.

The default is one gate `plan` with the check "Scope" of the example.

## Runner

With `sub_session.runner: auto`, preflight chooses the runner right after it finds the main agent, before each check of a runner:

- `desktop`, when the main agent is `claude` and the check step of [adapters/desktop.md](adapters/desktop.md) passes.
- `cli` in each other case, for example with the main agent `codex`, or `claude` in a terminal.

The reason of the choice is one of these:

- "the main agent is `claude` in a Claude Desktop chat", for `desktop`.
- "the main agent is `<agent>`", for `cli` with a main agent other than `claude`.
- "this chat has no tool `<name>`", for `cli` with the main agent `claude`. With `auto`, a tool that the check step does not find gives `cli` and does not stop preflight.

When `auto` chooses `cli` and `sub_session.flags.<main agent>` has no value, preflight stops with this message: "`sub_session.runner` is `auto`, and it chose `cli` because <reason>. Set `sub_session.flags.<main agent>`."

Preflight writes the chosen runner to `config.sub_session.runner` of the ledger. The ledger never has `auto`. Each later step and [Resume](SKILL.md#resume) read only the runner of the ledger, so a run keeps its runner.

## Flags

`sub_session.flags.<agent>` and `review.flags.<agent>` are lists of strings. Each string is one argument. The key is the agent name, the file name of its adapter.

A headless sub session has nobody to answer a permission prompt, and it runs `git commit`, `git push`, `gh` and the commands of the project. Its flags must allow these. The config has no default, and with the runner `cli` preflight stops without a value for the main agent. `check sub` of the adapter fails when the flags do not set the permissions of the agent, so the CLI never runs with the permissions of a local user config. The probe of preflight starts one sub session with these flags.

The permission options come first in `sub_session.flags.<agent>`, before each other option. `check sub` reads only that first part. [adapters/README.md](adapters/README.md#permission-flags) has working values for each adapter.

## Notify command

The orchestrator runs `sh -c "<notify.command>" ship-features "<text>"`, with both values read from files. The command reads the text of the notice as `"$1"`, so a quotation mark or a `$` in the text stays text. Examples:

```yaml
notify:
  command: osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "ship-features"' -e 'end run' "$1"
```

```yaml
notify:
  command: notify-send ship-features "$1"
```
