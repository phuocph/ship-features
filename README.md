# ship-features

Status: 0.4, not proven by a full run.

A plugin for Claude Code and Codex. It builds a list of slices of a product while the user is away. One orchestrator session starts one headless sub session for each slice, approves its plan, sends each pull request to a reviewer agent until it is approved, and can merge and wait for CI and deploy.

Three skills:

- `check` tells a repository what it needs for the plugin, adds the files that it can make, and reports the rest.
- `to-slice` turns a request into spec files, one for each slice.
- `ship-features` builds the slices of these specs.

## Install

Claude Code:

```bash
claude plugin marketplace add phuocph/ship-features
```

```bash
claude plugin install ship-features@ship-features
```

Call it with `/ship-features:check`, `/ship-features:ship-features <spec path or slice>` and `/ship-features:to-slice <request>`.

Codex:

```bash
codex plugin marketplace add https://github.com/phuocph/ship-features.git
```

```bash
codex plugin add ship-features@ship-features
```

Call it with `$ship-features:check`, `$ship-features:ship-features <spec path or slice>` and `$ship-features:to-slice <request>`.

**A run merges each approved pull request, unless the call has `--no-merge`.** See [Config](#config) before the first run.

Each tool needs `git`, `gh` (signed in), `jq` and a POSIX `sh`. The reviewer agent can differ from the main agent, and then its CLI must be signed in too. Set it with `review.agent` of the config, or with `--review-agent` for one call.

## What a project needs

Run `check` first. It checks each item of this list, adds `.ship-features.yml`, the `.gitignore` lines and the review section of `rules.file` when they are missing, and reports the rest with the fix. The config that it adds has no permission flags, so with the runner `cli` you add `sub_session.flags`. It commits nothing. `check --full` also reads the code, the docs, the scripts and the workflows of the project. It drafts the config keys and the missing sections of `rules.file` for the project, and lists what each existing section does not cover. Run it again while the setup pull request is open, and it reports each item that is not on the base branch yet.

- `git`, `gh` signed in to the host of the repository, `jq` and a POSIX `sh`.
- `.ship-features.yml` on the base branch, valid by the schema.
- Git ignores `state_dir` and `review.history_dir`.
- `rules.file` on the base branch has the section `review.rules_heading`, and each other section that the config names.
- `backlog.file` and `spec.commit_to` exist on the base branch when the config names them.
- The repository allows `merge.method`.
- `ci.workflow` and `deploy.workflow` are optional. When the config sets one, it names a workflow of the repository, and `ci.workflow` runs on each push to the base branch with no path filter. With `ci.workflow`, `deploy.workflow` runs on `workflow_run` after it. Without `ci.workflow`, `deploy.workflow` runs on each push to the base branch, and the run finds the deploy of a merge by the merge commit. `check` never writes `deploy.workflow`. It names each workflow that runs on `workflow_run` as a candidate, and you set the key. Without `ci.workflow`, a merge has no CI wait. Without `deploy.workflow` and `deploy.command`, a run has no deploy wait and no hammer mode.
- `ci.command` and `ci.status_context` are optional, and come together. Use them when CI runs on the machine, for example when GitHub Actions has no minutes left. The sub session runs `ci.command` on each pushed head, and the command writes a commit status with the context `ci.status_context`, for example `bin/ci` that ends with `gh signoff --commit "$(git rev-parse HEAD)"`. The branch of a sub session has no upstream, so a plain `gh signoff` cannot verify the push with the default `push.default=simple` of Git, and writes no status. The merge gate then reads that status in place of the checks of the pull request. `ci.status_context` needs `ci.workflow` null. A commit status is a convention that GitHub does not enforce without branch protection.
- `deploy.command` and `deploy.version_command` are optional, and come together. Use them when you deploy from the machine, for example `bin/kamal deploy` and `bin/kamal app version -q`. After each merge, the run runs `deploy.command` in a new worktree at the merge commit, with the time limit `deploy.limit_minutes`. `deploy.version_command` runs in the main checkout and prints the SHA of the commit that production runs, and nothing more on stdout. The machine needs the access of the deploy tool, for example SSH to the servers. See the [deploy check](skills/ship-features/deploy.md#deploy-state) for the production rules. `deploy.command` needs `deploy.workflow` null.
- The CLI of the reviewer is signed in. With the runner `cli`, the CLI of the sub session is signed in too. With the runner `desktop`, the chat is a Claude Desktop chat.
- Each command of `preflight.commands` passes.

## Config

Add `.ship-features.yml` to the root of the repository and commit it. The smallest config gives a sub session the permissions to commit and push. [adapters/README.md](skills/ship-features/adapters/README.md#permission-flags) has a working value for each agent:

```yaml
sub_session:
  flags:
    <agent>: ["<flag>", "<value>"]
```

In a Claude Desktop chat, `sub_session.runner: desktop` makes each sub session a session of the app, which you can open and steer from the sidebar. It needs no flags. See [adapters/desktop.md](skills/ship-features/adapters/desktop.md).

`sub_session.runner: auto` chooses the runner from the main agent, and needs `sub_session.flags.<agent>` whenever it chooses `cli`. See [config.md](skills/ship-features/config.md#runner).

[config.md](skills/ship-features/config.md) is the reference of each key. [examples/](examples/) has a minimal config, the config of a Rails project that deploys with Kamal, a config with CI on the machine and a deploy workflow, and a config with CI and deploy on the machine.

**A run merges.** A run merges each approved pull request into the base branch, unless the call has `--no-merge`. When the config has `deploy.workflow` or `deploy.command`, each merge also deploys. The first line of the preflight message says that the run merges and names `deploy.workflow` or `deploy.command`. Without them, the run deploys nothing. The final report names each merge and the tip of the base, and says whether that tip is ready for you to deploy.

**A run with `--no-merge` merges nothing.** It leaves each approved pull request open, and the first line of the preflight message says so. The choice holds for that run, also after a Resume. To continue, merge a pull request by hand and call the skill with `--run <run id>`, or call it with `--run <run id> --merge` and the run merges each approved pull request.

**A run with `--no-deploy` runs no `deploy.command`.** It merges each approved pull request and deploys nothing, and the first line of the preflight message says so. Preflight and the merge gate skip `deploy.version_command`. A Resume with only CI left skips it too. For a deploy already in progress or a failed deploy that still holds the merge lock, see [Deploy by command](skills/ship-features/deploy.md#deploy-by-command). The final report names each merge and the tip of the base, and says whether that tip is ready to deploy. When the report says that the tip is ready to deploy, run `deploy.command` in a checkout of that tip. The choice holds for that run, also after a Resume. `--run <run id> --deploy` turns the deploy on again for each later merge, and deploys no merge that the run finished without a deploy. The flag stops a call whose config has `deploy.workflow`, because GitHub starts that workflow after each merge. It also stops a call with `--hammer`.

**Merge an existing pull request with `--merge-pr <number>`.** The skill reviews one pull request, then uses the shared merge lock and deploy steps. Use `--no-review` if you already reviewed its head. When configured local CI is due, it runs in a worktree prepared with `sub_session.setup`. See [Merge one pull request](skills/ship-features/merge-pr.md).

**The plugin deletes no branch.** Turn on "Automatically delete head branches" in the settings of the repository on GitHub, so GitHub deletes the branch of each merged pull request. Preflight says whether the setting is on.

## What a run sends to a model provider

Each sub session, review and probe is a call of an agent CLI, so its provider gets the content of that call:

- The text of each spec and each brief, with the settled decisions and the answers of the user.
- The files that the sub session reads or changes in its worktree, and the output of each command that it runs, for example test output and the values that a command prints.
- The diff of each pull request, the rules file, the comments of earlier review rounds and the files that the reviewer reads.
- In preflight, one probe sub session and one probe review of a diff of one line.

The run itself sends nothing else. The ledger, the logs and the reports stay in the state directory of the clone. `gh` sends the pull requests, comments and merges to GitHub.

## Status

0.4, not proven by a full run. "Not proven by a run" in [SKILL.md](skills/ship-features/SKILL.md) lists what no run has proven yet. [docs/spikes.md](docs/spikes.md) has the results of the checks of each agent CLI.

## License

MIT
