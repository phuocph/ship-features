# AGENTS.md

Guidance for AI coding agents that work in this repository.

## Project

This repository is the `ship-features` plugin for Claude Code and Codex. It has three skills in `skills/`:

- `ship-features` builds slices of a product while the user is away. One orchestrator session starts one sub session for each slice, reviews each pull request with a second agent, and merges what passes, unless the call has `--no-merge`.
- `to-slice` writes the spec files that `ship-features` reads.
- `check` tells a repository what it needs to run `ship-features`.

Most of the plugin is text that an agent follows. The rest is POSIX shell scripts, JSON schemas and `jq` filters.

| Path | Content |
|---|---|
| `skills/ship-features/SKILL.md` | The steps of a run: preflight, start, gates, review, merge, resume |
| `skills/ship-features/config.md` | Each key of `.ship-features.yml` and its default |
| `skills/ship-features/deploy.md` | The merge gate, the waits after a merge, hammer mode and the migration guard |
| `skills/ship-features/review.md` | The review loop |
| `skills/ship-features/session-brief.md` | The brief and the messages that a sub session gets |
| `skills/ship-features/ledger.md` | The state directory, the ledger fields, the status values and the pause and park reasons |
| `skills/ship-features/schemas/` | The JSON schemas of the config, the ledger and the review output |
| `skills/ship-features/adapters/` | One shell adapter for each agent CLI, the contract in `README.md`, and the desktop runner in `desktop.md` |
| `skills/ship-features/scripts/wait.sh` | The wait for a turn, a review or a probe |
| `tests/` | The shell tests and the fixtures |
| `examples/` | Example configs. CI checks each one against the config schema |
| `docs/spikes.md` | The checks of each agent CLI that passed |

## Commands

| Task | Command |
|---|---|
| Run the tests | `sh tests/run.sh` |
| Lint the shell scripts | `uvx --from shellcheck-py==0.10.0.1 shellcheck -s sh skills/ship-features/scripts/*.sh skills/ship-features/adapters/*.sh tests/*.sh` |
| Check the example configs | `uvx check-jsonschema==0.33.0 --schemafile skills/ship-features/schemas/config.schema.json examples/*/.ship-features.yml .ship-features.yml` |
| Check the fixture ledger | `uvx check-jsonschema==0.33.0 --schemafile skills/ship-features/schemas/run.schema.json tests/fixtures/run.json` |
| Check the fixture review | `uvx check-jsonschema==0.33.0 --schemafile skills/ship-features/schemas/review.schema.json tests/fixtures/review.json` |
| Validate the plugin manifest | `claude plugin validate --strict .` |

`.github/workflows/ci.yml` runs these checks, and also checks each invalid fixture in `tests/fixtures/invalid/` and each case of `tests/fixtures/run-cases.txt`. Run the step "Invalid fixtures" of that file when you change a schema or a fixture.

## Rules

- This repository is public. Write no name, path, secret or content of a private project into a file, a commit or a pull request. Describe a case of a project in general words, for example "a repository that deploys from the machine".
- Write each skill file in simple English. Use short sentences with one fact each, and common words. Put each file, key, command and value in backticks.
- A file says what to do. It repeats no rule of another file. It links to the file that has the rule.
- Each name that one file uses exists in the file that defines it. A config key is in `config.md` and `config.schema.json`. A ledger field is in `ledger.md` and `run.schema.json`. A status, a pause reason or a park reason is in the tables of `ledger.md`.
- A config of the last released version stays valid. A ledger of the last released version continues after an update, because Resume fills each default that it does not have.
- Shell scripts are POSIX `sh` and pass `shellcheck -s sh`. Each path in a command is in double quotes. Text that a script passes on, such as a notice, is an argument and never shell source.
- A rule that a script or a `jq` filter implements has a test in `tests/`. A schema rule has an invalid fixture that the schema rejects with the expected error. `tests/deploy_test.sh` shows how a test reads a `jq` filter from a Markdown file.
- A change that a user of the plugin sees gets an entry in `CHANGELOG.md`, under the version of `.claude-plugin/plugin.json`. Raise the version only when the spec of the slice says so.
- Update `README.md` and `examples/` when a change adds or changes a config key that a user sets.

## Workflow

A sub session of `ship-features` follows these steps from start to pull request.

1. Read the spec of the slice, and each file that its "Evidence" names. Read the files that the change touches on `origin/main`.
2. Write the plan. Each "Scope" bullet is one line of the plan. Each line names the files that change and the test or the check that proves it.
3. Make the change. Keep each file of [Rules](#rules) in agreement.
4. Run each command of [Commands](#commands). Each one passes.
5. Commit and push the branch. Open the pull request with `gh pr create`. The title is one imperative sentence. The body has one paragraph about the change and why it is needed, then the section `## Change` with one bullet for each file or group of files, then the section `## Check` with each check that you ran and its result.

## Branch names

Name a branch `<type>/<short-description>`. Write the description in lowercase ASCII with hyphens, in 2 to 4 words. The types are `feature` for new behavior of a skill, `fix` for a defect, `docs` for documentation only, and `chore` for other work, such as CI, the version and the config of this repository.

## User items

The user decides these items before a merge:

- A change to `AGENTS.md`, `.ship-features.yml` or `.github/workflows/`.
- A config or a ledger of the last released version that the change makes invalid.
- A change to the flags that give a sub session or a reviewer its permissions.
- A new tool that a user of the plugin must install.

## Review guidelines

- Report a defect only when an input gives a wrong result: wrong or lost data, a security hole, a crash, or a behavior that the change did not intend.
- Each finding names that input, and the file and the lines of the cause.
- Report only cases that happen in real use. Real use is one user, a usual repository, usual GitHub settings and usual agent CLIs. A case that needs an unusual setup or a very rare timing is not a finding.
- A change of behavior without a test that proves it is a finding, when a script, a `jq` filter or a schema implements the behavior.
- Report style only when a rule of this file names it.

Give each finding a priority:

| Priority | A finding has this priority when |
|---|---|
| P0 | A run merges a pull request that did not pass the merge gate, merges or deploys twice, deploys a commit that the run did not approve, loses the state of a run, or shows a secret or private content |
| P1 | In real use, a run stops, parks or waits where it must continue, or continues where it must stop. Or a config or a ledger of the last released version becomes invalid. Or two files of the plugin give opposite rules for the same case |
| P2 | A rule of this file is broken, and no run gets a wrong result in real use |
| P3 | The same behavior has a shorter or clearer form |

Check each file of the diff for these cases:

- **Actions on GitHub.** A merge, a rerun or a deploy runs only after each read that guards it passes. A read that fails or gives nothing is a stop, never a pass. A second try of the same action changes nothing.
- **Crash and Resume.** A process can stop at any line. The ledger names each action before it starts. Resume reads the outcome from GitHub, and repairs no state on its own. A stop alone is a case of real use. A stop together with a second unusual event, for example a read that fails or a flag that changes at the next call, is not a finding.
- **Agreement.** Each key, field, status and reason that the diff names exists in the file that defines it, with the same meaning.
- **Shell.** A path with a space, a quotation mark or a `$` in a notice gives the same result as a plain path or text. Each script keeps the exit codes of the adapter contract.
- **Secrets.** The orchestrator runs a command of the config as the config gives it. It reads, prints and copies no file that the command reads.
