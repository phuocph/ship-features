# Config

`.ship-features.yml` is in the root of the repository that uses [ship-features](SKILL.md), and it is committed. Preflight reads it from the base branch, fills each default of this file, checks it against [config.schema.json](schemas/config.schema.json), and writes the result to `config` of the ledger. An unknown key or a wrong type stops preflight. Each path is relative to the main checkout.

The smallest config has the flags of the sub session:

```yaml
sub_session:
  flags:
    claude: ["--permission-mode", "acceptEdits", "--allowedTools", "Bash(git:*),Bash(gh:*)"]
```

## Keys

| Key | Default | Meaning |
|---|---|---|
| `base.remote`, `base.branch` | `origin`, `main` | The branch that each pull request targets |
| `state_dir` | `tmp/ship-features` | The state directory in the main checkout. Git must ignore it |
| `worktree_dir` | `../<repository name>.worktrees` | The parent directory of each sub session worktree |
| `spec.dir` | `<state_dir>/specs` | Where `to-slice` writes |
| `spec.headings` | see below | The heading text of each part of a spec |
| `spec.commit_to` | null | A file of the repository. With a value, the sub session adds the spec as a section of that file in its first commit |
| `backlog.file` | null | A file with numbered or named slices. A reference argument names an entry of it |
| `backlog.built` | null | One sentence that says how to find the slices that are on the base branch |
| `rules.file` | `AGENTS.md` | The rules of the code |
| `workflow` | null | The name of the section of `rules.file` that a sub session follows from start to pull request |
| `gates` | one gate `plan` | The gates in order. See below |
| `branch.rule` | `<type>/<slug>` | The pattern of a branch name, or the name of the section of `rules.file` that has the rule |
| `sub_session.setup` | null | The commands that a sub session runs in a new worktree, as text |
| `sub_session.rules` | null | Extra rules for the brief, as text with one rule on each line |
| `sub_session.flags.<agent>` | none, required | The CLI flags that give a sub session its permissions. See below |
| `protected_paths` | `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.ship-features.yml` | A sub session reports a wanted change to these paths and commits none |
| `review.rules_heading` | `## Review guidelines` | The heading of the section of `rules.file` with the review rules. Preflight checks that it exists |
| `review.history_dir` | `tmp/review` | The directory in the worktree that gets the comment of each earlier round. Git must ignore it |
| `review.blocking` | `[0, 1]` | The priorities that block an approval |
| `review.max_rounds`, `review.target_rounds` | 10, 3 | The cap and the target of rounds for one pull request |
| `review.flags.<agent>` | the read-only flags of the adapter | The CLI flags of a review session |
| `merge.enabled` | false | The run merges each approved pull request. `--merge` and `--no-merge` change it for one run |
| `merge.method`, `merge.delete_branch` | `squash`, true | How the run merges: `squash`, `merge` or `rebase`, and whether it deletes the remote branch |
| `merge.user_items` | null | The name of the section of `rules.file` that lists what the user decides before a merge |
| `ci.workflow`, `ci.limit_minutes` | null, 15 | The GitHub Actions workflow that runs on the base branch after a merge, and its time limit |
| `deploy.workflow`, `deploy.start_limit_minutes`, `deploy.limit_minutes` | null, 5, 35 | The workflow that deploys after `ci.workflow` passes, through `workflow_run`, and its two time limits |
| `deploy.guard.paths`, `deploy.guard.rules`, `deploy.guard.schema_file` | null | The migration guard of hammer mode. See [deploy.md](deploy.md) |
| `preflight.commands` | empty | Commands that must pass before a run. Each item has `name`, `run` and `expect`: `exit_0` or `no_output` |
| `limits.slots` | 2 | The number of slices in flight in all runs of the clone |
| `notify.command` | null | A shell command with the placeholder `{text}`. The watchdog and step 7 run it |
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

## Flags

`sub_session.flags.<agent>` and `review.flags.<agent>` are lists of strings. Each string is one argument. The key is the agent name, the file name of its adapter.

A headless sub session has nobody to answer a permission prompt, and it runs `git commit`, `git push`, `gh` and the commands of the project. Its flags must allow these. The config has no default, and preflight stops without a value for the main agent. The probe of preflight starts one sub session with these flags.

| Agent | Sub session that commits and pushes | Read-only review, the default of the adapter |
|---|---|---|
| `codex` | `["-c", "sandbox_mode=\"danger-full-access\"", "-c", "approval_policy=\"never\""]` | `["-c", "sandbox_mode=\"read-only\""]` |
| `claude` | `["--permission-mode", "acceptEdits", "--allowedTools", "Bash(git:*),Bash(gh:*),<project commands>"]`, or `["--permission-mode", "bypassPermissions"]` | `["--permission-mode", "dontAsk", "--allowedTools", "Read,Grep,Glob,Bash(git diff:*),Bash(git log:*),Bash(git show:*),Bash(git merge-base:*),Bash(git status:*)"]` |

The Codex `workspace-write` sandbox keeps each `.git` path read-only, so a sub session in it cannot commit. Use the `-c` form for Codex, because `codex exec resume` takes no `-s`.

## Notify command

`notify.command` runs through `sh -c` after each `{text}` is replaced by the text of the notice. The text has no quotation mark. Examples:

```yaml
notify:
  command: osascript -e 'display notification "{text}" with title "ship-features"'
```

```yaml
notify:
  command: notify-send ship-features '{text}'
```
