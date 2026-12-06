# Review loop

Step 5 of [ship-features](SKILL.md). A `pr_open` report starts a round. Each review that gives a verdict on a pull request head is one round. A pull request gets at most `review.max_rounds` rounds after `cap_base`. The target is `review.target_rounds` rounds or fewer. Reviews of two pull requests can run at the same time.

`<review agent>`, `<review model>` and `<review effort>` are `models.reviewer` of the ledger. `<attempt>` is `round` plus 1. `<try>` is `try` of the pull request after you added 1 to it. Set `try` to 0 only when `round` goes up. `round` never goes down, so each `<out>` is new. `<out>` is `<run directory>/slice-<id>/review-pr<number>-r<attempt>-t<try>`. Write `try`, `<out>` without `<run directory>/` and its start time to the ledger before the review starts, as [Turns](SKILL.md#turns), point 1, says.

1. **Check the head.** Set the status `reviewing`. Run `gh pr view <number> --json state,baseRefName,headRefName,headRefOid`. A round starts on an open pull request to `base.branch` from the branch of the ledger, with a head that the worktree has and no failed check. Each other case starts no round:
   - A closed pull request gets `closed: true` and parks the slice with `pr_closed`. A merged one runs [After the merge](deploy.md#after-the-merge).
   - `headRefOid` differs from `git -C <worktree> rev-parse HEAD`, or `git -C <worktree> status --porcelain --untracked-files=no` prints a line. Send the `HEAD` message.
   - `gh pr checks <number>` shows a failed check. Send the `CHECKS` message.

   Add 1 to `sent_back` of the pull request with each `HEAD` and `CHECKS` message, also in step 6. When `sent_back` is 3, send no message and park the slice with `needs_user`.
2. **Run the review.** Prepare the worktree, then run the `review` verb as [Turns](SKILL.md#turns) says:

   ```bash
   cd <worktree> && top=$(pwd -P) && [ -n "$top" ] || exit 96
   [ "$(git rev-parse HEAD)" = "<head sha>" ] || exit 91
   git fetch <base.remote> <base.branch> || exit 92
   h="<review.history_dir>" d=$h
   while [ ! -e "$d" ] && [ ! -L "$d" ]; do d=$(dirname "$d"); done
   p=$(cd -P "$d" && pwd) || exit 93
   case "$p/" in "$top"/*) ;; *) exit 93 ;; esac
   mkdir -p "$h" || exit 93
   p=$(cd -P "$h/.." && pwd) || exit 93
   case "$p/" in "$top"/*) ;; *) exit 93 ;; esac
   rm -rf "$h" && mkdir "$h" || exit 93
   for f in <run directory>/slice-<id>/review-pr<number>-r*.comment.md; do [ ! -e "$f" ] || cp "$f" "$h/" || exit 94; done
   echo "<head sha>" > <out>.head || exit 95
   SHIP_FEATURES_REVIEW_HISTORY=<review.history_dir> nohup sh <skill>/adapters/<review agent>.sh review <worktree> <base.remote>/<base.branch> <review model> <review effort> <out> <rules.file> "<review.rules_heading>" <review.flags.<review agent> ...> > "<out>.out" 2>&1 &
   ```

   Git must ignore `review.history_dir` in the worktree. The directory belongs to the review. Before the first write, `cd -P` on the nearest part of the path that exists must show a directory inside the worktree, so a symbolic link to another directory stops the preparation before `mkdir`. The preparation removes the directory with `rm -rf` on the path itself, never on a glob inside it, and only after `cd -P` shows that its parent is inside the worktree. Then it copies the comment of each earlier round of this pull request. The first round copies nothing. Write `owner: orchestrator` and point 3 with `<out>` in `next`.
   - An exit 91 or 92 means that no review ran. Go to point 1. After the same exit 2 times in a row, write a `pause` with `review_failed`.
   - An exit 93, 94, 95 or 96 means that the history directory is outside the worktree or its path could not be read, a copy failed, `<out>.head` could not be written, or the worktree could not be entered. Run no review, and write a `pause` with `review_failed` and the exit.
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
5. **Read the verdict.** The priority of a finding is its `priority`. A finding with a null priority takes the priority of a `[P0]` to `[P3]` tag in its title, and a finding with neither counts as 1. A finding blocks when its priority is in `review.blocking`. The review approves the head when `verdict` is `correct` and no finding blocks.

   ```bash
   jq -r '.verdict, (.findings[] | "P\(.priority // "?") \(.title)")' <out>.review.json
   ```

6. **Write the result.** Add 1 to `round` and set `try` to 0. Write `reviewed_sha`, `verdict`, and `approved_sha`: the head for an approved head, and null for each other head. Set `failed_reviews` to 0. Each SHA has 40 characters. Write `owner: orchestrator` and point 7 in `next`.
7. **Post the review.** A stop can come after the comment, so post it only when no comment of `gh pr view <number> --json comments` has this heading with the same round and the same head:

   ```bash
   { printf '### Review, round %s, head %s\n\nReviewer: %s, %s, effort %s. Verdict: %s.\n\n' "<attempt>" "<head sha>" "<review agent>" "<model of session.json>" "<effort of session.json>" "<verdict>"
     jq -r '.explanation, "", (.findings[] | "- **\(.title)** (priority \(.priority // "from the title"), `\(.file):\(.start_line)-\(.end_line)`)\n\n  \(.body)\n")' <out>.review.json; } > <out>.comment.md
   gh pr comment <number> --body-file <out>.comment.md
   ```

8. **Act on the result.**
   - **Approved.** Put each finding that does not block in the risk section of the pull request body, under the line "Follow-ups from the review", with `gh pr edit <number> --body-file`. Write the count to `follow_ups`. Go to step 6.
   - **Not approved, fewer than `review.max_rounds` rounds after `cap_base`.** Send the `REVIEW` message with each blocking finding, and write `owner: sub_session`. When no finding blocks, send `explanation` and each finding. The sub session fixes, pushes and reports `pr_open`, and the next round starts at point 1.
   - **Not approved, at `review.max_rounds` rounds after `cap_base`.** Park the slice with `review_cap`.
9. **Disputes.** The sub session can dispute a finding in its report. Follow the request or the input of the finding through the code. A true finding goes back with the proof. For a false finding, run the next round on the same head. A finding that the reviewer gives again parks the slice with `disputed_finding`, with both positions in `reason`.

**SHA lock.** A pull request is approved only while its head on GitHub equals `approved_sha`. Check this before each action of step 6. A different head starts a new round.

**Resume of a review.** Take `<out>` from `out_prefix` of the slice, and the result of `wait.sh` from [Resume](SKILL.md#resume), point 3. `done` with the head in `<out>.head` continues at point 3 with the files of `<out>`. `dead` is a failed run of point 3. `not_started` runs the review again with the next `<try>`. `timeout` or `stalled` waits for it.

Done when `approved_sha` equals the `headRefOid` of the pull request and each finding that does not block is in the pull request body, or the slice is parked or the run has a `pause`.
