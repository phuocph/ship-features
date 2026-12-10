# Changelog

## 0.6.0

- The flag `--no-merge` starts a run that merges no pull request. For each approved pull request, the merge gate runs only its points **Pull request** and **User items**, then parks the slice with the new park reason `merge_off` and leaves the pull request open. Preflight and Resume run no deploy check for such a run. The first line of the preflight message and the final report say that the run merges nothing.
- The ledger keeps the choice in the new field `no_merge`, so a Resume without a flag merges nothing too. `--run <run id> --merge` writes `no_merge: false`, and each slice parked with `merge_off` runs the whole merge gate. A slice parked with `merge_off` also continues after the user merges its pull request and calls `--run <run id>`. A call with both `--merge` and `--no-merge` stops before each write.
- A config of 0.5.0 stays valid. Resume fills `no_merge` with false in a ledger of an earlier version, and that run merges as before.

## 0.5.0

- The config keys `deploy.command` and `deploy.version_command` deploy from the machine. After each merge, the orchestrator runs `deploy.command` in a detached worktree at the merge commit, with the time limit `deploy.limit_minutes`, and its log in the run directory. The deploy passed when the command exits 0 and `deploy.version_command` then prints the merge SHA. The ledger records each deploy in `deploys`. The two keys come together, and `deploy.command` needs `deploy.workflow` null. A config of 0.4.0 stays valid, and Resume fills `deploy` and `deploys` in a ledger of an earlier version.
- With `deploy.command`, each read of the production commit runs `deploy.version_command` in the main checkout. Preflight, Resume and the merge gate stop on a production that is not the tip of the base, unless `--hammer` is set. A failed read, or a commit that is not on the base, writes a `pause` with the new reason `production_unreadable`. `--hammer` accepts `deploy.command`.
- The config keys `ci.command` and `ci.status_context` run CI on the machine. The sub session runs `ci.command` on each pushed head, and the command writes a commit status with the context `ci.status_context`. The start of a review round and the **Checks** point of the merge gate read that status in place of `gh pr checks`. A missing status, or a status other than `success`, sends the `CHECKS` message. The orchestrator never runs `ci.command`.
- The two keys come together, and `ci.status_context` needs `ci.workflow` null. A config of 0.4.0 stays valid.
- `deploy.workflow` works without `ci.workflow`. The deploy workflow then starts on each push to the base branch. The deploy of a merge is the run of `deploy.workflow` for the merge SHA, and the run with the latest `updatedAt` counts. A run that ends as `skipped` is a failed deploy with the new kind `skipped` of `failures`. The production commit is the head SHA of the newest passed deploy run of the base. With `ci.workflow`, each rule of 0.4.0 stays.
- No run proved the mode without `ci.workflow` against GitHub. Tests prove its rules with fixtures of the deploy run list. Run the first run in this mode without `--hammer`.
- Without `deploy.workflow` and `deploy.command`, the first line of the preflight message says that the run deploys nothing. The final report names each merge of the run and the tip of the base, and says whether that tip is ready to deploy.
