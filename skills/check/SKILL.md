---
name: check
description: Check what a repository needs to run ship-features, add the missing files that it can make, and report the rest.
argument-hint: "[--config <file>] [--agent <name>] [--review-agent <name>]"
disable-model-invocation: true
---

# Check

Arguments: `$ARGUMENTS`. When this line shows the literal text `$ARGUMENTS`, take the arguments from the message of the user.

Tell the user what this repository needs to run [ship-features](../ship-features/SKILL.md). Add each missing item that this skill can make, in the working tree only. Report each other item with its fix. Start no agent, make no worktree, write no run directory and no ledger, and run no probe. Commit nothing and push nothing.

[config.md](../ship-features/config.md) has each key and its default. `<host>` and `<repo>` are as **GitHub repository** of [State](../ship-features/SKILL.md#state) says. `<ref>` is `<base.remote>/<base.branch>`. The main agent and the reviewer come from `--agent` and `--review-agent` by the [Roles](../ship-features/SKILL.md#roles) table, so each row checks the CLI that the run uses with the same flags.

## Setup items

These are the items that this skill can add. Each one has a test in the working tree and a test on the base branch:

| Item | In the working tree | On the base branch |
|---|---|---|
| `.ship-features.yml` | The file exists in the main checkout | `git show <ref>:.ship-features.yml` passes |
| Ignore rule of `state_dir` | `git check-ignore -q <state_dir>/` passes in the main checkout | The working tree test passes, and `git diff --quiet <ref> -- .gitignore` passes |
| Ignore rule of `review.history_dir` | `git check-ignore -q <review.history_dir>/` passes in the main checkout | The working tree test passes, and `git diff --quiet <ref> -- .gitignore` passes |
| Section `review.rules_heading` | `rules.file` of the main checkout has the heading | `rules.file` of `<ref>` has the heading |

The paths end in `/`, so Git tests them as directories also when they do not exist. Each item gets one result:

- On the base branch: `ok`.
- In the working tree only: `not on base`, with the fix "merge the setup PR".
- In neither: step 4 adds it, and the result is `added`. An item that is in the working tree is never added again.

With `--config <file>`, the config item is that file. It is `ok` when it exists, because the run reads it with the same flag.

## Steps

1. **Title.** Run the Title step of [desktop.md](../ship-features/adapters/desktop.md) with the name `check <repo name>`.
2. **Config.** Without `--config` and without `.ship-features.yml` in the main checkout, first resolve `base.branch` with `gh repo view <host>/<repo> --json defaultBranchRef --jq .defaultBranchRef.name`, with `base.remote` `origin`, before any fetch. Then read the config:
   - With `--config`, or when the base branch has `.ship-features.yml`, run point 1 of [Preflight](../ship-features/SKILL.md#1-preflight).
   - When only the working tree has `.ship-features.yml`, read it as with `--config`.
   - When neither has it, add it as step 4 says, then read it as with `--config`.

   Skip the hammer check and the run directory of point 1. A config that the schema rejects is the row `config` with the key and the error, and the skill continues with each check that does not need the config.
3. **Checks.** Run each check of point 2 of [Preflight](../ship-features/SKILL.md#1-preflight), as with `--dry-run`. Each failure is a row, and the skill continues. Write no `models` and no `orchestrator`. The `state_dir` check of point 2 is the row of its setup item. Then run these checks:
   - **Setup items.** The tests of [Setup items](#setup-items) for each item.
   - **Rules sections.** `rules.file` on the base branch has a heading for each other section that the config names: `workflow`, `merge.user_items`, and `branch.rule` when it is a section name and not a pattern with `<`.
   - **Files.** `backlog.file` and `spec.commit_to` exist on the base branch when the config names them.
   - **Workflows.** Only for each key that the config sets. `ci.workflow` and `deploy.workflow` each match the name or the file name of one workflow of `gh workflow list --repo <host>/<repo> --json name,path`. The file of `ci.workflow` has a `push` trigger that runs for `base.branch` by its `branches` and `branches-ignore`, with no `paths` and no `paths-ignore`. Else the run waits after a merge for a push run that GitHub never starts. Name the cause in the row.
   - **Merge method.** `gh api --hostname <host> repos/<repo> --jq '{squash: .allow_squash_merge, merge: .allow_merge_commit, rebase: .allow_rebase_merge}'` has `true` for `merge.method`.
4. **Add.** Add each setup item with neither test passing, in the working tree. Never overwrite a file or a section that exists.
   - `.ship-features.yml`: write `base.branch` with the branch of step 2. Set `ci.workflow` only to the one workflow of `.github/workflows/` that passes the trigger check of step 3. Set `deploy.workflow` only to the one workflow that runs on `workflow_run` of that CI workflow with `completed` in `types`. When more than one workflow fits, or none fits, leave the key out and name the candidates in the report. Write no `sub_session.flags`, so the user chooses the permissions.
   - `.gitignore`: add the line `/<state_dir>/` or `/<review.history_dir>/` for each of these items.
   - `rules.file`: add [review-section.md](review-section.md) at the end of the file, with `{{review.rules_heading}}` filled. Create the file when it does not exist.
5. **Agent CLIs.** After step 4, so a rules file that step 4 created is in place. In the main checkout, `check review "<rules.file>" <review.flags.<reviewer agent> ...>` of the adapter of the reviewer passes. With the runner `cli`, `check sub "<rules.file>" <sub_session.flags.<main agent> ...>` of the adapter of the main agent passes too. With the runner `desktop`, step 3 already ran the check step of the runner.
6. **Report.** One message in `report.language`. First one table, with one row for each check and each setup item:

   | Item | Result | Fix |
   |---|---|---|
   | The check or the file | `ok`, `added`, `not on base` or `missing` | For `not on base` and `missing`, the exact command or setting that fixes it |

   A fix that only the user can make is exact, for example `gh auth login --hostname <host>`, `claude auth login`, `codex login`, or "Settings, General, Automatically delete head branches" on GitHub. A `missing` key of the config names the key and the line to add. With the runner `cli`, `sub_session.flags.<main agent>` is `missing` until the user sets it, and the fix links the permission flags of [adapters/README.md](../ship-features/adapters/README.md#permission-flags). Below the table, list each added file. Say that the user reviews these changes and commits them through the normal pull request flow of the project, because `ship-features` reads the config and `rules.file` from the base branch.

Done when the report has one row for each check of steps 3 and 5, and each added file is in the working tree and in the list.
