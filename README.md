# ship-features

Status: 0.1, not proven by a full run.

A plugin for Claude Code and Codex. It builds a list of slices of a product while the user is away. One orchestrator session starts one headless sub session for each slice, approves its plan, sends each pull request to a reviewer agent until it is approved, and can merge and wait for CI and deploy.

Two skills:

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

Call it with `/ship-features:ship-features <spec path or slice>` and `/ship-features:to-slice <request>`.

Codex:

```bash
codex plugin marketplace add https://github.com/phuocph/ship-features.git
```

```bash
codex plugin add ship-features@ship-features
```

Call it with `$ship-features:ship-features <spec path or slice>` and `$ship-features:to-slice <request>`.

**A run merges each approved pull request.** See [Config](#config) before the first run.

Each tool needs `git`, `gh` (signed in), `jq` and a POSIX `sh`. The reviewer agent can differ from the main agent, and then its CLI must be signed in too.

## Config

Add `.ship-features.yml` to the root of the repository and commit it. The smallest config gives a sub session the permissions to commit and push. [adapters/README.md](skills/ship-features/adapters/README.md#permission-flags) has a working value for each agent:

```yaml
sub_session:
  flags:
    <agent>: ["<flag>", "<value>"]
```

In a Claude Desktop chat, `sub_session.runner: desktop` makes each sub session a session of the app, which you can open and steer from the sidebar. It needs no flags. See [adapters/desktop.md](skills/ship-features/adapters/desktop.md).

[config.md](skills/ship-features/config.md) is the reference of each key. [examples/](examples/) has a minimal config and the config of a Rails project that deploys with Kamal.

**A run merges.** A run merges each approved pull request into the base branch. When the config has `deploy.workflow`, each merge also deploys. The first line of the preflight message says that the run merges and names `deploy.workflow`.

**The plugin deletes no branch.** Turn on "Automatically delete head branches" in the settings of the repository on GitHub, so GitHub deletes the branch of each merged pull request. Preflight says whether the setting is on.

## What a run sends to a model provider

Each sub session, review and probe is a call of an agent CLI, so its provider gets the content of that call:

- The text of each spec and each brief, with the settled decisions and the answers of the user.
- The files that the sub session reads or changes in its worktree, and the output of each command that it runs, for example test output and the values that a command prints.
- The diff of each pull request, the rules file, the comments of earlier review rounds and the files that the reviewer reads.
- In preflight, one probe sub session and one probe review of a diff of one line.

The run itself sends nothing else. The ledger, the logs and the reports stay in the state directory of the clone. `gh` sends the pull requests, comments and merges to GitHub.

## Status

0.1, not proven by a full run. "Not proven by a run" in [SKILL.md](skills/ship-features/SKILL.md) lists what no run has proven yet. [docs/spikes.md](docs/spikes.md) has the results of the checks of each agent CLI.

## License

MIT
