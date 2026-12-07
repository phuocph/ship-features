---
name: check
description: Check what a repository needs to run ship-features, add the missing files that it can make, and report the rest.
argument-hint: "[--config <file>] [--agent <name>] [--review-agent <name>] [--full]"
disable-model-invocation: true
---

# Check

Arguments: `$ARGUMENTS`. When this line shows the literal text `$ARGUMENTS`, take the arguments from the message of the user.

Tell the user what this repository needs to run [ship-features](../ship-features/SKILL.md). Add each missing item that this skill can make, in the working tree only. Report each other item with its fix. Start no agent, make no worktree, write no run directory and no ledger, and run no probe. Commit nothing and push nothing. The default mode reads no code of the project. `--full` also reads the project and drafts content for it, as [Full mode](#full-mode) says.

[config.md](../ship-features/config.md) has each key and its default. `<host>` and `<repo>` are as **GitHub repository** of [State](../ship-features/SKILL.md#state) says. `<ref>` is `<base.remote>/<base.branch>`. The main agent and the reviewer come from `--agent` and `--review-agent` by the [Roles](../ship-features/SKILL.md#roles) table, so each row checks the CLI that the run uses with the same flags.

## Setup items

These are the items that this skill can add. A run reads the config and `rules.file` from the base branch, so each of these items has a test in the working tree and a test on the base branch:

| Item | In the working tree | On the base branch |
|---|---|---|
| `.ship-features.yml` | The file exists in the main checkout | `git show <ref>:.ship-features.yml` passes |
| Section `review.rules_heading` | `rules.file` of the main checkout has the heading | `rules.file` of `<ref>` has the heading |
| With `--full`, each other section of **Rules sections** of step 3 | `rules.file` of the main checkout has the heading | `rules.file` of `<ref>` has the heading |

Each of these items gets one result:

- On the base branch: `ok`.
- In the working tree only: `not on base`, with the fix "merge the setup PR".
- In neither: step 4 adds it, and the result is `added`, or `drafted` for a draft of [Full mode](#full-mode). An item that is in the working tree is never added again.

With `--config <file>`, the config item is that file. It is `ok` when it exists, because the run reads it with the same flag.

A run reads the ignore rules in the main checkout, as point 2 of [Preflight](../ship-features/SKILL.md#1-preflight) does. So the ignore rule of `state_dir` is `ok` when `git check-ignore -q <state_dir>/` passes in the main checkout, and the ignore rule of `review.history_dir` is `ok` when `git check-ignore -q <review.history_dir>/` passes. The paths end in `/`, so Git tests them as directories also when they do not exist. Else step 4 adds the rule, and the result is `added`.

## Full mode

With `--full`, do each step of the default mode. Before step 4, read the project yourself, with no agent CLI: the README, `docs/`, `rules.file` and `CLAUDE.md`, the setup, build and test scripts, the files of `.github/workflows/`, the database schema and the migration folders, the package manifests, the pull request template, and the main code folders. Then:

1. **Config.** When step 4 adds `.ship-features.yml`, also write each of these keys that the project shows:
   - `sub_session.setup`: the setup steps of the project for a new checkout, for example the install of the packages.
   - `preflight.commands`: one `exit_0` command for each required local file that Git does not track, for example `test -f .env`.
   - `deploy.guard`: only as a whole, with `paths` for the migration folders, `rules` for the changes that a deploy behind production must not make, and `schema_file` for the schema file. Write it only when the config sets `deploy.workflow` and the project shows all three. Else leave `deploy.guard` out, and name in the report each of the three that the user must supply.
   - `report.language` and `spec.headings`: the language of the docs, when it is not English.

   Each key that the project does not show stays out, and the report names it.
2. **Rules sections.** Step 4 adds a draft from the code and the docs for each section of [Setup items](#setup-items) with neither test passing, in place of [review-section.md](review-section.md). The review section names each risk area of the code, for example money, sign-in, migrations, concurrent writes and external APIs, each with the input that a reviewer checks. The section `workflow` has the steps from start to pull request. A section of `branch.rule` has the rule of the branch names of the project. The section `merge.user_items` lists what the user decides before a merge.
3. **Suggestions.** For each section of `rules.file` that exists, list what the code shows and the section does not cover, for example "the repository has migrations, and the review section has no rule for them". Never edit a section that exists.

## Steps

1. **Title.** Run the Title step of [desktop.md](../ship-features/adapters/desktop.md) with the name `check <repo name>`.
2. **Config.** Without `--config` and without `.ship-features.yml` in the main checkout, first resolve `base.branch` with `gh repo view <host>/<repo> --json defaultBranchRef --jq .defaultBranchRef.name`, with `base.remote` `origin`. Then run `git fetch <base.remote> <base.branch>`, so each test of the base branch reads the newest base. Then read the config:
   - With `--config`, or when the base branch has `.ship-features.yml`, run point 1 of [Preflight](../ship-features/SKILL.md#1-preflight).
   - When only the working tree has `.ship-features.yml`, read it as with `--config`.
   - When neither has it, add it as step 4 says, then read it as with `--config`.

   Skip the hammer check and the run directory of point 1. A config that the schema rejects is the row `config` with the key and the error, and the skill continues with each check that does not need the config.
3. **Checks.** Run each check of point 2 of [Preflight](../ship-features/SKILL.md#1-preflight), as with `--dry-run`. Each failure is a row, and the skill continues. Write no `models` and no `orchestrator`. The `state_dir` check of point 2 is the row of its setup item. Then run these checks:
   - **Setup items.** The tests of [Setup items](#setup-items) for each item.
   - **Rules sections.** `rules.file` on the base branch has a heading for each other section that the config names: `workflow`, `merge.user_items`, and `branch.rule` when it is a section name and not a pattern with `<`. With `--full`, these sections are setup items, and their rows come from the setup item tests.
   - **Files.** `backlog.file` and `spec.commit_to` exist on the base branch when the config names them.
   - **Workflows.** Only for each key that the config sets. `ci.workflow` and `deploy.workflow` each match the name or the file name of one workflow of `gh workflow list --repo <host>/<repo> --json name,path`. Name the cause in the row of each check that fails.
     - **CI trigger.** The file of `ci.workflow` has a `push` trigger that runs for `base.branch` by its `branches` and `branches-ignore`, with no `paths` and no `paths-ignore`. Else the run waits after a merge for a push run that GitHub never starts.
     - **Deploy trigger.** The file of `deploy.workflow` has a `workflow_run` trigger with the name of `ci.workflow` in `workflows`, `completed` in `types`, and `base.branch` in `branches`, as [config.md](../ship-features/config.md) and [deploy.md](../ship-features/deploy.md) need. Else the run cannot match a deploy run to its merge.
     - **PR checks.** A file of `.github/workflows/` has a `pull_request` trigger that runs for `base.branch` by its `branches` and `branches-ignore`. Else the pull requests of a run get no checks, and with `ci.workflow` the merge gate rejects each of them.
   - **Merge method.** `gh api --hostname <host> repos/<repo> --jq '{squash: .allow_squash_merge, merge: .allow_merge_commit, rebase: .allow_rebase_merge}'` has `true` for `merge.method`.
4. **Add.** Add each setup item with neither test passing, in the working tree. Never overwrite a file or a section that exists.
   - `.ship-features.yml`: write `base.branch` with the branch of step 2. Set `ci.workflow` only to the one workflow of `.github/workflows/` that passes the CI trigger check of step 3, and only when the PR checks check passes. Set `deploy.workflow` only to the one workflow that passes the deploy trigger check with that CI workflow. When more than one workflow fits, or none fits, leave the key out and name the candidates in the report. Write no `sub_session.flags`, so the user chooses the permissions.
   - `.gitignore`: add the line `/<state_dir>/` or `/<review.history_dir>/` for each of these items.
   - `rules.file`: add [review-section.md](review-section.md) at the end of the file, with `{{review.rules_heading}}` filled, or each draft of [Full mode](#full-mode). Create the file when it does not exist.
5. **Agent CLIs.** A run checks the CLIs in worktrees of the base branch, so these checks read `rules.file` of `<ref>` and never the main checkout. Make a temporary directory with `mktemp -d` and run `git init -q` in it. Write `rules.file` of `<ref>` to the same path in it, or an empty file when `<ref>` has no `rules.file`. Copy `AGENTS.override.md` of `<ref>` to its root when `<ref>` has it. In that directory, `check review "<temp>/<rules.file>" <review.flags.<reviewer agent> ...>` of the adapter of the reviewer passes. With the runner `cli`, `check sub "<temp>/<rules.file>" <sub_session.flags.<main agent> ...>` of the adapter of the main agent passes too. With the runner `desktop`, step 3 already ran the check step of the runner. Then delete the temporary directory. The directory is a Git root, because the Codex adapter needs `AGENTS.md` at the root of a repository.
6. **Report.** One message in `report.language`. First one table, with one row for each check and each setup item:

   | Item | Result | Fix |
   |---|---|---|
   | The check or the file | `ok`, `added`, `drafted`, `not on base` or `missing` | For `not on base` and `missing`, the exact command or setting that fixes it |

   A fix that only the user can make is exact, for example `gh auth login --hostname <host>`, `claude auth login`, `codex login`, or "Settings, General, Automatically delete head branches" on GitHub. A `missing` key of the config names the key and the line to add. With the runner `cli`, `sub_session.flags.<main agent>` is `missing` until the user sets it, and the fix links the permission flags of [adapters/README.md](../ship-features/adapters/README.md#permission-flags). Below the table, list each added file. With `--full`, then list each key that the project did not show, and the suggestions of [Full mode](#full-mode). Say that the user reads each draft before the commit. Say that the user reviews these changes and commits them through the normal pull request flow of the project, because `ship-features` reads the config and `rules.file` from the base branch.

Done when the report has one row for each check of steps 3 and 5, and each added file is in the working tree and in the list.
