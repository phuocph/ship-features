---
name: ship-features
description: Build spec files into reviewed pull requests or merge one existing pull request.
argument-hint: "[spec file | backlog reference ...] [--run <id>] [--merge-pr <number> [--no-review]] [--config <file>] [--hammer] [--no-merge | --merge] [--no-deploy | --deploy] [--dry-run] [--agent <name>] [--feature-model <id>] [--feature-effort <level>] [--review-agent <name>] [--review-model <id>] [--review-effort <level>]"
disable-model-invocation: true
---

# Ship features

Arguments: `$ARGUMENTS`. When this line shows the literal text `$ARGUMENTS`, take the arguments from the message of the user.

**One existing pull request.** With `--merge-pr` or `--no-review`, read [merge-pr.md](merge-pr.md) and check its arguments before **State** or **Preflight**. A new `--merge-pr` call starts a new run.

You are the orchestrator. You stand in for the user from the end of preflight to the final report. You order the slices, start one sub session for each slice, approve each gate, run the review of each pull request head, and send the findings back. The sub session writes each line of code and each fix. A reviewer in a new session judges each head, so the author never grades its own work.

**Skill directory.** `<skill>` is the directory of this file. Run each script as `sh "<skill>/scripts/<name>.sh"` and each adapter as `sh "<skill>/adapters/<agent>.sh"`. Each one prints one JSON line and uses its exit status. [adapters/README.md](adapters/README.md) is the adapter contract.

**Config.** `.ship-features.yml` of the repository holds each project value. [config.md](config.md) has each key and its default. Each later step reads the config from `config` of the ledger. The rules of the code are in `rules.file`. This skill names its sections and repeats none of them. Your checkout can be behind the base branch, so read `rules.file`, `backlog.file` and each file of the base with `git show <base.remote>/<base.branch>:<path>` after `git fetch <base.remote> <base.branch>`.

## Real use

Judge each choice by real use: one user, a usual repository, usual GitHub settings and usual CLIs.

- **Choices.** Among options of equal value, choose the simplest and the most realistic one. Among options of different value, choose the one that is cheapest to change later. This holds for your own decisions, gate checks and deferred answers.
- **Review findings.** A finding whose case does not happen in real use, or happens very rarely, gets a reply and is not sent. **Real use** of [review.md](review.md) says how.
- **Drift.** When the reviewer or a sub session works on cases far from real use, step in at once. The reviewer gets a reply. The sub session gets a `CHANGES` or `REVIEW` message that names the case and asks for the simpler design.
- **Same mechanism twice.** When one mechanism gets a blocking finding in 2 rounds in a row, the `REVIEW` message asks for a simpler design of that mechanism, not one more guard.

## Roles

| Role | Agent | Model | Effort |
|---|---|---|---|
| Orchestrator | This session: `--agent`, or the adapter whose `self` exits 0 | The model of this session | The effort of this session |
| Sub session | The agent of the orchestrator | `--feature-model` | `--feature-effort` |
| Reviewer | `--review-agent`, else `review.agent`, else the agent of the orchestrator | `--review-model`, else `review.model` | `--review-effort`, else `review.effort` |

The skill has no model id and no effort level. `review.model` and `review.effort` of the config apply only while the reviewer agent is `review.agent`. A role without a flag and without a config value uses the default of its agent CLI, and the probe of preflight records the value that the agent reports. Pass each value on as the user wrote it.

## State

- **Main checkout.** The first `worktree` line of `git worktree list --porcelain`. Each path of the config is relative to it.
- **State directory.** `state_dir` in the main checkout. Git ignores it. [ledger.md](ledger.md) has its layout, the ledger schema, the status values, the pause reasons and the park reasons.
- **Run.** `<run directory>` is the absolute path `<main checkout>/<state_dir>/runs/<run id>`, so each out prefix built from it is absolute too. The run id is `<YYYYMMDD-HHMM>-<8 random hex characters>`. Run `mkdir -p "<main checkout>/<state_dir>/runs"`, then create the run directory with `mkdir` without `-p`. When that `mkdir` fails and the directory exists, make a new id. Each other failure stops the run.
- **Paths in commands.** Put each path that you put into a command in double quotes, as one argument. A path can have a space, for example a checkout named `My Shop`.
- **One writer.** This session is the only writer of its run directory. Write the ledger to `run.json.tmp` in the run directory, then rename it to `run.json` with `mv`. Write `orchestrator.updated_at` with each write. Read the ledgers of other runs and write none of them. No script writes a ledger.
- **Unique names.** The ledger has a counter for each kind of file: `turn` of each slice, `round` and `try` of each pull request, and `probe` and `deploy` of the run. Add 1 to the counter and write the ledger before you start the process that writes the files. So two processes never get one out prefix. A counter that names files never goes down, so no out prefix is used again.
- **Brief.** `slice-<id>/brief.md` in the run directory, the first prompt of the sub session. [session-brief.md](session-brief.md) has the template and the later messages.
- **Report.** `<state_dir>/report-<run id>-<slice id>.md` relative to the worktree of the sub session. The sub session writes it at the end of each turn. The name holds the run id, so two runs never name one report file, also when a setup links `tmp` to a shared directory.
- **GitHub repository.** `<host>` and `<repo>` (`<owner>/<name>`) come from the URL of `git remote get-url <base.remote>`, for example `github.com` and `acme/shop` of `git@github.com:acme/shop.git`. Each `gh pr`, `gh run` and `gh workflow` command runs with `--repo <host>/<repo>`. Each `gh api` command runs with `--hostname <host>` and names the repository in its path, `repos/<repo>/`, or in its GraphQL arguments. `gh auth status` runs with `--hostname <host>`. So a `gh repo set-default` of the checkout changes nothing.

**Which run is mine.** At the start of each turn, run `self` of your adapter. Only an exit 0 with a session id that is not null finds a ledger, the ledger whose `orchestrator.session_id` is that id. A null id matches no ledger, also a ledger with a null id, so such a session takes a run only with `--run <id>` and the takeover question of [Resume](#resume), point 1. A call with `--run <id>` takes that run over by [Resume](#resume). A call without a slice, without `--run` and without a ledger of this session lists the runs of `<state_dir>/runs/` whose ledger has `ended_at` null, with the slices of each one and their status, and stops.

**Another state directory.** Resume finds a run by its id under `state_dir` of the config that the call reads. A run that a `--config` with another `state_dir` started needs the same `--config` at Resume. When the run is not there, say so, and name the state directory that you read and the `--config` flag.

The ledger and git hold the state. A compaction drops your memory, so read the ledger at the start of each turn and continue from `owner` and `next` of each slice. Before each action of your own, write `owner: orchestrator` and the action in `next`, with its step and point. After a message or a review went out, write the owner that waits for it. Write the ledger after each change of state, before the action that follows.

Work without a stop. Preflight is the only step that asks the user, except the takeover question of [Resume](#resume). End a turn only to wait for a turn of a sub session, a review or a command.

## Turns

This is how each step runs a turn of a sub session, a review or a probe. Each verb is in [adapters/README.md](adapters/README.md).

**Runner.** `sub_session.runner` sets how a sub session runs. With `auto`, preflight chooses `cli` or `desktop` as [Runner](config.md#runner) says, and each point of this file reads the runner of the ledger. With `cli`, the start step, the send step and the stop step of a sub session are the verbs `start`, `send` and `stop` of the main adapter, as this section says. With `desktop`, [adapters/desktop.md](adapters/desktop.md) has the whole turn loop of a sub session, and each point of this file that runs a turn names the part of desktop.md that replaces it. A review runs as this section says with each runner.

**Pending launch.** The out prefix of a slice whose `owner` is `sub_session`, or whose `next` names that out prefix. After you read the result of a launch, write the next action without that out prefix to `next`, so a handled result is not pending.

1. Add 1 to the counter of the file kind. Write the out prefix to `out_prefix`, the time in epoch seconds (`date +%s`) to `out_started`, `owner: orchestrator`, and the action with its out prefix to `next`. A probe writes the out prefix and the time to `probe_launch` of the run. The ledger now names a launch that has not started. `out_prefix` and `probe_launch` in the ledger hold the out prefix relative to the run directory, for example `slice-<id>/turn-<turn>`. The adapter, `wait.sh` and each read of the files take the path `<run directory>/<out prefix>`. That path is `<run directory>/slice-<id>/turn-<turn>` for a turn, `<out>` of [review.md](review.md) for a review, and the prefix of [Probes](#probes) for a probe.
2. Start the verb as a detached process, with the flags of the config as the last arguments:

   ```bash
   nohup sh "<skill>/adapters/<agent>.sh" start "<worktree>" "<brief>" <model> <effort> "<out prefix>" <flags ...> > "<out prefix>.out" 2>&1 &
   ```

   `<out prefix>.out` keeps the last output of the adapter, also when it could not write `.exit`.

   Write the owner that waits (`sub_session` for a turn) to the ledger.
3. Wait with `sh "<skill>/scripts/wait.sh" "<out prefix>" <out_started> <limit> <limits.stall_minutes> "<worktree>"`. When your agent can run a command in the background and continue you when it exits, run it that way with the limit 86400. In each other case, run it in the foreground with a limit below the command time limit of your agent (1500 for Codex), and run it again while the result is `timeout`. With more than one turn in flight, use the limit 60 for each one in turn, and handle each one that has a result. `wait.sh` exits 0 for `done` and `stopped`, 1 for `timeout`, 2 for `dead`, `not_started` and `stalled`, and 3 for `unknown`.

   While a slice waits for the [merge lock](#waiting-for-the-merge-lock), use that section's wait limit.
4. Act on the result by this table. [Resume](#resume) uses it too:

   | Result | Meaning | Turn | Review |
   |---|---|---|---|
   | `done` | The launch ended | Read `<out prefix>.exit`, `.result.json` and `.session.json`, then the report of the worktree (step 3) | Point 3 of [review.md](review.md) with the files of `<out>` |
   | `timeout` | The agent still runs | Wait again | Wait again |
   | `stalled` | No file of the worktree and no `<out prefix>.*` file changed for `limits.stall_minutes` | When `stall_notice` is not this out prefix, send the stall notice of step 7 and write the out prefix to `stall_notice`. Then wait again with the stall minutes 0, which turns the stall check off | The same as a turn |
   | `not_started` | The launch never ran | Do the action of `next` again with a new out prefix. A `REBASE` runs the [merge gate](deploy.md#merge-gate) first | Run the review again with the next `<try>` |
   | `dead` | The agent ended without `.exit` | A turn without a new report, as **No report** below says | A failed run of point 3 of [review.md](review.md) |
   | `stopped` | You stopped it | Do the action that stopped it. Without one, send `CONTINUE` with a new out prefix, and add nothing to `no_report_turns` | Do the action that stopped it. Without one, run the next `<try>` of the same round |
   | `unknown` | A pid is alive, and `ps` cannot read its start | Run `wait.sh` again up to 3 times, 10 seconds apart. When each read gives `unknown`, change nothing, stop, and ask the user. Never act on it as on `dead` | The same as a turn |

   **Exit 70.** When `.exit` or the result in `<out prefix>.out` has the exit 70, the adapter could not write a file. Park the slice with `needs_user`, and name each file of `failed`.

- A turn has no time limit.
- Send a turn to a session only after the last turn of that session gave `done`, `stopped` or `dead`.
- **No report.** Each turn that ends without a new report adds 1 to `no_report_turns`. A failed turn and a `dead` turn are such turns. At 1, send `CONTINUE` with a new out prefix. At 2, park the slice with `no_report`. A turn with a non-zero exit and `limit: true` hit a usage limit. It adds nothing, and writes a `pause` with `agent_quota`.
- **Model check.** After each turn and each review, compare `model` and `effort` of `<out prefix>.session.json` with the role in `models`. A value matches when it equals the value of `models`. A null value matches only a null value of `models`. A difference after a turn writes a `pause` with `session_model_mismatch`. [review.md](review.md) says what a difference after a review does.

## 1. Preflight

1. **Config.** With `--config <file>`, read that file, for a config that is not on the base branch yet. Without it, read `base.remote` and `base.branch` from `.ship-features.yml` of the main checkout (defaults `origin` and `main`), run `git fetch <base.remote> <base.branch>`, and read `.ship-features.yml` again with `git show <base.remote>/<base.branch>:.ship-features.yml`. The config of the base is the config of the run. Fill each default of [config.md](config.md) and check the config against [config.schema.json](schemas/config.schema.json). Stop on an unknown key, a wrong type or a path that the schema rejects, and name it. Then set and check the hammer mode. It is on only with `--hammer`, also in a Resume. `--hammer` with `deploy.workflow` and `deploy.command` both null stops the call and names the flag and the keys. Then set the merge mode. A call with both `--merge` and `--no-merge` stops and names the two flags. In a new run, `no_merge` of the ledger is true only with `--no-merge`, and `--merge` changes nothing. A Resume sets it as [Resume](#resume), point 1, says. With `no_merge` true, the run merges no pull request, as the [merge gate](deploy.md#merge-gate) says. Then set and check the deploy mode. A call with both `--deploy` and `--no-deploy` stops and names the two flags. In a new run, `no_deploy` of the ledger is true only with `--no-deploy`, and `--deploy` changes nothing. A Resume sets it as [Resume](#resume), point 1, says. `no_deploy` true with `deploy.workflow` stops the call and names `--no-deploy` and `deploy.workflow`. `--hammer` with `no_deploy` true stops the call and names `--hammer` and `--no-deploy`. With `deploy.workflow` and `deploy.command` both null, `no_deploy` true is accepted and changes nothing of the run. With `no_deploy` true, the run starts no deploy by command, as [deploy.md](deploy.md) says. Only then create the run directory as [State](#state) says, so no directory comes from a config or a flag that failed. [deploy.md](deploy.md) has the rules of hammer mode.
2. **Tools.** Stop and tell the user what is missing when one of these fails. With `--dry-run`, put each failure in the result and continue.
   - `git`, `gh` and `jq` exist. `git fetch <base.remote> <base.branch>` passes. `gh auth status --hostname <host>` passes.
   - Read `gh api --hostname <host> repos/<repo> --jq .delete_branch_on_merge` for the message of point 6. A failed read is a failed check.
   - `git check-ignore -q <state_dir>/` passes in the main checkout. The `/` makes Git test a directory that does not exist yet.
   - The main agent is `--agent`, or the one adapter in `<skill>/adapters/` whose `self` exits 0. Write `agent`, `model` and `effort` of its `self` result to `models.orchestrator`, and the agent, the `session_id` and the time to `orchestrator`.
   - With `sub_session.runner: auto`, choose the runner now, as [Runner](config.md#runner) says. Keep the reason of the choice as a result of this point, and write the runner to `sub_session.runner` of the resolved config. So each ledger write, also the probe writes of point 7, has the chosen runner and never `auto`. The message of a failed check of the next bullet names that reason.
   - With the runner `desktop`, the main agent is `claude` and the check step of the runner passes. With `cli`, `sub_session.flags.<main agent>` has a value. The flags must set the permissions of the agent, because a headless sub session has nobody to answer a permission prompt. `check sub` runs in each worktree that loads the rules, so in the probe and in each slice.
   - `rules.file` on the base branch has the heading `review.rules_heading`.
   - Each item of `preflight.commands` passes in the main checkout. `exit_0` passes on exit 0. `no_output` passes on exit 0 when the command prints nothing.
   - With `no_merge` false, `no_deploy` false and `deploy.workflow` or `deploy.command`, the deploy check of [deploy.md](deploy.md) passes. With `no_merge` true or `no_deploy` true, the check does not run. Name `deploy.workflow` in the message of point 6 as a warning when its file in `.github/workflows/` has no `concurrency` key.
3. **Arguments.** Each argument that is a file is a spec. Each other argument is a reference into `backlog.file`. For a reference, write a spec from that entry with [spec-template.md](../to-slice/spec-template.md) and `source: backlog:<reference>`. Read the id of each input before you write a file. Each id must be a slug by the `id` rule of [spec-template.md](../to-slice/spec-template.md), `^[a-z0-9]+(-[a-z0-9]+)*$`. Stop and name the input on another id, before any path uses it. Stop and name both inputs when two inputs have one id, or when an input has the id of a slice of this ledger. Then copy each spec to `slice-<id>/spec.md`. Reject a slice when the ledger of another run with `ended_at` null has its id or its branch, and name that run. In a new run, then run the Title step of [desktop.md](adapters/desktop.md) with a name for the work of the run. A Resume keeps the title.
4. **Order and status.** A slice comes after each requested slice in `needs` of its front matter. Keep the order of the user for the rest. Find the slices on the base branch with `backlog.built` and `spec.commit_to`. A slice is `queued` when each slice that it needs is on the base branch, and `waiting` in each other case, with the missing slices in `reason`. A slice of this ledger is on the base branch only with the status `merged`, as step 6 says.
5. **Questions.** Collect the section `spec.headings.open_questions` of each requested slice, also of a `waiting` slice. Split a paragraph into one question for each decision. A question with the label `spec.headings.proposal` takes that proposal as the answer, with the source `proposal`. Each other question goes to the user.
6. **Message to the user.** One message in `report.language`, then end the turn. When no question goes to the user, send it as a notice and continue. The message has:
   - As its first line, with `no_merge` false, that the run merges each approved pull request with `merge.method` into `base.branch`. With `no_merge` true, the line says in place of that sentence that the run merges no pull request and leaves each approved pull request open. It then names `--run <run id> --merge`, in the call form of your agent, as the way to merge them later. Then the line has the name of `deploy.workflow` or `deploy.command` when the config has one. With both null, it says that the run deploys nothing. With `no_deploy` true, the line says in place of that name that the run deploys nothing, and names `--no-deploy` as the cause. It also says whether GitHub deletes the branch of a merged pull request (`delete_branch_on_merge`). The plugin deletes no branch, so with false each merged branch stays on GitHub. With `no_merge` false, the start of the run is the request of the user to merge. With `--hammer`, say that a failed deploy does not stop the run.
   - The order, and each `waiting` slice with the slices that it waits for. With `no_merge` true, also that a `waiting` slice, and the next pull request of a plan, start only after a merge.
   - Each question, with the proposed answer and the answer that you use when the user defers. A deferred question takes the option of [Choices](#real-use).
   - The agent, the model and the effort of each of the three roles.
   - The runner of the run, and the reason of point 2 when point 2 has one.
   - That each review sends the diff to the provider of the reviewer, and that preflight runs one probe review of a diff of one line.
7. **Probes.** After the answer of the user. [Probes](#probes) has the steps.
8. **Ledger and briefs.** Write the ledger with each required field of [run.schema.json](schemas/run.schema.json). `config.sub_session.runner` is the runner of the run, never `auto`. A Resume that adds slices keeps each counter of the ledger. Give each slice a branch by `branch.rule`. Two names conflict when they are equal, or when one starts with the other and a `/`, as `feature/orders` and `feature/orders/cleanup`. Git cannot hold both. Choose a name that conflicts with no local branch, no branch of the remote, no branch of the ledger of another open run, and no branch that this ledger already gave to another slice. Check each name before you write the briefs. Write one brief for each `queued` slice, and with the runner `desktop` also for each `waiting` slice that gets a session by the start step. With the runner `desktop`, then run the start step of [desktop.md](adapters/desktop.md). The settled decisions of a brief are the answers of points 5 and 6 for that slice, each with its source. Right after this ledger write of a new run, print one line in `report.language` with the run id and the command that resumes the run, in the call form of your agent. The command has `--config <file>` when this call has it, because Resume reads `state_dir` of that config, for example "Run <run id>. Resume with `/ship-features:ship-features --run <run id>`." Send the same line as the run start notice of step 7. A Resume that adds slices through this point, and a dry run, print no such line and send no run start notice.

Done when `run.json` is valid by [run.schema.json](schemas/run.schema.json), each requested slice has an entry, each open question has an answer and a source, both probes passed, and each `queued` slice has a brief without an empty placeholder.

### Probes

`<k>` is the `probe` counter of the ledger after you added 1 to it and wrote the ledger. `<probe>` is the absolute path `<main checkout>/<worktree_dir>/<run id>.probe-<k>`. A probe has no branch. A slice id has no dot, so a probe never has the path `<main checkout>/<worktree_dir>/<run id>-<slice id>` of a slice. Each probe after a Resume or a changed flag gets a new `<k>`, so it never meets the files of an old probe.

1. **Worktree.** The base must not have the file `ship-features-probe-<run id>.txt`. The add and the commit run with `-c core.hooksPath=/dev/null`, so no Git hook of the repository runs. When the add fails, the probe fails:

   ```bash
   git -C "<main checkout>" -c core.hooksPath=/dev/null worktree add --detach "<probe>" "<base.remote>/<base.branch>"
   ```

   When it passes, write `<probe>` to `probe_path`. Then commit the probe line on the detached `HEAD`. When a line fails, the probe fails, and no later command of the probe runs:

   ```bash
   cd "<probe>" && echo "ship-features probe <k>" > ship-features-probe-<run id>.txt && git add ship-features-probe-<run id>.txt &&
     git -c core.hooksPath=/dev/null -c user.name=ship-features -c user.email=ship-features@localhost commit -q --no-verify -m "Add the ship-features probe line"
   ```

2. **Reviewer.** `check review "<probe>/<rules.file>" <review.flags ...>` of the review adapter passes. Then run `review` in `<probe>` as [Turns](#turns) says, with the review model, the review effort, `rules.file`, `review.rules_heading` and `review.flags.<review agent>`. The out prefix is `<run directory>/probe-<k>-review`. The probe passes when the exit is 0, `review.json` exists, `.errors` is empty, and the probe check passes.
3. **Sub session.** `check sub "<probe>/<rules.file>" <sub_session.flags.<agent> ...>` of the main adapter passes. Write "Write the word ok to the file `ship-features-ok-<run id>-<k>.txt` and stop." to `<run directory>/probe-<k>-prompt.md`, and below it the **Prohibitions** block of [session-brief.md](session-brief.md), with its placeholders filled. Run `start` of the main adapter in `<probe>` with the feature model, the feature effort and `sub_session.flags.<agent>`. The out prefix is `<run directory>/probe-<k>-sub`. The probe passes when the exit is 0, that file in `<probe>` has only the line `ok`, and the probe check passes. With the runner `desktop`, **Probe** of [desktop.md](adapters/desktop.md) replaces this point.

   **Probe check.** `session.json` has a model. A requested model matches the reported model when both are equal, or when the requested model is one of the parts of the reported id between hyphens, as `haiku` is a part of `claude-haiku-4-5-20251001`. A requested effort that is set equals the reported effort, when the reported effort is not null.
4. Write the reported `agent`, `model` and `effort` of each probe to `models.reviewer` and `models.sub_session`, with `confirmed: true`. Each later turn and review requests the reported model, not the alias.
5. **Remove.** Each probe whose add passed ends here, also after a failed check or a failed probe. The same process removes the worktree:

   ```bash
   git -C "<main checkout>" worktree remove --force "<probe_path>"
   ```

   When it fails, name the path in the report for the user to remove. Then set `probe_path` and `probe_launch` to null.

A failed probe stops the run before a slice starts. The message names the role, the requested values, the reported values and the content of `.errors`.

## 2. Start a slice

**Parallel cap.** Take each `queued` slice in `order` while fewer than `limits.parallel` slices of this ledger are in flight. No other run changes the count. A restart of a parked slice, or a move of Resume, point 5, that gives a slice the status `planning`, `building` or `reviewing` waits for the cap too. Until then, the slice keeps its status with that action in `next`, and it goes before each `queued` slice when a place is free. With the runner `desktop`, **Go** of [desktop.md](adapters/desktop.md#go) replaces points 2 to 4.

1. Write `owner: orchestrator` and the `next` "Step 2: start the sub session" to the ledger.
2. Create the worktree: `git -C "<main checkout>" worktree add --no-track -b <branch> "<main checkout>/<worktree_dir>/<run id>-<slice id>" <base.remote>/<base.branch>`. The branch has no upstream, so a plain `git push` has no destination. Git creates a branch only when it does not exist, so this fails when another run took the branch. Then park the slice with `needs_user` and name the branch. When the path exists from an earlier start of this run, use it. Write that absolute path to `worktree`. Each command takes it as it is.
3. `check sub "<worktree>/<rules.file>" <sub_session.flags.<agent> ...>` of the main adapter passes. A failure parks the slice with `needs_user`, with `problem` and `fix` of the check.
4. Run `start` with the brief as [Turns](#turns) says. Write the status `planning` and `owner: sub_session`.

Done when the ledger has `worktree`, `out_prefix`, the status `planning` and `owner: sub_session` for the slice.

## 3. Read the report

1. Read `<out prefix>.result.json` of the turn and `session.json`. Write `session_id` after the first turn. With the runner `desktop`, **Read** of [desktop.md](adapters/desktop.md#read) replaces this point.
2. Read the report of [State](#state) in the worktree. The report is new when its `REPORT` number is higher than `report_seen`. Write `report_seen`, 0 to `no_report_turns`, `owner: orchestrator` and the step of point 3 in `next`. Add each change to `protected_paths` that the report asks for to `wanted_changes`, because the next report replaces the file.
3. Act on its `STATUS`:
   - `plan_ready` goes to step 4.
   - `pr_open` goes to step 5 after you record the pull request. Read `gh pr view <URL of PR> --json number,url,headRefName`. Park the slice with `needs_user` when the URL is not a pull request of `<repo>`. `<k>` of "k of m" gives the branch `pr_branches[k-1]`. Park the slice with `needs_user` and both names when `headRefName` is another branch. Write that branch to `branch`. When `prs` has no entry with the number, add one with `number`, `url`, `branch`, 0 for each counter, null for each SHA and `verdict`, and false for `closed` and `merged`.
   - `blocked` of a pull request with `base_sha` goes to [Rebase](deploy.md#rebase), point 3, of deploy.md.
   - Each other `blocked` gets a decision. A conflict with a settled decision, or a new question about the product, takes the option of [Choices](#real-use). Write the answer to `answers` with the source `deferred` and send it. A failure of the machine takes its fix from `rules.file`. A blocker that only the user can remove parks the slice with `needs_user`.

A turn that ends without a new report follows **No report** of [Turns](#turns).

Done when `report_seen` equals the `REPORT` number, and the ledger has the next status or the park reason.

## 4. Gates

`gates` of the config is the list of gates in order. The first gate is the plan. A `plan_ready` report has `STAGE: <gate name>`. A gate applies to the slice when its `when` is true for the spec. Read `slice-<id>/spec.md` first.

1. Check the report against each check of the gate. A check passes when its `passes_when` is true.
2. Reply with the send step of the runner and a message of [session-brief.md](session-brief.md). After the message went out, write `owner: sub_session`.
   - **Approve** when each check passes. At the first gate, check each later branch of the plan before the message goes out. Each one follows `branch.rule` and the name rule of step 1, point 8. A name that conflicts, by the rule of point 8, with a local or remote branch, a branch of another open run, another branch of the same plan, or `branch` or `pr_branches` of another slice of this ledger is a failed check, so send changes and name the branch. When each name passes, write `pr_branches` to the ledger. Then answer each new question in the message, write the answers to `answers`, and add the gate to `gates_passed`. After the last gate that applies, set the status `building`.
   - **Send changes** when a check fails, or when the plan works on a case far from [real use](#real-use). Name each failed check or case with the section of `rules.file` or the "Scope" bullet that it breaks. Add 1 to `plan_rounds`.
   - **Park** with `plan_rounds` when the third round of changes on one gate still fails.

Done when each gate that applies is in `gates_passed`, and the status is `building`.

## 5. Review

A `pr_open` report starts the review loop of [review.md](review.md). A report whose `HEAD` equals `approved_sha` starts no round. Go to step 6. A report of a pull request with `base_sha` goes to "Rebase" of [deploy.md](deploy.md).

Done when `approved_sha` equals the head of the pull request on GitHub, each finding that does not block is in the pull request body, or the slice is parked with its reason.

## 6. Finish the pull request

Each slice whose head equals `approved_sha` runs the [merge gate](deploy.md#merge-gate). That file also has the rebase rule, the waits and hammer mode.

When [After the merge](deploy.md#after-the-merge) reaches **Finish** for the last pull request of the plan, set the status `merged`. For a plan with a later pull request, set the status `building`, send the `NEXT` message with the branch from `pr_branches`, write `owner: sub_session`, and wait for the next `pr_open` report. Then give each `waiting` slice whose slices are now on the base branch the status `queued`, and write its brief. A slice of this ledger is on the base branch only with the status `merged`, after the last pull request of its plan. A spec on the base branch does not free its dependents earlier.

For a finished standalone pull request, use [Remove the worktree](merge-pr.md#remove-the-worktree).

Done when the slice has the status `merged` or `parked`, and the ledger has no `waiting` slice whose slices are all on the base branch.

## 7. Continue or stop

Go to step 2 while a slice waits for a place under its [parallel cap](#2-start-a-slice). At the start of each turn, handle each slice whose turn or review has ended, in the order of the ledger. A parked slice does not stop the run. Each slice that needs a parked slice stays `waiting`.

Stop and write the final report when one of these is true:

- Each slice has the status `merged`, `waiting` or `parked`.
- A post-merge wait or repair stops the run under [After the merge](deploy.md#after-the-merge) or [Deploy repair](deploy.md#deploy-repair).
- The ledger has a `pause`. [ledger.md](ledger.md) has the pause reasons and the `next` that each one leaves.

**Notices.** Send one notice for each of these events: the run start of step 1, point 8, the final report, a stall, a failed run of `ci.workflow` or `deploy.workflow`, a failed deploy by command, a `pause`, and a slice parked with `needs_user`. An event that also ends the run gets one notice. Each notice after the run start, and the final report, starts with the run id. Write the text to `<run directory>/notice.txt`. When `notify.command` of the ledger is not null, run `sh -c "$(jq -r .config.notify.command "<run directory>/run.json")" ship-features "$(cat "<run directory>/notice.txt")"`. The command reads the text as `$1`, so the text is data and never shell source. When your agent has a tool that sends a notice to the user, send the text with it too.

**End of a run.** Run `wait.sh` with the limit 1 on each [pending launch](#turns). Read each `done` as the table of [Turns](#turns) says, and write its report or review result and its next action to the ledger, so the final report shows each open pull request. Start no turn, review or probe, and send no message. Run `stop "<out prefix>"` of the adapter on each pending launch that gives `timeout` or `stalled`. A pending turn of the runner `desktop` follows **End of a run** of [desktop.md](adapters/desktop.md#end-of-a-run-and-resume) in place of these sentences. Keep `out_prefix` and `next` of each pending launch that did not give `done`. Then apply the end rules of the [merge lock](deploy.md#merge-lock) and write `ended_at` with the final report. After that, each wake of this run does nothing, for example the end of a background wait, a stop exit 143 or a message of the app. Only a Resume that the user types continues the run, and it acts on each pending launch by the table of [Turns](#turns).

The final report is one message in `report.language`. It starts with the run id. With hammer on, or with `deploy.command` and `no_deploy` false, the deploy section of [deploy.md](deploy.md#final-report) comes next. With `deploy.workflow` and `deploy.command` null, or with `no_deploy` true, the merge section of [deploy.md](deploy.md#final-report) comes next. Then comes this table, in the order of the ledger:

| Slice | Status | Pull request | The user decides |
|---|---|---|---|
| The id and the title | The status, with the park reason | The URL, with the round count. A count above `review.target_rounds` gets the words "the review rules need a fix" and the title of each blocking finding after that round | Each item of `merge.user_items` that the pull request has, each deferred answer, each item of `wanted_changes`, the count of follow-ups, each reply of [review.md](review.md#review-loop) to a finding, and for a parked slice, what the user does to start it again, as [Park reasons](ledger.md#park-reasons) says. A slice parked with `merge_off` has two options: merge the pull request by hand and then call the skill with `--run <run id>`, or call the skill with `--run <run id> --merge` |

Below the table, include the holder of `merge_lock_wait` when it is set. Say that the run waited for the holder, and give its run id, slice, pull request and acquisition time. When this run leaves its own lock held, name its holder and the step in `next` that Resume must finish.

Include the raw workflow failures and wait outcomes given by [After the merge](deploy.md#after-the-merge).

For a standalone pull request, give the continuation from [Stop without merging](merge-pr.md#stop-without-merging) when one is due. For a slice run, say how to continue. With `no_merge` false, the sentence says that the run merges each approved pull request. With `no_merge` true, the sentence says that the run merges no pull request and leaves each approved pull request open, and that `--merge` in the next call is a choice for the whole run. [Resume](#resume) says what `--merge` does for each pull request. In both cases, the user answers the open items, and does what the row says for each parked slice that the user wants to start again. Then the user calls the skill again with `--run <run id>` and the arguments of those choices, for example the id of a slice or `--merge`.

Done when each requested slice has a row, each pull request of the ledger has its URL, and each `parked` and `waiting` slice names what the user must decide.

### Waiting for the merge lock

Keep the waiting slice in `reviewing` with `owner: orchestrator`. Save its wait in `next` as [Merge lock](deploy.md#merge-lock) says. The slice counts toward `limits.parallel`. Keep processing each other ready slice, turn and review.

While any slice waits, read the lock on a 20-second wake, without a time limit on the wait. Use one background `sleep 20` per run when your agent can wake on its exit. Else check each pending launch in turn with a wait limit of 20 seconds or the time left until the next lock read, whichever is less. With no pending launch, wait for at most 20 seconds in the foreground. At a wake, read the ledger before acting. Only the current orchestrator of a run with `ended_at` null acts. The background command never changes the ref. When a wait may proceed, do the fresh gate or post-merge read named in `next`. A losing claim returns to this wait.

When waiting on a new holder `oid`, write its `oid`, `run_id`, `slice`, `pr` and `acquired_at` to `merge_lock_wait` and include them in a notice. Set `stale_notice` to false. If `health` is `ended` or `stalled`, include that fact and set `stale_notice` to true. For a holder reported earlier, send the ended or stalled notice and set `stale_notice` only if it was false. Keep waiting.

## Dry run

`--dry-run` shows what a run does. With `--run`, it stops before the takeover question of [Resume](#resume), so a dry run never continues a real run. It starts no sub session, runs no real review and merges nothing. Do step 1 with these changes:

- Point 2. Put each failed check in the result and continue. With `sub_session.runner: auto`, choose the runner as a real run does, and put the chosen runner and its reason in the result.
- Point 6. Print the message and continue. Each question for the user gets the proposed answer and the source `pending`.
- The deploy check of point 2. A deploy run or a run of `ci.workflow` that is not completed goes into the result as pending. The dry run does not wait for it, and continues.
- Point 7. With the runner `desktop`, **Dry run** of [desktop.md](adapters/desktop.md#probe-and-dry-run) changes this point. First run `check review` of the real review adapter in the probe worktree, as Probes point 2 says. With the runner `cli`, also run `check sub` of the real main adapter, as Probes point 3 says. Put each result in the result. `check` starts no agent. Then the probes use `fake.sh` in place of both adapters. A failed check or probe goes into the result, and the dry run continues.
- Point 8. Write the ledger to `dry-run.json` in the run directory, with `dry_run: true` and `ended_at` set. Write no brief. Print no Resume line, and send no run start notice.

Then print these parts and stop: the result of each check of point 2, the hammer mode, `no_deploy`, `no_merge`, the runner of the run and the reason of point 2 when it has one, the agent, model and effort of each role, the slices on the base branch, the "Needs" of each requested slice, the order, the `queued` slices, the message of point 6, the result of each probe, and the content of `dry-run.json`.

Done when `dry-run.json` is valid by the schema, has one entry for each requested slice, and the result has each of these parts.

## Resume

A call for a run with a ledger continues it. A process can die at any line, also this session, an adapter shell or an agent. Resume first finds what each recorded launch did, then decides. It repairs no state of a dead process on its own.

For a ledger with `spec: null`, apply [Resume one pull request](merge-pr.md#resume-one-pull-request) from point 1.

1. **Take the run.** A call with `--run` and `--dry-run` stops here, before it reads the ledger, and says that a dry run never continues a run. Read `<run directory>/run.json` of run `<id>`. Fill each default of [config.md](config.md) that `config` of the ledger does not have, so a ledger of an older version of the plugin gets each new key. A filled key changes no value of the ledger and no role of `models`, and the next ledger write keeps it. A ledger without `deploy` and `deploys` gets 0 and an empty list. A ledger without `no_merge` gets false, so its run merges as before. A ledger without `no_deploy` gets false, so its run deploys as before. Check `--hammer`, the merge flags and the deploy flags of the call as step 1, point 1, says, with `config` of the ledger and the deploy mode that the second filter below gives. A failure stops here, before each write. Resume chooses no runner, and uses the runner of the ledger. Only when that runner is `desktop`, and the main agent is not `claude` or the check step of [desktop.md](adapters/desktop.md) fails, stop here, before each write, with this message: "Run <id> has the runner `desktop`. Resume it with `claude` in a Claude Desktop chat." When `orchestrator.session_id` is another session, or when it or the id of `self` is null, and `orchestrator.updated_at` is less than 30 minutes old, the old chat can still work. Ask the user "Stop the old chat of run <id> first, then answer yes." and take the run only after the yes. A call that nobody attends stops here. Then write the takeover in one ledger write: the new session id and the time to `orchestrator`, null to `ended_at`, the merge mode to `no_merge`, and the deploy mode to `no_deploy`. So a run that this call took never has the merge mode or the deploy mode of an earlier call, also when the session stops right after the write. `<merge flag>` is `--merge`, `--no-merge`, or an empty string for a call without one of the two. This filter gives the merge mode. `--merge` gives false, `--no-merge` gives true, and a call without one of the two keeps `no_merge` of the ledger:

   ```bash
   jq --arg flag "<merge flag>" 'if $flag == "--no-merge" then true elif $flag == "--merge" then false else .no_merge // false end' "<run directory>/run.json"
   ```

   A ledger without `merge_lock_wait` gets null with the takeover write.

   `<deploy flag>` is `--deploy`, `--no-deploy`, or an empty string for a call without one of the two. This filter gives the deploy mode. `--deploy` gives false, `--no-deploy` gives true, and a call without one of the two keeps `no_deploy` of the ledger:

   ```bash
   jq --arg flag "<deploy flag>" 'if $flag == "--no-deploy" then true elif $flag == "--deploy" then false else .no_deploy // false end' "<run directory>/run.json"
   ```
2. **Flags.** Point 1 checked `--hammer` and wrote the merge mode and the deploy mode. First write the new hammer mode to `hammer`, before each other action. Then read GitHub for each slice whose `next` names an [action on GitHub](deploy.md#actions-on-github), and name its outcome in the report:
   - `merge <number> at <approved_sha>`: `gh pr view <number> --json state`. `MERGED` or `CLOSED` goes to point 5. `OPEN` goes to point 10, which runs the merge gate again.
   - `rerun <workflow run id> from attempt <attempt>`, also after `After the merge`: `gh run view <workflow run id> --json status,conclusion,attempt`. An attempt above `<attempt>` is the rerun, and point 5 continues its wait. Another attempt means that the rerun did not start. The one rerun is not spent, and point 5 handles the failure with the new hammer mode.

   Finish any recorded release before its continuation, by [Merge lock](deploy.md#merge-lock). Read the lock. If this run owns it, reconcile the holder's pull request with GitHub. A confirmed merge with unfinished waits or Repair keeps the lock, also with `--no-merge`. Point 5 handles open and closed holders.

   The time since the crash is not an outcome. A failed read is a stop. Each model flag of the call, and `--review-agent`, replaces its value in `models` and sets `confirmed` of that role to false. `--review-agent` writes `models.reviewer.agent`, and the model and the effort of the [Roles](#roles) table with `config` of the ledger, or null. A role with `confirmed: false` runs its `check` and its probe again before its next turn or review. `send` keeps the model and the effort of `start`, so after a change of `models.sub_session`, the next turn of each slice starts a new session.
3. **Launches.** Run `wait.sh "<run directory>/<out prefix>" <out started> 1 0` on each [pending launch](#turns). Act on each result by the table of [Turns](#turns), point 4. A pending turn of the runner `desktop` follows **Resume** of [desktop.md](adapters/desktop.md#end-of-a-run-and-resume) in place of this point. A review follows this point with each runner. Point 4 handles `probe_launch`. A `next` that names no out prefix comes after the result of the last launch was read. Point 5 continues each deploy and each post-merge wait.

   For a `REBASE` on an open pull request, read any result, with or without a lock. A launch that still runs keeps its lock. Leave a continuation in `next` after the read, and defer any replacement turn or gate until point 5 handles the post-merge work. When the pull request has no lock, clear `base_sha` when the launch ends or when none started. Use the head read in point 5. A changed head starts review. The approved head runs the gate from its start.

4. **Probes.** Resume continues no probe attempt. When `probe_launch` is not null, run `wait.sh` on it as point 3 says. `timeout` or `stalled` gets `stop`, and Resume waits until it ends. `unknown` gets its row of the table of [Turns](#turns) first. Whatever the result, the attempt ends there: read no probe result, run no later probe step, and set `probe_launch` to null. When `probe_path` is not null, remove it as [Probes](#probes), point 5, says. The next probe is a new attempt with a new `<k>`.
5. **GitHub.** Read each pull request that this filter prints, and no other one, with `gh pr view <number> --json number,state,baseRefName,headRefOid,mergeCommit,mergedAt`. The filter prints each pull request with `merged: false` and without `closed: true`. It also prints a last pull request whose merge was confirmed and whose `next` still names post-merge work. The `deploy` and `rerun` prefixes include ledgers from before the merge lock:

   ```bash
   jq -r '.slices[] | (.next // "") as $next | (.prs | last) as $last | .prs[] | select(.closed != true and (.merged != true or (.number == $last.number and ($next | contains("After the merge") or test("^(deploy|rerun) [0-9]+ "))))) | .number' "<run directory>/run.json"
   ```
   - **Merged.** The reads with the state `MERGED` are the one list of the merges that Resume must finish. Run [After the merge](deploy.md#after-the-merge) for this list in the order of their merge commits on the base, oldest first. Use [Deploy by command](deploy.md#deploy-by-command) for an older merge that the held merge can cover. While one entry waits for a foreign lock, step 7 handles other runnable slices. Keep the unfinished entries in their order. GitHub puts each merge on the tip of the base, so the order of `mergedAt` is the order of the merge commits. `<merged list>` is the JSON array of the reads with the state `MERGED`. This filter prints the numbers of the pull requests in that order:

     ```bash
     jq -r 'sort_by(.mergedAt) | .[].number' <merged list>
     ```
   - **Closed without a merge.** Follow the [merge lock release](deploy.md#merge-lock) if this is the holder. The continuation writes `closed: true` and parks the slice with `pr_closed`.
   - **Open lock holder with `no_merge` true.** Follow [Give post-merge work the lock](#give-post-merge-work-the-lock).
   - **Open, with an `approved_sha` that differs from the head.** Only for a slice that is `parked` with `user_item`, `deploy_behind` or `merge_off`. The slice gets review point 1 in `next`, and the status `reviewing` with `owner: orchestrator` under the [parallel cap](#2-start-a-slice).
   - **Open, with an `approved_sha` that equals the head.** Only for a slice that is `parked` with `merge_off`, while `no_merge` of the ledger is false. The slice gets the merge gate in `next`, and the status `reviewing` with `owner: orchestrator` under the [parallel cap](#2-start-a-slice). Point 10 runs the gate, after the deploy check of point 6. With `no_merge` true, the slice stays parked.
6. With `no_merge` false, `no_deploy` false and `deploy.workflow` or `deploy.command`, run the deploy check of [deploy.md](deploy.md) before the first new merge. If this run has an unfinished held merge, continue its waits first.

   If the check stops Resume, keep its failure. Read the merge lock again. Require a confirmed outcome for any recorded merge of the holder. When the `oid`, run, ledger path, slice and pull request still match the holder reconciled in points 2 and 5, use [Give post-merge work the lock](#give-post-merge-work-the-lock) with `<Resume check stopped>` true. Keep the original check failure in the report, also when the lock read or release fails. Stop this call after handling the lock.
7. When the ledger has a `pause`, set `pause` to null and continue its slice from `next`. The failed runs of the pause were not rounds.
8. Give each `waiting` slice whose slices are now on the base branch by the rule of step 6 the status `queued`, and write its brief. An argument whose id is the id of a `parked` slice of the ledger names that slice for point 9, and adds no slice. Add each other slice of the arguments with step 1, points 3 to 8, with `hammer`, `no_merge`, `no_deploy`, `models` and the answers of the ledger.
9. A `parked` slice starts again only when the user names it or answers its question, unless the row of its park reason says that no name is necessary. [ledger.md](ledger.md) says what each restart does, and step 7 says when it starts.
10. **Merge.** If `next` waits for post-merge work named in point 5, finish that work first. With `no_merge` false, a recorded pre-merge take follows **Take** in [Merge lock](deploy.md#merge-lock). With `no_merge` false, a pre-merge lock wait follows [Waiting for the merge lock](#waiting-for-the-merge-lock). In the other cases, run the [merge gate](deploy.md#merge-gate) from its start when `next` names the gate, a merge, a pre-merge take or a pre-merge lock wait. A merge that happened shows as `MERGED` in its first read, so the run makes no second merge.

A slice with `owner: orchestrator` and a `next` without an out prefix continues with the action of `next`. Send no message that `next` does not name.

**Replacement session.** Only the runner `cli` has one. A send step that fails because the agent has no such session, and each turn after a change of `models.sub_session`, starts a new session in the same worktree with the brief, and with "Setup" replaced by the replacement text of [session-brief.md](session-brief.md). The prompt ends with the last gate of `gates_passed` and the message of `next` that did not go out, for example `REVIEW`, `NEXT`, `CHECKS` or `REBASE`, under "Pending message". The first report of the new session has the number `report_seen` plus 1. Write the new `session_id`.

Done when each status of the ledger agrees with GitHub and the base branch, and each slice in flight has a turn, a review or a wait that runs.

### Give post-merge work the lock

Use this when a confirmed merged pull request reaches an action that needs the lock and a different pull request of this run holds it. Also use it for an open holder when `no_merge` is true or the deploy check of Resume, point 6, stops. Reread the holder's state on GitHub before deciding. A failed read or a missing state stops. Use the effective flags of the ledger. `<post-merge needs lock>` is true only for a confirmed merged pull request whose next action needs the lock. `<rebase pending>` is true until the holder's `REBASE` launch ends or the run confirms that it did not start. `<Resume check stopped>` is true only for the stop in point 6.

```bash
jq -r --arg state "<holder state>" --argjson rebase_pending "<rebase pending>" --argjson needs_lock "<post-merge needs lock>" --argjson check_stopped "<Resume check stopped>" 'if $state != "OPEN" then "keep" elif $check_stopped then (if $rebase_pending then "keep" else "release" end) elif .no_merge != true and ($needs_lock | not) then "keep" elif $rebase_pending then "wait" else "release" end' "<run directory>/run.json"
```

- `keep`: for a failed Resume check, keep the lock and leave any pending launch in place. Otherwise continue the normal handling for that state. A `CLOSED` holder follows the closed rule of Resume, point 5. A `MERGED` holder continues its post-merge work.
- `wait`: keep the lock and wait for the existing turn as [Turns](#turns) says. Keep the holder's pending launch in `next` and add the continuation to read its result and return here. If merged work needs the lock, keep its own pending action and name its pull request in the continuation. Return here before starting another `REBASE` or running the gate.
- `release`: read any remaining rebase result first. A park decision from [Rebase](deploy.md#rebase) for a dropped commit becomes the release continuation. Otherwise clear `base_sha` as part of journaling the release. The continuation runs the holder's gate from its start. When merged work needs the lock, the continuation names that pull request and waits for its post-merge work to finish before the gate. Use the journaled [release](deploy.md#merge-lock). For a failed Resume check, leave the continuation in `next` for a later call.

## Limits

- **Two runs merge in the same seconds.** This can happen across clones, with a manual merge, or with a command from a dead chat. The second merge can land on a base that its CI did not test. The same limit holds between a push to the base or the end of its CI and the start of a deploy that GitHub creates for it. GitHub settings can also change between the last read and the merge, for example when someone enables a merge queue.
- **Run history.** The gate reads at most 100 runs in each query, as [Deploy state](deploy.md#deploy-state) says. A run outside these pages, for example a rerun of an older run, is outside the gate.
- **Two preflights in the same minute** can both accept one slice. `git worktree add -b` then fails for the second run, which parks the slice with `needs_user` and names the branch.
- **A command of a dead chat.** A command that a dead chat started, such as `gh pr merge`, `gh run rerun` or `git push`, can still reach GitHub after a Resume. GitHub cannot recall it. The Resume reads the outcome from GitHub and names it in the report.
- **Takeover.** The skill cannot stop the old chat of a run. The user stops it before the yes of Resume, point 1. An old chat that still runs after the yes can act on the run. The 30 minute rule only finds a chat that wrote the ledger recently.
- **The deploy of a merge.** A `workflow_run` deploy needs one known CI source. [Workflow deploy source](deploy.md#workflow-deploy-source) gives the matching rule and its limits.
- **Two runs deploy at the same time.** Different clones, a manual merge that starts a deploy, or a deploy command from a dead chat can overlap. When the deploy tool has a lock, it can make the second deploy fail.
- **A process with a reused pid.** `wait.sh` and `stop` know a process by its pid and its start second. A new process with the pid and the start second of a dead process looks alive.

## Not proven by a run

No run has checked these points. On the first run that reaches one, compare it with what you see, correct this skill in a pull request, and name it in the final report. `docs/spikes.md` of the plugin repository has the checks that passed.

- A sub session through a headless CLI that builds a whole slice.
- Codex as the main agent, and Codex as the sub session agent.
- Claude as the reviewer.
- Two runs that merge in turn through the merge gate of [deploy.md](deploy.md), and a rebase that one merge causes for the other run.
- The rebase rule with `git range-diff`.
- The time limits, the failure record, the merge queue check and the migration guard of [deploy.md](deploy.md).
- The deploy by command of [deploy.md](deploy.md#deploy-by-command): `deploy.sh`, its time limit, and a Resume while it runs.
- `deploy.workflow` without `ci.workflow`: the deploy run of a merge by its SHA, and the production commit of [deploy.md](deploy.md).
- `--no-merge`: a run that parks a slice with `merge_off`, a Resume after a merge by the user, and a Resume with `--merge`.
- `--no-deploy`: a run with `deploy.command` that merges and starts no deploy, a Resume with `--no-deploy` while a deploy runs, and a Resume with `--deploy`.
- A usage limit of the sub session agent.
- The runner `desktop`: one session for each slice started on one user turn, `worktreePath` right after the start, and a background wait of many hours.
