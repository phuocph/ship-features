---
name: check
description: Check what a repository needs to run ship-features, add the missing files that it can make, and report the rest.
argument-hint: "[--config <file>]"
disable-model-invocation: true
---

# Check

Arguments: `$ARGUMENTS`. When this line shows the literal text `$ARGUMENTS`, take the arguments from the message of the user.

Tell the user what this repository needs to run [ship-features](../ship-features/SKILL.md). Add each missing item that this skill can make, in the working tree only. Report each other item with its fix. Start no agent, make no worktree, write no run directory and no ledger, and run no probe. Commit nothing and push nothing.

[config.md](../ship-features/config.md) has each key and its default. `<host>` and `<repo>` are as **GitHub repository** of [State](../ship-features/SKILL.md#state) says.

## Steps

1. **Title.** Run the Title step of [desktop.md](../ship-features/adapters/desktop.md) with the name `check <repo name>`.
2. **Config.** Run point 1 of [Preflight](../ship-features/SKILL.md#1-preflight), with `--config <file>` when the call has it. Skip its hammer check and the run directory. When the main checkout and the base branch have no `.ship-features.yml`, add it as point 4 says, then read it from the working tree as with `--config`. A config that the schema rejects is the row `config` with the key and the error, and the skill continues with each check that does not need the config.
3. **Checks.** Run each check of point 2 of [Preflight](../ship-features/SKILL.md#1-preflight), as with `--dry-run`: each failure is a row, and the skill continues. Write no `models` and no `orchestrator`. Then run these checks:
   - **Rules sections.** `rules.file` on the base branch has a heading for each other section that the config names: `workflow`, `merge.user_items`, and `branch.rule` when it is a section name and not a pattern with `<`. Point 2 of Preflight checks `review.rules_heading`.
   - **Files.** `backlog.file` and `spec.commit_to` exist on the base branch when the config names them.
   - **Workflows.** `ci.workflow` and `deploy.workflow` each match the name or the file name of one workflow of `gh workflow list --repo <host>/<repo> --json name,path`.
   - **Merge method.** `gh api --hostname <host> repos/<repo> --jq '{squash: .allow_squash_merge, merge: .allow_merge_commit, rebase: .allow_rebase_merge}'` has `true` for `merge.method`.
   - **History directory.** `git check-ignore -q <review.history_dir>` passes in the main checkout.
   - **Agent CLIs.** `check review "<rules.file>" <review.flags.<review agent> ...>` of the review adapter passes in the main checkout. With the runner `cli`, `check sub "<rules.file>" <sub_session.flags.<main agent> ...>` of the main adapter passes too. With the runner `desktop`, point 2 of Preflight already ran the check step of the runner.
4. **Add.** Add each missing item of this list in the working tree. Never overwrite a file or a section that exists.
   - `.ship-features.yml`: copy [examples/minimal/.ship-features.yml](../../examples/minimal/.ship-features.yml) of the plugin. Set `base.branch` to the default branch of `gh repo view --repo <host>/<repo> --json defaultBranchRef`. Set `ci.workflow` to the workflow of `.github/workflows/` that runs on `push` to that branch, and `deploy.workflow` to a workflow that runs on `workflow_run` of that CI workflow and has `completed` in `types`. When more than one workflow fits, or none fits, leave the key out and name the candidates in the report.
   - `.gitignore`: add the line `/<state_dir>/`, and the line `/<review.history_dir>/`, when `git check-ignore -q` fails for that path.
   - `rules.file`: when the heading `review.rules_heading` is missing, add [review-section.md](review-section.md) at the end of the file, with `{{review.rules_heading}}` filled. Create the file when it does not exist.
5. **Report.** One message in `report.language`. First one table, with one row for each check and each added item:

   | Item | Result | Fix |
   |---|---|---|
   | The check or the file | `ok`, `added` or `missing` | For `missing`, the exact command or setting that fixes it |

   A fix that only the user can make is exact, for example `gh auth login --hostname <host>`, `claude auth login`, `codex login`, or "Settings, General, Automatically delete head branches" on GitHub. A `missing` key of the config names the key and the line to add. Below the table, list each added file. Say that the user reviews these changes and commits them through the normal pull request flow of the project, because `ship-features` reads the config and `rules.file` from the base branch.

Done when the report has one row for each check of point 3, and each added file is in the working tree and in the list.
