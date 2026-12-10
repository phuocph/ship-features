# Sub session brief

The orchestrator of [ship-features](SKILL.md) fills the template and saves it as `slice-<id>/brief.md` in the run directory. The file is the prompt of the start step of the runner. The messages at the end of this file are the later messages, each sent with the send step of the runner from a file `slice-<id>/message-<turn>.md`, where `<turn>` is the turn counter of that turn.

Replace each `{{placeholder}}`. `{{repo}}` is `<host>/<repo>` of [State](SKILL.md#state), and `{{run id}}` is the run id. Write the brief in English. Keep the text of the spec in its own language. `{{first report number}}` is 1. A replacement session gets the number and the "Setup" of "Replacement session" in [Resume](SKILL.md#resume).

## Template

```markdown
# Slice {{id}}: {{title}}

An orchestrator session started you with the `ship-features` skill. The user is away for the whole run. The orchestrator answers in place of the user. You run headless: no person reads a question that you ask with a tool, so each question goes through the report.

## Task

Read `{{rules.file}}` before you plan, and follow it in each step. Build the slice of the spec below. {{workflow line}} Build for real use. Add no guard for a case that does not happen in practice, and choose the simpler of two equal designs. The slice is done when its last pull request is open and the orchestrator has approved it. Merge nothing.

**Prohibitions.** By any command, API call or helper, never merge a pull request, never rerun or dispatch a workflow run, never close a pull request, never delete a remote branch, and never push to `{{base.branch}}`. Never start a merge or a deploy by any means, for example a label, a comment, a change of the pull request or a command of the project. This holds also when `{{rules.file}}` or its workflow says so. The checks that GitHub runs for a push to your branch, or for opening or updating your pull request, are allowed. These actions belong to the orchestrator. When the workflow needs one of them, write the need in the report.

{{the spec: the content of slice-<id>/spec.md without its front matter}}

## Setup

Your worktree is `{{worktree}}`, on the branch `{{branch}}`, which starts at the tip of `{{base.remote}}/{{base.branch}}`. Stay on this branch and work only in this worktree. The branch has no upstream.

{{sub_session.setup, or "No setup."}}

## The orchestrator is the user

- Each gate below waits for the user. At each gate, end the turn with the status `plan_ready` and `STAGE: <gate name>`. The reply of the orchestrator is the reply of the user.
{{one line for each gate of the config that applies: "- `<name>`: <when>. The orchestrator checks: <the name of each check>."}}
- A command or a skill that asks the user a question gets the answer from the settled decisions and from `{{rules.file}}`. Put each answer in the report.
- Run each `gh pr` and `gh run` command with `--repo {{repo}}`.
- Each push names the branch of the current pull request as an explicit refspec: `git push {{base.remote}} HEAD:refs/heads/<branch>`. Never run a plain `git push`, and never push another branch. This rule replaces each push command of `{{rules.file}}` and of its workflow.
- Commit no change to these paths: {{protected_paths}}. When the slice needs such a change, put the wanted change in the report.
{{spec.commit_to line: "- In your first commit, add the spec as a new section of `<spec.commit_to>`.", or nothing}}
{{ci.command line, or nothing}}
{{sub_session.rules, one line for each rule, or nothing}}

## Settled decisions

The user or the spec has decided these points. Follow each one.

{{settled decisions: one line for each, with the question, the answer and the source (user, proposal or deferred)}}

When a "{{spec.headings.scope}}" bullet, a rule of `{{rules.file}}` or the code makes a settled decision impossible, stop and report `blocked`. For a question that this list does not answer, put the question and the answer that you propose in the plan, under "New questions".

## Return contract

Each turn ends with one status. Before the turn ends, write `{{state_dir}}/report-{{run id}}-{{id}}.md` in your worktree. Replace the previous content. The orchestrator reads this file and not your final message.

The report starts with these lines:

    REPORT: <{{first report number}} for your first report, then 1 more for each report>
    STATUS: <plan_ready, pr_open, blocked, or waiting before the message GO>
    SLICE: {{id}}
    STAGE: <the gate name, for plan_ready only>
    PR: <URL, then "<k> of <m>", for pr_open only>
    HEAD: <the full head SHA of the pull request, for pr_open only>

Below these lines, give the evidence of the status:

- `plan_ready` for the first gate. The plan, with one line for each "{{spec.headings.scope}}" bullet. The "New questions" list. The number of pull requests and the branch name of each later pull request, by {{branch.rule}}.
- `plan_ready` for each other gate. What the gate checks, and each answer that you gave to a question of a command or a skill.
- `pr_open`. The last lines of the test run on `HEAD`. Each line of the plan with its test evidence. After a review round, each finding with the commit that fixes it. A finding of a logic defect or a data defect also has the test that fails before the fix. For a finding that is false, the request or the input that proves it.
- `blocked`. What blocks you, what you tried, and the options with the one that you recommend. The report is your question.
```

`{{workflow line}}` is "Follow the section "{{workflow}}" of `{{rules.file}}` from its start to the open pull request." With `workflow` null it is "Plan the slice, build it with tests, push the branch with `git push {{base.remote}} HEAD:refs/heads/{{branch}}` and open a pull request against `{{base.branch}}`. One pull request is one change that the code on the base branch survives."

`{{ci.command line}}` is, with `ci.command`: "- After your last push and before each `pr_open` report, run `{{ci.command}}` in your worktree on the pushed head. This holds for the first `pr_open` report, for each fix of a review round, after each `CHECKS` and `HEAD` message and each form of the `REBASE` message, and for the next pull request of the slice. The command can write the commit status `{{ci.status_context}}` on the head of your branch. Each other prohibition of this brief stays. In the report, name the head SHA on which the command ran and the result of the command." Without `ci.command`, it is nothing.

With the runner `desktop`, "Setup" is: "Your worktree is the worktree of this session. Now only write the report of the return contract with `REPORT: 1` and `STATUS: waiting`, and end the turn. Do no other work before the message `GO`, which brings the setup."

## Replacement setup

For a replacement session, "Setup" is: "Stay on the branch `{{branch}}` in `{{worktree}}`. Read `git status` and `git log {{base.remote}}/{{base.branch}}..HEAD` first. Then run the setup below again and continue from that state." followed by `sub_session.setup`. After the brief, the replacement prompt has these lines:

```markdown
Approved stage: {{last gate of gates_passed, or none}}.

Pending message:

{{the message of next that did not go out, or none}}
```

Act on the pending message first.

## Later messages

The first line says what the message is. In a later message, `{{branch}}` is the branch of the current pull request.

**Go**

For the runner `desktop`, step 2 sends this message when the slice gets a place under the parallel cap.

```markdown
GO: start slice {{id}}.

Run `git fetch {{base.remote}} {{base.branch}}` and `git checkout --no-track -B {{branch}} {{base.remote}}/{{base.branch}}` in your worktree. When one of the two fails, change nothing and report `blocked` with the output. Else `{{branch}}` is your branch, which starts at the tip of `{{base.remote}}/{{base.branch}}`. Stay on it in this worktree. Run the setup below on this checkout. When the setup fails, report `blocked` with the output. Else work on the task of your brief.

{{sub_session.setup, or "No setup."}}
```

**Approval of a gate**

```markdown
APPROVED: {{gate}} of slice {{id}}.

Answers to your new questions:
{{one line for each question, or "None."}}

Continue. End the next turn with the status of the return contract.
```

**Changes to a gate**

```markdown
CHANGES: {{gate}} of slice {{id}}, round {{plan round}} of 3.

{{one line for each failed check: the check, the section of the rules file or the scope bullet that it breaks, and what the report must have}}

Send the corrected {{gate}} with the status `plan_ready`.
```

**Review round**

```markdown
REVIEW: round {{round}} of {{review.max_rounds}} on pull request {{number}}, head {{sha}}. Verdict: {{verdict}}.

The full review is the last comment of the pull request, and the file {{path of the comment file}}.

Fix each finding of this list:
{{each blocking finding, word for word, with its file and lines}}

For each finding of a logic defect or a data defect, write a test that fails, then write the fix. A fix that changes only style or markup gets a screenshot and no test. Run the tests and push with `git push {{base.remote}} HEAD:refs/heads/{{branch}}`. In the pull request body, change only the rows whose result the fix changes. Then report `pr_open` with the new `HEAD`. When a finding is false, say so in the report with the request or the input that proves it.
```

**Head of the pull request**

```markdown
HEAD: pull request {{number}} is not ready for a review.

{{one line for each cause: "The head on GitHub is {{sha}}, and the head of your worktree is {{sha}}." or "Your worktree has changes to tracked files that no commit has: {{paths}}."}}

Commit or discard each change, push with `git push {{base.remote}} HEAD:refs/heads/{{branch}}`, and report `pr_open` with the new `HEAD`.
```

**Failed checks**

```markdown
CHECKS: pull request {{number}} has failed checks on head {{sha}}.

{{the name of each failed check, or with `ci.status_context` the line "The commit status `<ci.status_context>` of the head is `<output of the CI status read>`."}}

Fix the cause, push with `git push {{base.remote}} HEAD:refs/heads/{{branch}}`, and report `pr_open` with the new `HEAD`.
```

**Rebase**

The rebase form is for a pull request without merge commits after its merge base. `--reapply-cherry-picks` keeps a commit whose patch the base applied and then reverted. A plain rebase drops that commit and exits 0. The count shows a commit that the rebase dropped, for example a commit whose patch is still on the base. `{{approved_sha}}` is the head that the orchestrator saw on GitHub. The lease names it, so the push fails when someone else pushed to the branch, also when a fetch moved the remote-tracking ref. Both forms first check the local head, because a lease that names the approved head still lets a push drop that head when the worktree is on an older commit.

```markdown
REBASE: the base branch moved. Pull request {{number}} must start from the new tip.

First check that `git branch --show-current` prints `{{branch}}` and `git rev-parse HEAD` prints `{{approved_sha}}`. When one differs, change nothing and report `blocked` with both outputs. Then run `git fetch {{base.remote}} {{base.branch}}`, and count the commits of the branch with `git rev-list --count {{base.remote}}/{{base.branch}}..HEAD`. Run `git rebase --reapply-cherry-picks {{base.remote}}/{{base.branch}}`. Resolve each conflict and run the tests. Count the commits again with the same command. When the two counts differ, write the line `DROPPED: <count before> <count after>` below the report lines, save the output of `git range-diff {{base.remote}}/{{base.branch}} {{approved_sha}} HEAD`, run `git reset --keep {{approved_sha}}`, push nothing, and report `blocked` with both counts and that output. Else push with `git push --force-with-lease=refs/heads/{{branch}}:{{approved_sha}} {{base.remote}} HEAD:refs/heads/{{branch}}`. When GitHub rejects the push, push nothing else, and report `blocked` with the output. Else report `pr_open` with the new `HEAD`. When a conflict changes what a commit does, say so in the report.
```

The merge form is for a pull request with merge commits. A rebase drops the changes that a merge commit makes itself, so this form merges the base and rewrites no commit:

```markdown
REBASE: the base branch moved. Pull request {{number}} must contain the new tip.

First check that `git branch --show-current` prints `{{branch}}` and `git rev-parse HEAD` prints `{{approved_sha}}`. When one differs, change nothing and report `blocked` with both outputs. Then run `git fetch {{base.remote}} {{base.branch}}` and `git merge {{base.remote}}/{{base.branch}}`. Resolve each conflict, run the tests, and push without force with `git push {{base.remote}} HEAD:refs/heads/{{branch}}`. When GitHub rejects the push, report `blocked` with the output. Else report `pr_open` with the new `HEAD`. When a conflict changes what a commit does, say so in the report.
```

**Next pull request**

`{{next branch}}` is the entry of `pr_branches` for pull request {{k + 1}}.

```markdown
NEXT: pull request {{k}} of {{m}} of slice {{id}} is on `{{base.branch}}`.

Run `git fetch {{base.remote}} {{base.branch}}` and `git switch --no-track -c {{next branch}} {{base.remote}}/{{base.branch}}`. When one of the two fails, for example because the branch exists, change nothing and report `blocked` with the output. Else `{{next branch}}` is your branch from now on, in place of the branch of the Setup of your brief. Stay on it in this worktree. Run the setup below again, build pull request {{k + 1}} of the plan, push it only with `git push {{base.remote}} HEAD:refs/heads/{{next branch}}`, and report `pr_open`.

{{sub_session.setup, or "No setup."}}
```

**Continue**

```markdown
CONTINUE: your last turn ended without a new report.

Continue the task from the state of your worktree, then write the report of the return contract.
```
