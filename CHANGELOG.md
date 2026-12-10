# Changelog

## 0.5.0

- The config keys `ci.command` and `ci.status_context` run CI on the machine. The sub session runs `ci.command` on each pushed head, and the command writes a commit status with the context `ci.status_context`. The start of a review round and the **Checks** point of the merge gate read that status in place of `gh pr checks`. A missing status, or a status other than `success`, sends the `CHECKS` message. The orchestrator never runs `ci.command`.
- The two keys come together, and `ci.status_context` needs `ci.workflow` null. A config of 0.4.0 stays valid.
- `deploy.workflow` works without `ci.workflow`. The deploy workflow then starts on each push to the base branch. The deploy of a merge is the run of `deploy.workflow` for the merge SHA, and the run with the latest `updatedAt` counts. A run that ends as `skipped` is a failed deploy with the new kind `skipped` of `failures`. The production commit is the head SHA of the newest passed deploy run of the base. With `ci.workflow`, each rule of 0.4.0 stays.
- No run proved the mode without `ci.workflow` against GitHub. Tests prove its rules with fixtures of the deploy run list. Run the first run in this mode without `--hammer`.
- Without `deploy.workflow`, the first line of the preflight message says that the run deploys nothing. The final report names each merge of the run and the tip of the base, and says whether that tip is ready to deploy.
