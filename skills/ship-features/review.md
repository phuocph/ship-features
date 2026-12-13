# Review loop

Step 5 of [ship-features](SKILL.md). A `pr_open` report starts a round. Each review that gives a verdict on a pull request head is one round. A pull request gets at most `review.max_rounds` rounds after `cap_base`. The target is `review.target_rounds` rounds or fewer. Reviews of two pull requests can run at the same time.

[Merge one pull request](merge-pr.md) starts at point 1 after it prepares the worktree. A standalone pull request gets one round.

`<review agent>`, `<review model>` and `<review effort>` are `models.reviewer` of the ledger. `<attempt>` is `round` plus 1. `<try>` is `try` of the pull request after you added 1 to it. Set `try` to 0 only when `round` goes up. `round` never goes down, so each `<out>` is new. `<out>` is `<run directory>/slice-<id>/review-pr<number>-r<attempt>-t<try>`. Write `try`, `<out>` without `<run directory>/` and its start time to the ledger before the review starts, as [Turns](SKILL.md#turns), point 1, says.

1. **Check the head.** Set the status `reviewing`. Run `gh pr view <number> --json state,baseRefName,headRefName,headRefOid`. A round starts on an open pull request to `base.branch` with a clean worktree at its head. For a slice, the pull request comes from the branch of the ledger and has no failed check. For a standalone pull request, require the saved branch and SHA and leave checks to the merge gate. Each other case starts no round:
   - A closed pull request gets `closed: true` and parks the slice with `pr_closed`. A merged one runs [After the merge](deploy.md#after-the-merge).
   - `headRefOid` differs from `git -C "<worktree>" rev-parse HEAD`, or `git -C "<worktree>" status --porcelain --untracked-files=no` prints a line. Send the `HEAD` message.
   - For a slice without `ci.status_context`, `gh pr checks <number>` shows a failed check. Send the `CHECKS` message.
   - For a slice with `ci.status_context`, the [CI status](deploy.md#ci-status) of the head is not `success`. Send the `CHECKS` message.

   For a standalone pull request, use [Stop without merging](merge-pr.md#stop-without-merging) in place of a park or a `HEAD` message.

   Add 1 to `sent_back` of the pull request with each `HEAD` and `CHECKS` message, also in step 6. When `sent_back` is 3, send no message and park the slice with `needs_user`.
2. **Run the review.** For a standalone pull request, follow [Review a standalone pull request](#review-a-standalone-pull-request) in place of the preparation and launch below. For a slice, prepare the worktree, then run the `review` verb as [Turns](SKILL.md#turns) says:

   ```bash
   cd "<worktree>" && [ "$(git rev-parse HEAD)" = "<head sha>" ] || exit 91
   git fetch <base.remote> <base.branch> || exit 92
   rm -rf "<review.history_dir>" && mkdir -p "<review.history_dir>" || exit 93
   for f in "<run directory>/slice-<id>"/review-pr<number>-r*.comment.md; do [ ! -e "$f" ] || cp "$f" "<review.history_dir>/" || exit 94; done
   r="<run directory>/slice-<id>/review-pr<number>-replies.md"
   [ ! -e "$r" ] || cp "$r" "<review.history_dir>/replies.md" || exit 94
   echo "<head sha>" > "<out>.head" || exit 95
   SHIP_FEATURES_REVIEW_HISTORY=<review.history_dir> nohup sh "<skill>/adapters/<review agent>.sh" review "<worktree>" <base.remote>/<base.branch> <review model> <review effort> "<out>" <rules.file> "<review.rules_heading>" <review.flags.<review agent> ...> > "<out>.out" 2>&1 &
   ```

   Git must ignore `review.history_dir` in the worktree. The directory belongs to the review. The preparation removes the directory with `rm -rf` on the path itself, never on a glob inside it. Then it copies the comment of each earlier round of this pull request, and the replies of **Real use** as `replies.md`. The first round copies nothing. Write `owner: orchestrator` and point 3 with `<out>` in `next`.
   - An exit 91 or 92 means that no review ran. Go to point 1.
   - An exit 93, 94 or 95 means that the history directory could not be made, a copy failed, or `<out>.head` could not be written. Run no review, and write a `pause` with `review_failed` and the exit.
3. **Find a failed run.** A failed run is not a round. The run failed when one of these is true:
   - `wait.sh` gave `dead` for `<out>`.
   - `<out>.exit` is not 0.
   - `<out>.review.json` does not exist. The adapter writes it only after the result passes the schema.
   - `<out>.errors` has a line that starts with `Loaded only`. The reviewer loaded only a part of `rules.file`.

   Then find the cause:
   - **Limit of the reviewer.** `limit` of `<out>.result.json` is true. Run no second review. Write a `pause` with `reviewer_quota`, with the reset time when `.log` or `.errors` has one.
   - **Part of the rules.** A `Loaded only` line. A second run gives the same result. Write a `pause` with `review_failed` and the line.
   - **Each other cause.** Add 1 to `failed_reviews` of the pull request and run the review one more time with the next `<try>`. `round` does not change. After a second failed run, write a `pause` with `review_failed`.
4. **Confirm the reviewer.** Run the model check of [Turns](SKILL.md#turns) with `models.reviewer` on `<out>.session.json`, and on each item of `threads` when it exists. The Codex adapter gives exit 70 when it cannot write `threads`, so a review without `threads` had one thread. A difference writes a `pause` with `reviewer_mismatch` and both values. Post no comment.
5. **Read the verdict.** First check each finding by **Real use** below, and write `<out>.dismissed.json` with the dismissals of this review, or `[]`. A dismissal holds only for this review. A dismissed finding counts for nothing and goes in no message. The priority of a finding is its `priority`, else the `[P0]` to `[P3]` tag of its title, else 1. A finding blocks when it is not dismissed and its priority is in `review.blocking`. The review approves the head when no finding blocks, and `verdict` is `correct` or a finding was dismissed. This filter gives `approved`, `send` (the findings for a `REVIEW` message) and `follow_ups`:

   ```bash
   jq --slurpfile d "<out>.dismissed.json" --argjson b '<review.blocking>' '
     [$d[0][].index] as $gone
     | [.findings | to_entries[] | select(.key as $k | any($gone[]; . == $k) | not) | .value] as $open
     | [$open[] | select((.priority // ((.title | capture("\\[P(?<n>[0-3])\\]") | .n | tonumber) // 1)) as $p | $b | index($p) != null)] as $block
     | {approved: ($block == [] and (.verdict == "correct" or ($open | length) < (.findings | length))), send: (if $block == [] then $open else $block end), follow_ups: ($open - $block)}' "<out>.review.json"
   ```

   **Real use.** Before a finding goes to the sub session, check that its case happens in [real use](SKILL.md#real-use). Dismiss each finding whose case does not happen, or happens very rarely. Add `{"index": <index in .findings>, "reason": "<reason>"}` to `<out>.dismissed.json`, and add 1 to `replies` of the pull request. Also add the title and the reason as one line to `<run directory>/slice-<id>/review-pr<number>-replies.md`. That file is context only, and no filter reads it. Point 8 puts the reply in the pull request body, and the sub session never gets it. Point 2 copies the file into the history directory for the next reviewer. The Claude adapter also tells the reviewer to report only cases of real use. For a slice, Codex takes the rules from `rules.file`, and the replies file carries the rule.

6. **Write the result.** Add 1 to `round` and set `try` to 0. Write `reviewed_sha`, `verdict`, and `approved_sha`: the head when `approved` of point 5 is true, and null in each other case. Set `failed_reviews` to 0. Each SHA has 40 characters. Write `owner: orchestrator` and point 7 in `next`. For a standalone pull request, check that the head still matches before writing the result.
7. **Post the review.** Read the completed round, head and verdict from the saved pull request entry. Use the saved `out_prefix` for `<out>`. Use the heading below. A stop can come after the comment, so post it only when no comment of `gh pr view <number> --json comments` has that heading.

   ```bash
   heading=$(jq -er --arg id "<id>" --argjson pr "<number>" '
     .run_id as $run | .slices[$id] | .spec as $spec
     | .prs[] | select(.number == $pr)
     | "### Review, round \(.round), head \(.reviewed_sha)"
       + (if $spec == null then ", run \($run)" else "" end)' "<run directory>/run.json") || exit 1
   { printf '%s\n\nReviewer: %s, %s, effort %s. Verdict: %s.\n\n' "$heading" "<review agent>" "<model of session.json>" "<effort of session.json>" "<verdict>"
     jq -r --slurpfile d "<out>.dismissed.json" '(reduce $d[0][] as $x ({}; .[$x.index | tostring] = $x.reason)) as $gone | .explanation, "", (.findings | to_entries[] | $gone[.key | tostring] as $why | .value | "- **\(.title)**\(if $why then " dismissed: \($why)" else "" end) (priority \(.priority // "from the title"), `\(.file):\(.start_line)-\(.end_line)`)\n\n  \(.body)\n")' "<out>.review.json"; } > "<out>.comment.md"
   gh pr comment <number> --body-file "<out>.comment.md"
   ```

8. **Act on the result.** For a standalone pull request, keep the review in the comment. When approved, go to the [merge gate](deploy.md#merge-gate). Otherwise go to [Stop without merging](merge-pr.md#stop-without-merging) and report the findings of `send` from point 5 and the explanation. For a slice, first put each new reply of this round in the pull request body, under the line "Replies to the review", with `gh pr edit <number> --body-file`.
   - **Approved.** Put each finding of `follow_ups` of point 5 in the risk section of the pull request body, under the line "Follow-ups from the review", with `gh pr edit <number> --body-file`. Write the count to `follow_ups`. Go to step 6.
   - **Not approved, fewer than `review.max_rounds` rounds after `cap_base`.** Send the `REVIEW` message with each finding of `send` of point 5, and write `owner: sub_session`. When a mechanism got a blocking finding in the round before too, the message asks for a simpler design of that mechanism, not one more guard. A finding marked dismissed in the comment file did not block. When no finding blocks, also send `explanation`. The sub session fixes, pushes and reports `pr_open`, and the next round starts at point 1.
   - **Not approved, at `review.max_rounds` rounds after `cap_base`.** Park the slice with `review_cap`.
9. **Disputes.** The sub session can dispute a finding in its report. Follow the request or the input of the finding through the code. A true finding goes back with the proof. For a false finding, run the next round on the same head. A finding that the reviewer gives again parks the slice with `disputed_finding`, with both positions in `reason`.

**SHA lock.** A pull request is approved only while its head on GitHub equals `approved_sha`. Check this before each action of step 6. A different head starts a new round for a slice. For a standalone pull request, it [ends the run](merge-pr.md#stop-without-merging).

Done when `approved_sha` equals the `headRefOid` of the pull request and each finding that does not block is in the pull request body, or the slice is parked or the run has a `pause`.

## Review a standalone pull request

Check the live PR head as point 1 says. Keep `<head sha>` as the exact SHA to review. Run the reviewer in a separate, detached worktree at the trusted base. Its path is `<worktree>.review`. The original checkout supplies the PR Git object. Never use that checkout as the reviewer's working directory.

Use the launch record of point 2. Before starting the adapter, create the trusted worktree if it is absent. On a retry, keep the base SHA of the existing trusted worktree. Use a history path in the run directory. Nothing in the PR checkout sets that path.

```bash
if [ ! -d "<review worktree>" ]; then
  git -C "<main checkout>" fetch "<base.remote>" "<base.branch>" || exit 92
  git -C "<main checkout>" -c core.hooksPath=/dev/null worktree add --detach "<review worktree>" "<base.remote>/<base.branch>" || exit 93
fi
review_base=$(git -C "<review worktree>" rev-parse --verify HEAD) || exit 93
history="<run directory>/slice-<id>/review-history"
mkdir -p "$history" || exit 93
printf '%s\n' "<head sha>" > "<out>.head" || exit 95
SHIP_FEATURES_REVIEW_HEAD="<head sha>" SHIP_FEATURES_REVIEW_HISTORY="$history" nohup sh "<skill>/adapters/<review agent>.sh" review "<review worktree>" "$review_base" <review model> <review effort> "<out>" "<rules.file>" "<review.rules_heading>" <review.flags.<review agent> ...> > "<out>.out" 2>&1 &
```

A standalone PR has no earlier round to copy into the history directory. The reviewer loads its instructions from the trusted worktree. The adapters review the diff at `<head sha>`. Treat the PR's rules files as changes to review. On exit or Resume, use the same result and head checks as the review of a slice.
