# Merge one pull request

Use this path for a new call with `--merge-pr <number>`.

## Arguments

Check these arguments before any write, including `git fetch` and the creation of a run directory. Take each flag and its value from the [skill arguments](SKILL.md#ship-features). Pass one JSON object on stdin. `merge_pr` lists the values of `--merge-pr`, with `null` for a missing value. `flags` lists the flag names. `inputs` lists the positional spec files or backlog references.

```bash
jq -c '
  if .merge_pr == [] then
    if .flags | index("--no-review") then
      {error: "--no-review needs --merge-pr"}
    else {mode: "normal"} end
  else
    ([.flags[] | select(. == "--run" or . == "--no-merge" or . == "--hammer")] + .inputs) as $conflicts
    | if $conflicts != [] then
        {error: "--merge-pr cannot be used with", conflicts: $conflicts}
      elif (.merge_pr | length != 1) or (.merge_pr[0] | if type == "string" then test("^[1-9][0-9]*$") else false end | not) then
        {error: "--merge-pr needs one positive pull request number"}
      else
        {mode: "pull-request", number: .merge_pr[0], review: (.flags | index("--no-review") | not)}
      end
  end'
```

On `error`, stop and give the error and each conflict to the user. On `normal`, return to the skill.

## Start

1. **Config and tools.** Use [Preflight](SKILL.md#1-preflight), points 1 and 2, through config and tool checks. Create the run directory at point 3 below. Skip sub session runner and permission checks. Check `review.rules_heading` only at point 4 and only when a review is due. Resolve an unused `auto` runner to `cli` in the ledger. Leave the deploy check for the merge gate. It guards a new merge. Apply the usual deploy flags and `--config`.
2. **Read the pull request.** Run `gh pr view <number> --json number,url,title,state,baseRefName,headRefName,headRefOid,isDraft,autoMergeRequest,mergeCommit`. Require the requested number, the pull request URL of the configured repo and a known state. For `OPEN`, require the branch and a full head SHA. Stop on a failed read. Read [Pull request membership](ledger.md#pull-request-membership) before creating the run. When it finds a match, stop and give each matching run id.
3. **Ledger.** Use [State](SKILL.md#state) and the required fields of [the ledger](ledger.md). Give the single entry the id `pr-<number>`. Set `spec` to `null`, `source` to `pull-request`, `status` to `reviewing`, and `owner` to `orchestrator`. Use the pull request title, branch, number and URL. The only item of `pr_branches` is the pull request branch. The only item of `prs` is that pull request. Put the entry id alone in `order` and `requested`. Set dependencies, answers and gates passed to empty lists. Leave the session id, worktree and out prefix null, and turn and review counters at zero. Use the orchestrator role and the reviewer role of [Roles](SKILL.md#roles). Leave the unused sub session role unconfirmed. With `--dry-run`, use **Dry run** below and stop.
   - For `OPEN`, write the head from point 2 in the next action. With review, use `Review pull request <number> at <head>`. With `--no-review`, put the SHA in `approved_sha`, keep `reviewed_sha` and `verdict` null, and use `Prepare the worktree for the merge gate at <head>`.
   - For `MERGED`, write `After the merge: check production for already merged pull request <number>` in `next`. Go to [After the merge](deploy.md#after-the-merge). No review or pre-merge worktree is due.
   - For `CLOSED`, write `closed: true` and use [Stop without merging](#stop-without-merging) with `pr_closed`.
4. **Open pull request.** Before the review or worktree, apply the base, draft and auto-merge guards of **Pull request** in the [merge gate](deploy.md#merge-gate). For a real review, check `review.rules_heading` on the base and run the reviewer part of [Probes](SKILL.md#probes) with its worktree and removal. Skip the sub session probe. Send the run id and Resume command by [Preflight](SKILL.md#1-preflight), point 8. Name this pull request, the reviewer or `--no-review`, and the deploy mode in the notice. Prepare the [worktree](#worktree) on the saved head. With review, go to [Review](review.md#review-loop). With `--no-review`, go to the [merge gate](deploy.md#merge-gate).

**Dry run.** Use [Dry run](SKILL.md#dry-run) for the checks, reviewer probe with the fake adapter when a review is due, and result. Write only `dry-run.json` for the ledger. Show the pull request state, any refusal, whether a review would run, and the merge and deploy modes. A failed pull request read gives no entry and stops the dry run with that error.

## Worktree

Use the path `<main checkout>/<worktree_dir>/<run id>-<id>` and local branch `ship-features-pr-<run id>`. Write the absolute worktree path and the checkout action with its expected SHA to the ledger before the first call. Keep the same path for the review and rebase.

```bash
sh "<skill>/scripts/merge-pr.sh" checkout "<main checkout>" "<worktree>" "<local branch>" "<base.remote>" "<number>" "<head>"
```

The helper fetches the GitHub pull request head ref. It verifies the full SHA and creates the worktree on the run's branch. Check the fresh PR head before a review launch or a retry of checkout. On a changed head or inaccessible checkout, use [Stop without merging](#stop-without-merging). When a saved checkout exists, reuse it only with the run's branch and the expected SHA. Keep the worktree until the entry stops or finishes.

## Rebase

Only **Base** of the [merge gate](deploy.md#merge-gate) sends an open pull request here. Keep the lock throughout. Use the tip read by **Base**. Use the entry's worktree at `approved_sha`.

1. **Source.** Read `gh api --hostname <host> "repos/<repo>/pulls/<number>"`. Require an open pull request with the same base, head branch and head SHA as the gate. Get the source repository from `.head.repo.full_name` and the source ref from `refs/heads/<head.ref>`. A missing source or denied access stops the call. For a source in the base repo, use the Git endpoint of `base.remote` for that repo. For a fork, use its Git URL from this read, on the same host, using the protocol of the configured remote. Verify the endpoint names the source repository. The same-repo branch needs the usual push permission. A failed read of GitHub pauses as [GitHub reads](deploy.md#merge-deploy-and-hammer-mode) says.
2. **Prepare.** Record the local rebase in `next` before calling the helper. With a conflict, a changed patch, or a helper failure, use [Stop without merging](#stop-without-merging) with its result. The helper compares the patches before a push is due.

   ```bash
   sh "<skill>/scripts/merge-pr.sh" prepare "<worktree>" "<tip>" "<approved_sha>"
   ```

   On `ready`, write its `old_base` to `base_sha`. Write `rebase` with its candidate `head`, the pinned `tip`, `source_repo`, `source_ref` and `published: false`. In the same ledger write, put the publish action in `next`. Keep `approved_sha` at the old head.
3. **Publish.** Read the pull request from GitHub again. If it merged, use [After the merge](deploy.md#after-the-merge). If it closed, use [Stop without merging](#stop-without-merging) with `pr_closed`. For an open PR, compare the source repo and ref to the record. A change ends the call. Apply the base, draft and auto-merge guards of **Pull request** again. Use the [publish decision](#publish-decision) with its head. On `push`, obtain the source endpoint as in **Source** and call the helper:

   ```bash
   sh "<skill>/scripts/merge-pr.sh" push "<worktree>" "<source endpoint>" "<source_ref>" "<approved_sha>" "<rebase.head>"
   ```

   Read GitHub after the push, also on a push failure. When GitHub first shows the candidate on the same source repo and ref, set `published: true` and advance to **Verify** in one ledger write. A third head ends the call. With a rejected push and the old head still on GitHub, stop and report the push failure. With a successful push whose outcome GitHub cannot confirm, stop with `github_unreadable` and keep the saved publish action for Resume. Never update a different ref or replace the lease.
4. **Verify.** Write `Verify the rebase of pull request <number> at <rebase.head>` in `next`. Keep a more specific CI action on Resume. Require GitHub to show the candidate on the recorded source repo and ref each time you enter this point. Apply the same state and guard reads as **Publish**. Use [Local CI](#local-ci) when configured. Use **Checks** of the [merge gate](deploy.md#merge-gate) on the candidate in place of `approved_sha`, including a fresh read of its commit status for configured CI. If GitHub checks are pending, use its wait and repeat this point. Use [Stop without merging](#stop-without-merging) for a failed check. When checks pass, read the head and source again. Compare the same ranges on the pushed head:

   ```bash
   sh "<skill>/scripts/merge-pr.sh" compare "<worktree>" "<base_sha>" "<rebase.tip>" "<approved_sha>" "<rebase.head>"
   ```

   Only when the head still matches and the helper gives `unchanged`, write `rebase.head` to `approved_sha`. Clear `base_sha` and `rebase`. In the same write, set `next` to the merge gate. Run the gate from its start and keep the lock.

### Publish decision

For a saved rebase, set `<live head>` to the SHA from the open pull request after the source and guard reads pass. Set `<old head>` to `approved_sha`, `<candidate>` to `rebase.head` and `<published>` to `rebase.published`.

```bash
jq -nr --arg live "<live head>" --arg old "<old head>" --arg candidate "<candidate>" --argjson published "<published>" '
  if $live == $candidate then "verify"
  elif $live == $old and ($published | not) then "push"
  else "head_changed"
  end'
```

On `verify`, the push is already visible. Record `published: true` and continue to **Verify**. On `head_changed`, use [Stop without merging](#stop-without-merging).

## Local CI

For a new rebased head with `ci.command`, set the worktree upstream to the exact published branch. The helper fetches that ref and checks that the worktree head and the tracking ref equal the candidate.

```bash
sh "<skill>/scripts/merge-pr.sh" track "<worktree>" "<source endpoint>" "<source_ref>" "<rebase.head>"
```

Record the CI action for the candidate in `next` before running the command. Use `slice-<id>/ci-<rebase.head>.log` in the run directory for its log. The exit file uses the same prefix with `.exit`.

```bash
ci_command=$(jq -er .config.ci.command "<run directory>/run.json") || exit 1
code=0
(cd "<worktree>" && sh -c "$ci_command") >> "<CI log>" 2>&1 || code=$?
printf '%s\n' "$code" > "<CI exit>.tmp" && mv "<CI exit>.tmp" "<CI exit>" || exit 1
exit "$code"
```

An exit other than 0 ends the call. Read back the candidate's `ci.status_context` by **Checks**. A status from the old head cannot pass. On Resume of a published candidate, verify the same head and read the exit file first. If it exists, use its result. Without an exit file, read the status of the candidate. Continue to **Checks** on `success`. Report `failure` or `error`. With `pending` or `missing` after the previous session stopped, finish CI on the verified candidate.

## Stop without merging

Record the reason and the next action before releasing a held lock by [Merge lock](deploy.md#merge-lock). Use `needs_user` for a terminal refusal, or the park reason named by the shared step. Park the entry, then finish and report by [step 7](SKILL.md#7-continue-or-stop). Give the pull request URL and the reason. For a rejected review, include the findings and any explanation that stopped approval. For an external head change, include the expected and observed heads. A terminal open pull request tells the user to fix the cause and call `--merge-pr <number>` again.

A failed read that the common step records as a pause keeps its saved continuation. Release a pre-merge lock when the step has stopped and no merge was attempted. A recorded merge with an unknown result, or a post-merge wait or repair, keeps the lock by [After the merge](deploy.md#after-the-merge). Give the Resume command when work is pending. For a review that stopped with a pause, keep its worktree and artifacts.

On a terminal stop, [remove the worktree](#remove-the-worktree).

## Remove the worktree

When a worktree path is recorded, remove the run worktree and branch with the helper. Report its path if cleanup fails. The helper changes only local state.

```bash
sh "<skill>/scripts/merge-pr.sh" remove "<main checkout>" "<worktree>" "<local branch>"
```

## Resume one pull request

Use `--run <id>` for an interrupted run or pending post-merge work. Read its ledger by [Resume](SKILL.md#resume), point 1. A standalone run accepts no new slice arguments. An ended run with a terminal result does not restart. Report its prior result and, if the pull request stays open, give the new `--merge-pr` command. Allow an ended run with a saved pause or post-merge repair to resume.

Use the common takeover and GitHub reconciliation of Resume, points 1 to 5. Skip its sub session runner checks, turns and probes for that role. Keep the reviewer probe and pending review rules for that role. If a verdict is recorded, continue from its saved next action. Never start a second round. A recorded merge, lock take, release or post-merge wait uses the shared recovery rule. A confirmed merge continues after the merge before any pre-merge check.

For an open pull request, continue from `next`. With `rebase` recorded, start at the merge gate to take or reuse the lock. The gate returns here at **Publish** to reconcile the live head. When the candidate is live, return to the saved **Verify** or local CI action. If `published` is false and GitHub still shows the old head, the same lease may be used. When the ledger records only **Prepare**, check the old head on GitHub and recreate the run worktree if the local rebase already started. Then prepare again. An unreadable result gives no permission to push or merge. With a recorded release, finish that release before any continuation.

Return to the shared wait and final report for work after the merge. For other pending work, use this procedure in place of the shared slice start, parked restart and sub session messages.
