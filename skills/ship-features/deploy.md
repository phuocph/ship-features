# Merge, deploy and hammer mode

Step 6 of [ship-features](SKILL.md). The run merges each approved pull request, unless `no_merge` of the ledger is true. Then the [merge gate](#merge-gate) leaves each approved pull request open. Without `ci.workflow`, a merge has no CI wait. Without `deploy.workflow` and `deploy.command`, the run has no deploy wait and no hammer mode. Preflight rejects `--hammer` without one of them, so the rerun of hammer mode and the deploy section of the final report run only with one of them. With `no_deploy` of the ledger true, the run starts no [deploy by command](#deploy-by-command), and the deploy check and the merge gate read no production commit. Preflight rejects `--no-deploy` with `deploy.workflow`, because GitHub starts that workflow after each merge, and the plugin cannot turn it off. Preflight also rejects `--hammer` with `no_deploy` true, so such a run has no hammer mode. With `ci.workflow`, the deploy of a merge is found through its `ci.workflow` run. Without `ci.workflow`, it is found by the merge SHA.

`<base>` is `<base.remote>/<base.branch>`. With `deploy.workflow`, GitHub gives the result of each deploy. With `deploy.command`, [Production by command](#production-by-command) has the reads.

**GitHub reads.** Each `gh` command names the repository as [State](SKILL.md#state) says. In the deploy check and in the merge gate, a read that exits non-zero, prints nothing or prints an empty list is a stop and never a pass, unless its point says what that exit means. The deploy list of [Deploy state](#deploy-state) says what its empty list means. Merge nothing, and write a `pause` with `github_unreadable`, the command and its output. In preflight, the stop ends the preflight with the same text.

## Actions on GitHub

The run starts `gh pr merge` and, with hammer on, `gh run rerun`. It dispatches no workflow. With `no_merge` true, it starts no `gh pr merge`. The [Merge gate](#merge-gate) and [After the merge](#after-the-merge) write the action and its target to `next` before each command. Resume, point 2, reads the outcome of each action from GitHub.

## Deploy state

With `ci.workflow`, read its base pushes with the first command. With `deploy.workflow`, read its runs with the second command and fill their `source` by [Workflow deploy source](#workflow-deploy-source).

```bash
gh run list --workflow "<ci.workflow>" --branch <base.branch> --event push --limit 100 --json databaseId,event,headBranch,headSha,status,conclusion,attempt,createdAt,startedAt,updatedAt,url,workflowDatabaseId
gh run list --workflow "<deploy.workflow>" --limit 100 --json databaseId,event,headBranch,headSha,status,conclusion,attempt,createdAt,startedAt,updatedAt,url,workflowDatabaseId
```

A run starts at `startedAt` and a completed run ends at `updatedAt`.

- **Order.** Read the CI list first, then the deploy list. A CI push on the base that is not completed at the first read makes the gate wait. The seconds between the end of a CI run and the deploy run that GitHub creates for it are a limit of [SKILL.md](SKILL.md#limits).
- **One read.** The second command reads all states of the deploy runs in one call, so a run that changes its status between two reads is never lost. An empty list from the second command that exits 0 means that no deploy run exists. Then no deploy is active, and no deploy failed. A command that exits non-zero is a failed read.
- **An active deploy** is a run of the deploy list whose `status` is not `completed`, on any branch.
- **Deploy runs** are completed, non-skipped runs. Leave out a run when [job proof](#workflow-production-proof) establishes `production_no_change`. A source for a deploy of the base names `base.branch`. A CI source for a deploy of the base must also be a successful `push` of the configured `ci.workflow`. Use the known `source` when there is one. With an ambiguous [source](#workflow-deploy-source), include the run when any `possible_sources` can deploy the base. With `possible_sources` null, include the run because its source history is incomplete.
- **The production commit** comes from the latest production evidence. Read [the deployment status](#current-deployment-record) first. When a verified success status names the exact job that published it, use the status time for that publish. This needs a known source with the same SHA or a complete source list whose production candidates all have that SHA. Order distinct actions by their status or publish times. Use a workflow's `updatedAt` only as an upper bound when its action time is unknown. Read [job evidence](#workflow-production-proof) for possible deploys until the remaining bounds are older than the latest known status or action. A notification-only rerun leaves the earlier publish time in place.
- **Production is current** when the verified production SHA equals the tip of the base and no active deploy exists. The first line of the **Base** point of the [merge gate](#merge-gate) reads the tip.
- **A run that is not completed.** While an active deploy exists, or a push run of `ci.workflow` on the base has a `status` other than `completed`, wait for it with the limits of [After the merge](#after-the-merge), then read again. This holds for `queued`, `pending`, `waiting`, `requested`, `in_progress` and each status that this file does not name. GitHub shows a run that a `concurrency` group holds as `pending`. A user merge can start these runs.

Use the filter for the production commit and the deploy check. Pass `{}` if there is no authoritative record. `verified` gives the production `sha`. `failed` gives the failed workflow in `run` or the authoritative record in `deployment`. `none` means no deploy was found. On `unverified`, stop as **GitHub reads** says. Name the possible deploy or deployment record and keep any held lock.

```bash
jq --arg base "<base.branch>" --argjson deployment "<current deployment JSON>" '
  def base_source:
    . == null or (.branch == $base and .ci_configured != false
                and (.ci_event == null or .ci_event == "push")
                and (.ci_conclusion == null or .ci_conclusion == "success"));
  def possible_base:
    if .source != null then .source | base_source else any((.possible_sources // [null])[]; base_source) end;
  def result($status; $sha; $run): {result: $status, sha: $sha, run: $run};
  def outcome:
    if .source == null then result("unverified"; null; .)
    elif .production_at != null and .production_sha != null and .production_sha == .source.sha
    then result("verified"; .production_sha; .)
    elif .production_failed or .conclusion != "success" then result("failed"; null; .)
    else result("unverified"; null; .) end;
  def deployment_outcome:
    (if .state == "success" and (.sha | type == "string" and test("^[0-9a-f]{40}$"))
     then result("verified"; .sha; null)
     elif .state == "failure" or .state == "error" then result("failed"; null; null)
     else result("unverified"; null; null) end)
    | .deployment = $deployment;
  def agrees_with($sha):
    if .source != null then .source.sha == $sha
    elif (.possible_sources | type) == "array" then
      [.possible_sources[] | select(base_source)]
      | length > 0 and all(.[]; .sha == $sha)
    else false end;
  def same_publish($status):
    $status.result == "verified"
    and (.production_job_url | type == "string" and length > 0)
    and .production_job_url == $status.deployment.production_job_url
    and agrees_with($status.sha);
  ($deployment.status_at | try fromdateiso8601 catch null) as $status_at
  | if $deployment.reported_by_deploy == true and $status_at == null then
    result("unverified"; null; null) | .deployment = $deployment
  else
    (($deployment | select(.reported_by_deploy == true) | deployment_outcome) // null) as $status
    | ([.[] | select(.status == "completed" and .conclusion != "skipped" and possible_base)
      | select(.production_no_change != true and (same_publish($status) | not))
      | {at: (.production_at // (.updatedAt | fromdateiso8601)), outcome: outcome}]
     + [$status | select(. != null) | {at: $status_at, outcome: .}])
    | group_by(.at) | last // []
    | map(.outcome)
    | if length == 0 then result("none"; null; null)
      elif (map([.result, .sha]) | unique | length) == 1
      then (map(select(.deployment != null)) | first) // first
      else result("unverified"; null; (map(.run | select(. != null)) | first)) end
  end
' <production deploy list>
```

**Deploy check of preflight and Resume.** The check guards a merge, so it runs only with `no_merge` and `no_deploy` both false. Read the [merge lock](#merge-lock) before this check and again before acting on a failed check. When another run holds the lock, defer the check to the merge gate. Continue the run so its slices can build and review. When the free lock value changed during a failed check, read again before deciding. With `deploy.workflow`, read the deploy state. On `failed`, name the workflow or deployment record that failed. Stop with hammer off. With hammer on, include the failure in the message of preflight point 6 and continue.

With `deploy.command`, read the production commit as [Production by command](#production-by-command) says. `current` passes. With `behind` and without `--hammer`, the run merges nothing onto a production that is behind. Stop, and name the production commit and the tip. With `--hammer`, name both in the message of preflight point 6 and continue.

In Resume, follow [point 6](SKILL.md#resume) before stopping on a failed deploy check.

### Workflow deploy source

A direct deploy uses the branch and SHA of its run. A `workflow_run` deploy has the repository's default branch and its SHA in those fields. Use the triggering CI attempt for its source. [GitHub workflow events](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run)

Use the deploy's `createdAt` to match the CI completion. A queue can delay `startedAt`, and a deploy rerun keeps the original creation time. The run list gives no triggering run id. [Workflow runs API](https://docs.github.com/en/rest/actions/workflow-runs#list-workflow-runs-for-a-workflow)

Read the deploy workflow's `on.workflow_run` at the deploy run's `headSha`. Its workflow id is `workflowDatabaseId`. Use `gh api --hostname <host> "repos/<repo>/actions/workflows/<workflow id>" --jq .path` to get the file path. Fetch the deploy's commit and read that path with `git show`.

For a `completed` trigger, add `eligibleWorkflows` with the ids of the workflows it names. Add `eligibleBranches` with the branches the trigger admits. With no branch filter, include each candidate branch. Resolve each name at the deploy run's commit. Read each source workflow's runs with the CI list fields above. Include all admitted events. Reuse the base push read for results already read. Set `configured` on each attempt by comparing its `workflowDatabaseId` to the configured CI workflow's id. Leave the child unverified when the trigger or needed history cannot be read.

Keep earlier attempts when a rerun can hide a completion in a needed window. For a run with `attempt` above 1, read earlier attempts by number starting at `attempt - 1`. Stop once their completion is before the needed window. Use each attempt's own conclusion and end time. Combine CI reads by run id and attempt number. When two reads have the same key, keep the latest state. [GitHub run attempt API](https://docs.github.com/en/rest/actions/workflow-runs#get-a-workflow-run-attempt)

```bash
gh api --hostname <host> "repos/<repo>/actions/runs/<run id>/attempts/<attempt>" \
  --jq '{databaseId: .id, attempt: .run_attempt, workflowDatabaseId: .workflow_id, event, headBranch: .head_branch, headSha: .head_sha, status, conclusion, updatedAt: .updated_at}'
```

Start with each deploy whose time can affect the production read, or with the deploy of the merge for a post-merge wait. The candidates are eligible attempts with a completion inside the `deploy.start_limit_minutes` before the child's creation. A candidate can belong to an earlier automatic child created on or after that completion. Read those earlier children and their candidate windows in the same way.

Read another page of the workflow-runs API when the oldest row on the deploy page was created at or after the earliest candidate completion. Include children created in the same second. Continue until the page reaches before the earliest relevant completion or there are no more rows. Read more CI history when a candidate window needs it. Leave a source unknown when a needed read fails. An older child read for context alone does not enter the production results. If the newest run is a known non-deploy, move to the next newest one.

Within that history, use each CI attempt for at most one child. An attempt can explain a child only if the related children created at or before the same time can also have distinct attempts. An earlier pair can rule out both of its candidates for a later child even when neither child's source is known. Incomplete or inconsistent related history gives no proof. Leave `eligibleWorkflows` absent on an affected child when a needed history read fails.

Apply this filter to the deploys under review. Pass earlier children as `<preceding deploys JSON>`, or `[]` when none are needed. The result keeps the input deploys. `possible_sources` gives the attempts that can explain each child, or `null` when attribution lacks enough evidence. `source` is the only possible attempt when the child has no creation-time tie. [Deploy state](#deploy-state) says which sources give production evidence.

```bash
jq --argjson ci "<CI list JSON>" --argjson limit "<deploy start limit minutes>" --argjson preceding "<preceding deploys JSON>" '
  def source($ci):
    if (.headBranch | type == "string" and length > 0) and (.headSha | type == "string" and test("^[0-9a-f]{40}$"))
    then {branch: .headBranch, sha: .headSha, ci_id: $ci.databaseId, ci_attempt: $ci.attempt,
          ci_event: $ci.event, ci_conclusion: $ci.conclusion, ci_workflow_id: $ci.workflowDatabaseId,
          ci_configured: $ci.configured}
    else null end;
  def allows($list; $value):
    if ($list | type) == "array" then ($list | index($value)) != null else true end;
  def related($groups; $index; $id):
    ($groups[$index].children[] | select(.id == $id)) as $target
    | [$groups[:($index + 1)][].children[] | select(.id != $id)] as $earlier
    | {needed: $target.candidates, history: {}}
    | until(.complete;
        (.needed | length) as $count
        | reduce ($earlier | reverse[]) as $child (.;
            .needed as $needed
            | if .history[$child.id] or (any($child.candidates | keys_unsorted[]; $needed[.]) | not)
              then . else .history[$child.id] = true | .needed += $child.candidates end)
        | .complete = ((.needed | length) == $count))
    | .history as $history | [$earlier[] | select($history[.id])] + [$target];
  def assign($children; $id; $state):
    # Try to free an attempt by moving its current child to another attempt.
    reduce ($children[$id].candidates | keys_unsorted[]) as $key ($state;
      if .found or .seen[$key] then . else
        .seen[$key] = true
        | .matches[$key] as $owner
        | if $owner == null then .found = true else assign($children; $owner; .) end
        | if .found then .matches[$key] = $id else . end
      end);
  def ci_source:
    if (.event | type == "string" and length > 0) and (.conclusion | type == "string" and length > 0)
       and (.configured | type) == "boolean"
    then source(.) else null end;
  def possible_sources($children; $id):
    if any($children[]; .confirmed | not) then null else
        ($children | map({key: .id, value: .}) | from_entries) as $by_id
        | (reduce ($children[] | select(.id != $id)) as $child ({};
            if . == null then null else
              assign($by_id; $child.id; {matches: ., seen: {}, found: false})
              | if .found then .matches else null end
            end)) as $assigned
        | if $assigned == null then null else
            # Reserve each target edge in turn. Keep it if the other children still fit.
            [$by_id[$id].candidates | to_entries[] as $edge
              | $assigned[$edge.key] as $owner
              | select($owner == null
                       or (assign($by_id; $owner; {matches: $assigned, seen: {($edge.key): true}, found: false}) | .found))
              | $edge.value | ci_source]
            | if length > 0 and all(.[]; . != null) then . else null end
          end
      end;
  ($limit * 60) as $seconds
  | [$ci[] | select(.status == "completed") | . + {ended: (.updatedAt | fromdateiso8601)}] as $attempts
  | ((. + $preceding) | unique_by(.databaseId) | map(select(.event == "workflow_run")) | group_by(.createdAt)
     | map(.[0].createdAt as $time | ($time | fromdateiso8601) as $created
       | {time: $time, children: map(. as $child | {id: (.databaseId | tostring),
            confirmed: ((.eligibleBranches | type) == "array" and (.eligibleWorkflows | type) == "array"),
            candidates: ([$attempts[] | .headBranch as $branch | .workflowDatabaseId as $workflow
              | select(.ended <= $created and .ended >= $created - $seconds
                       and ($child | allows(.eligibleBranches; $branch) and allows(.eligibleWorkflows; $workflow)))
              | {key: ([.databaseId, .attempt] | @json), value: .}] | from_entries)})})) as $groups
  | ($groups | map(.time)) as $times
  | map(if .event == "workflow_run" then
          .createdAt as $time | ($times | index($time)) as $index | (.databaseId | tostring) as $id
          | possible_sources(related($groups; $index; $id); $id) as $possible
          | .possible_sources = $possible
          | .source = (if ($groups[$index].children | length) == 1 and ($possible | length) == 1
                       then $possible[0] else null end)
        else
          (if .event != null then source(null) else null end) as $source
          | .source = $source | .possible_sources = (if $source == null then null else [$source] end)
        end)
' <deploy list>
```

### Current deployment record

Read this before job evidence. Identify the production environment from the workflow or the deployment's `production_environment` flag. Read the environment across SHAs for the latest status reported by an actual release action. Keep its record in `deployment` with its id, URL, SHA, and `state`. Set `reported_by_deploy` to true and `status_at` to the status's `created_at`. Use the status time even when the deployment record itself was created earlier. A repair or rollback outside the workflow can supply this status. An environment status that reports the enclosing job's result needs job proof. A failed read of the required records gives no proof. An empty deployment list means there is no record. [Deployments API](https://docs.github.com/en/rest/deployments/deployments#list-deployments), [Deployment statuses API](https://docs.github.com/en/rest/deployments/statuses#list-deployment-statuses), [GitHub environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments#how-environments-relate-to-deployments)

Set `deployment.production_job_url` only when the status came from the publish action in an identified job of a particular workflow attempt. Check the workflow at that run's commit and the job's result. Use the GitHub job's `html_url`. For example, match the status's `log_url` to that job when the workflow shows that the publish action writes this status with that link. A link to a workflow run alone does not identify an attempt.

```bash
gh api --hostname <host> "repos/<repo>/deployments?environment=<production environment>&per_page=100"
gh api --hostname <host> "repos/<repo>/deployments/<deployment id>/statuses"
```

### Workflow production proof

Use job evidence when there is no authoritative deployment record or when a possible release action can be as recent as that record. Read the workflow file at the deploy run's `headSha` as in [Workflow deploy source](#workflow-deploy-source). Trace the action that ships to production and the code or artifact it ships. For example, a deploy of the checked-out code can use a checkout pinned to the triggering CI's `head_sha`. For a direct push, the default checkout can use the push SHA. Set `job` and `step` to the names shown in the job results. Set `sha` to the SHA that the latest execution actually ships. Set `step` to an empty string only when success of the whole job proves it shipped that SHA. A step that can report success after ignoring a deploy error gives no proof.

Set `no_rollback` to true only when the named step proves production on its own and the rest of the job and workflow could not undo it. This lets a successful publish prove production when a later step in the same job fails or the job is cancelled after publishing. When the whole job is the proof, require that job to pass.

To read job evidence, pass the production job and step names in `job` and `publish_step`. Start at the deploy run's latest `attempt` and go back within that run. An omitted or wholly skipped job lets the search continue. Set `skip_publish_safe` to `true` only when the named step is the only action that can change production in each attempt under review. The search can then also continue past a completed job with that step explicitly skipped. Use `false` when the whole job is the proof or a skip could still change production. Stop at the first matching execution in each other case, including a failed publish or a missing step result. A failed read stops the search.

The history proves no production change only when every attempt explicitly skipped the sole production step or the job that holds it. An omitted job still lets the search find an earlier publish. It gives no proof of no change when the search reaches the end. [GitHub jobs API](https://docs.github.com/en/rest/actions/workflow-jobs#list-jobs-for-a-workflow-run-attempt), [GitHub job reruns](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)

```bash
attempt=<deploy attempt>
jobs='[]'
no_change=false
all_skipped=true
while [ "$attempt" -gt 0 ]; do
  pages=$(gh api --hostname <host> --paginate --slurp "repos/<repo>/actions/runs/<deploy id>/attempts/$attempt/jobs?per_page=100") || exit 1
  attempt_result=$(printf '%s\n' "$pages" | jq -ce --arg job "$job" --arg step "$publish_step" --argjson safe "$skip_publish_safe" '
    def skipped: .status == "completed" and .conclusion == "skipped";
    if type != "array" or length == 0 or any(.[]; (.jobs | type) != "array")
    then error("unreadable job page")
    else
      [.[].jobs[] | select(.name == $job)] as $matching
      | if $safe and $step != "" and ($matching | length) == 1 and $matching[0].status == "completed" and
           (($matching[0] | skipped) or
            ([$matching[0].steps[]? | select(.name == $step)] | length == 1 and (.[0] | skipped)))
        then {jobs: [], skipped: true}
        else {jobs: [$matching[] | select(skipped | not)], skipped: false} end
    end
  ') || exit 1
  jobs=$(printf '%s\n' "$attempt_result" | jq -c '.jobs') || exit 1
  [ "$jobs" = '[]' ] || break
  printf '%s\n' "$attempt_result" | jq -e '.skipped' > /dev/null || all_skipped=false
  attempt=$((attempt - 1))
  if [ "$attempt" -eq 0 ] && [ "$all_skipped" = true ]; then
    no_change=true
  fi
done
jq -nc --argjson jobs "$jobs" --argjson no_change "$no_change" '{jobs: $jobs, no_change: $no_change}'
```

Pass the job read result and the established production evidence to this filter. Use `{}` for missing production evidence and `{"jobs":[],"no_change":false}` when no job read supplies evidence. The filter keeps the release action's end time and the original workflow conclusion. A failed action gives an end time without a production SHA. A verified no-op sets `production_no_change` to true.

```bash
jq --argjson jobs "<attempt jobs JSON>" --argjson evidence "<production evidence JSON>" '
  def succeeded: .status == "completed" and .conclusion == "success";
  def only: if length == 1 then .[0] else null end;
  def end_time:
    ( .completed_at | strings
      | capture("^(?<second>[0-9T:-]{19})(?<fraction>\\.[0-9]+)?(?<zone>Z|[+-][0-9]{2}:[0-9]{2})$")
      | ((.second + "Z") | fromdateiso8601) + (("0" + (.fraction // "")) | tonumber)
        - (.zone | if . == "Z" then 0 else
             ((.[1:3] | tonumber) * 3600 + (.[4:6] | tonumber) * 60) *
             (if startswith("-") then -1 else 1 end) end)
    ) // null;
  ([$jobs.jobs[] | select(.name == $evidence.job)] | only) as $job
  | (if $evidence.step == "" then $job else
       [$job.steps[]? | select(.name == $evidence.step)] | only end) as $action
  | .production_no_change = ($jobs.no_change == true and $jobs.jobs == [])
  | .production_at = (($action | select(.conclusion != "skipped") | end_time) // null)
  | .production_failed = ($action.status == "completed" and
      ($action.conclusion | type == "string" and . != "" and . != "success" and . != "skipped"))
  | (.production_at != null and ($action | succeeded)
     and $job.status == "completed"
     and ($job.conclusion == "success" or (($job.conclusion == "failure" or $job.conclusion == "cancelled")
          and ($evidence.step | type == "string" and length > 0)
          and $evidence.no_rollback == true))) as $published
  | .production_job_url = (if $published then $job.html_url else null end)
  | .production_sha = (if $published and .source.sha == $evidence.sha
                         and (.source.sha | type == "string" and test("^[0-9a-f]{40}$"))
                       then .source.sha else null end)
' <deploy run>
```

## Production by command

With `deploy.command`, `deploy.version_command` gives the production commit. Each read runs the command again. `deploys` of the ledger records the deploys of the run, and is never the source of the production commit. So a failed deploy of an earlier run, a deploy by hand and a rollback show in the next read.

`<tip>` is the commit that production must run. It is the tip of `<base>` after `git fetch <base.remote> <base.branch>`, and the merge SHA in the check of a [deploy by command](#deploy-by-command). Put the command as the config gives it in place of `<deploy.version_command>`. The line `SHIP_FEATURES_COMMAND` ends it:

```bash
sh "<skill>/scripts/production.sh" "<main checkout>" <tip> "<run directory>/production" <<'SHIP_FEATURES_COMMAND'
<deploy.version_command>
SHIP_FEATURES_COMMAND
```

[production.sh](scripts/production.sh) runs the command with `sh -c` in the main checkout, with its stdout in `production.out` and its stderr in `production.err` of the run directory. At 120 seconds, or at `SHIP_FEATURES_READ_LIMIT` seconds, it stops the command as `deploy.sh` stops a [deploy by command](#deploy-by-command). It prints one JSON line with `result`, `sha`, `tip`, `exit`, `time_limit`, `output` (the stdout) and `errors` (the stderr):

| `result` | Exit | Meaning |
|---|---|---|
| `current` | 0 | The production commit is `<tip>`. Production is current |
| `behind` | 1 | The production commit is an ancestor of `<tip>` |
| `off_base` | 2 | The production commit is not `<tip>` and not an ancestor of it, or the clone does not have it |
| `unreadable` | 3 | The command exited non-zero, passed its time limit, or its stdout is not one SHA of 40 lowercase hex characters. Stderr does not count |

`unreadable` and `off_base` are failed reads. A failed read merges nothing, and writes a `pause` with `production_unreadable`. `detail` has the command, `output`, `errors` and `time_limit`, or the SHA that is not on the base. In preflight and Resume, a failed read ends the call with the same text. The check of a deploy by command has its own rule.

The orchestrator runs `deploy.command` and `deploy.version_command` as the config gives them. It reads, prints and copies no file that they read.

## CI status

With `ci.status_context`, the CI result of a head is the commit status of that context. `gh pr checks` and the checks of GitHub Actions do not count. The sub session runs `ci.command` on the pushed head, as its brief says, and the command writes the status. For a standalone pull request, see [Local CI](merge-pr.md#local-ci).

Read the status of the head `<sha>` with these lines:

```bash
s=$(gh api --hostname <host> "repos/<repo>/commits/<sha>/status") || exit 1
printf '%s\n' "$s" | jq -r --arg c "$(jq -r .config.ci.status_context "<run directory>/run.json")" '[.statuses[] | select(.context == $c) | .state] | first // "missing"'
```

GitHub gives the newest status of each context. The output is its state, or `missing` when the head has no status of that context. Only `success` passes. **Checks** of the [merge gate](#merge-gate) says when `missing` starts local CI. `pending`, `failure` and `error` fail. A read that exits non-zero or prints nothing is a stop by **GitHub reads**, also at point 1 of [review.md](review.md). The `pause` keeps the point that read in `next`.

## Merge lock

Read the lock with `sh "<skill>/scripts/merge-lock.sh" status "<main checkout>" <limits.stall_minutes>`. See [Runs at the same time](ledger.md#runs-at-the-same-time) for its scope and owner. This pull request holds the lock when the owner matches its run, ledger, slice and number. Each other holder follows [Waiting for the merge lock](SKILL.md#waiting-for-the-merge-lock). An error from a lock command stops the run with `merge_lock_error` and the command output. Preflight stops with the error text.

**Take.** Write the action to take the lock, the observed free `oid` and the point that follows to `next`. For a post-merge take, keep `After the merge` in `next`. Call `sh "<skill>/scripts/merge-lock.sh" acquire "<main checkout>" "<run directory>/run.json" <slice> <number> "<free oid>"` with the `oid` from the free state you read before the checks. On `changed`, read the lock again with `status`. On [Resume](SKILL.md#resume) of a recorded take, start with the fresh `status` read. Use this filter on the successful read. Set `<post-merge take>` to `true` for a post-merge take and `false` for a take in the merge gate.

```bash
jq -c --arg run_id "<run id>" --arg ledger "<run directory>/run.json" --arg slice "<slice>" --argjson pr "<number>" --argjson post_merge "<post-merge take>" '
  if .result == "free" then {result: "restart"}
  elif .result != "held" then error("invalid lock status")
  elif (.owner | .run_id == $run_id and .ledger == $ledger and .slice == $slice and .pr == $pr)
  then {result: (if $post_merge then "owned" else "restart" end), oid}
  else {result: "wait"} end
' <fresh lock status>
```

On `acquired` or `owned`, keep the returned `oid` and write the continuation to `next` before doing it. Use the calling point's wait action on `wait`. A `restart` from a free lock restarts the calling checks. On `restart` with an `oid`, keep that lock. Write `Run the merge gate from Pull request` to `next` and start at point 1. Read the pull request and run the other guards again. Reuse the held lock at **Deploy**. [Resume](SKILL.md#resume) uses this decision after it reconciles the pull request.

**Release.** When this pull request holds the lock, write `Release merge lock <oid> then <full continuation>` to `next`. The continuation names the next step, including its park reason or message when applicable. Then call `sh "<skill>/scripts/merge-lock.sh" release "<main checkout>" "<run directory>/run.json" <slice> <number> "<oid>"`. After `released`, write the continuation to `next` before doing it. On `changed`, read the lock. A different `oid` means the old lock is gone and the run can continue. Leave that new lock alone. If the old `oid` remains, stop with `merge_lock_error`. [Resume](SKILL.md#resume) uses the same release step.

**Before a merge.** Keep the lock through [Rebase](#rebase) and through its `ci.command`. Handle a live or unreadable standalone local CI launch by [Wait for local CI](merge-pr.md#wait-for-local-ci). Keep it through **Checks**, including a pending check, and **Merge**. Release it before parking the slice, sending `CHECKS`, starting a new review round or ending the run. A closed pull request parks by the same release rule. If the run started a merge and cannot read whether it happened, keep the lock for [Resume](SKILL.md#resume). After any release, an open pull request starts the next merge gate from point 1.

## Merge gate

Each approved pull request runs the merge gate, always from its start. It runs after an approved review, after the `pr_open` report of a rebase, on a Resume, for a `deploy_behind` slice whose production is current, and after each wait inside the gate. Points 1 to 4 run before the first take. A pull request that already holds the lock keeps it while it repeats the gate. Each run reads each value again. Between the last read and the merge, wait for nothing.

**Standalone.** An entry with `spec: null` follows [Stop without merging](merge-pr.md#stop-without-merging) whenever this gate would park it. Keep the gate's reason. Follow that stop step for a moved head or a failed check too.

**Merge off.** Read `no_merge` of the ledger at the start of each run of the gate, because a Resume can change it. With `no_merge` true, the gate runs only point 1 and point 3. When no case of point 1 applies and point 3 finds no item, park the slice with `merge_off` and leave the pull request open. Points 2 and 4 to 7 do not run, so the run starts no `gh pr merge` and sends no `REBASE`. The park reasons of [ledger.md](ledger.md#park-reasons) say how the slice continues.

1. **Pull request.** `gh pr view <number> --json state,baseRefName,headRefOid,autoMergeRequest,mergeCommit,isDraft`. Use `approved_sha` for `<expected sha>`. Set `<standalone>` to `true` when the entry has `spec: null`. Pass the pull request's `rebase` or `null` as `<rebase JSON>`. A candidate used by this guard does not become `approved_sha`.

   ```bash
   jq -er --arg base "<base.branch>" --arg head "<expected sha>" --argjson standalone "<standalone>" --argjson rebase "<rebase JSON>" '
     def expected_head:
       if $rebase != null and ($rebase.published or .headRefOid == $rebase.head) then $rebase.head else $head end;
     if .state == "MERGED" then "merged"
     elif .state == "CLOSED" then "closed"
     elif .state != "OPEN" or (.baseRefName | type) != "string" or (.headRefOid | type) != "string"
       or (has("autoMergeRequest") | not) or ($standalone and (.isDraft | type) != "boolean")
     then error("incomplete pull request read")
     elif .baseRefName != $base then "base"
     elif .headRefOid != expected_head then "head"
     elif .autoMergeRequest != null then "auto_merge"
     elif $standalone and .isDraft then "draft"
     else "ready" end
   ' <pull request read>
   ```

   - `ready`: continue to the next point.
   - `merged`: run [After the merge](#after-the-merge).
   - `closed`: release any lock for this pull request. Then write `closed: true` and park the slice with `pr_closed`.
   - `base`: park with `needs_user` and name the base in `reason`.
   - `head`: for a standalone pull request, stop with `needs_user` and give both SHAs. For a slice with a spec, start a new round at point 1 of [review.md](review.md).
   - `auto_merge`: park with `needs_user` and name auto-merge in `reason`. Auto-merge can merge the pull request later without this gate.
   - `draft`: stop with `needs_user` and say that the pull request is a draft.
   - A failed filter is a failed GitHub read.
2. **Merge queue.** `<owner>` and `<name>` are the two parts of `<repo>`:

   ```bash
   gh api --hostname <host> graphql -f query='query($o:String!,$r:String!,$b:String!){repository(owner:$o,name:$r){mergeQueue(branch:$b){id}}}' -f o=<owner> -f r=<name> -f b=<base.branch> \
     --jq 'if .data.repository == null then "unreadable" elif .data.repository.mergeQueue == null then "none" else "queue" end'
   ```

   Exit 0 with `none` passes. `queue` parks the slice with `needs_user`, because a queue merges after this gate, so the run never puts a pull request into a queue. Each other result is a failed read.
3. **User items.** The pull request has none of the items of the section `merge.user_items` of `rules.file` on the base branch. Check each item against `gh pr diff <number>`. Use the last review explanation too when there was a review. A "Scope" bullet that the approved plan gives to a later pull request is not a missing bullet. When an item applies, park the slice with `user_item`, name the item in `reason`, and leave the pull request open.
4. **Deploy.** Read the [merge lock](#merge-lock). If another pull request holds it, write `Wait for merge lock for pull request <number>, then run the merge gate.` in `next`. Go to [Waiting for the merge lock](SKILL.md#waiting-for-the-merge-lock). If free, keep its `oid` for the take before **Base**. Then run these checks:
   - With `ci.workflow`, read the CI push runs of [Deploy state](#deploy-state). Wait for each run that is not completed.
   - With `deploy.workflow`, read the deploy runs and wait for active ones as [Deploy state](#deploy-state) says. Read the production result there. On `failed` with hammer off, write a `pause` with `deploy_failed`.
   - With `deploy.command`, when `deploys` has a record whose `result` is null, wait until that deploy ends, then run the merge gate again. Else read `no_deploy` of the ledger. With `no_deploy` false, read the production commit by [Production by command](#production-by-command). When it is `behind` and hammer is off, write a `pause` with `deploy_failed`. With `no_deploy` true, skip that read.
   - With hammer on and production not current, apply [Guard for migrations](#guard-for-migrations).

   Before acting on a failed check or parking at this point, read the lock again. Wait if another pull request now holds it. If the free `oid` changed, restart the merge gate. Otherwise act on the check.

   If the checks pass and the lock was free, take it as [Merge lock](#merge-lock) says. A successful take with that `oid` proves that no run took the lock during the checks. When the pull request already holds it, continue with the same lock. If `rebase` is not null, return to **Publish** of [Standalone Rebase](merge-pr.md#rebase) to reconcile the candidate. In each other case go to **Base**.
5. **Base.** Read the tip of the base from GitHub, fetch that commit, and check that it is an ancestor of the head:

   ```bash
   tip=$(gh api --hostname <host> "repos/<repo>/git/ref/heads/<base.branch>" --jq .object.sha) && [ -n "$tip" ] || exit 2
   git fetch <base.remote> "$tip" || exit 2
   git merge-base --is-ancestor "$tip" <approved_sha>
   ```

   Exit 0 passes. Exit 1 of the last line means that the tip moved. Go to [Rebase](#rebase) with `<tip>`. Each other failure merges nothing, and writes a `pause` with `github_unreadable`.
6. **Checks.** Use `approved_sha` as the check SHA. [Standalone Rebase](merge-pr.md#rebase) calls this point with its candidate SHA in place of `approved_sha`. For a standalone pull request, before and after the check read, use the **Pull request** point with the check SHA as `<expected sha>`. On any result other than `ready`, follow that result and discard the check read.

   With `ci.status_context`, read the [CI status](#ci-status) of the check SHA. Set `check_status` to that result. Set `standalone_current` to `true` for a standalone pull request without a pending rebase, else `false`.

   ```bash
   case "$check_status" in
     success) printf '%s\n' passed ;;
     missing)
       if [ "$standalone_current" = true ]; then
         printf '%s\n' local_ci
       else printf '%s\n' failed; fi ;;
     *) printf '%s\n' failed ;;
   esac
   ```

   On `local_ci`, use [Local CI](merge-pr.md#local-ci) for the current approved head. On success, start the merge gate again with the same approval. Its fresh status read must pass.

   Without `ci.status_context`, use the GitHub checks. Set `ci_workflow_configured` to `true` when `ci.workflow` is set, else `false`. For a standalone pull request whose `check_wait.head` equals the check SHA, set `check_deadline` to `check_wait.deadline` in epoch seconds. Otherwise set it to `0`.

   ```bash
   check_exit=0
   check_output=$(gh pr checks "<number>" --repo "<host>/<repo>" 2>&1) || check_exit=$?
   case "$check_exit:$check_output" in
     0:*) printf '%s\n' passed ;;
     8:*) printf '%s\n' pending ;;
     *"no checks reported"*)
       if [ "$check_deadline" -gt 0 ]; then
         now=$(date +%s) || exit 1
         if [ "$now" -lt "$check_deadline" ]; then printf '%s\n' registering
         else printf '%s\n' failed; fi
       elif [ "$ci_workflow_configured" = false ]; then printf '%s\n' passed
       else printf '%s\n' failed; fi ;;
     *) printf '%s\n' failed ;;
   esac
   printf '%s\n' "$check_output" >&2
   ```

   For `pending`, wait with `gh pr checks <number> --watch` as [Turns](SKILL.md#turns) waits for a command. Then run the merge gate again. For a standalone rebase candidate, record and return to **Verify** of [Standalone Rebase](merge-pr.md#rebase).

   For `registering`, wait up to 10 seconds or the time left until `check_deadline`, whichever is less. Use the same continuation as `pending`. Keep the lock and the recorded deadline. Read the head and checks again on each wake. At the deadline, an empty result fails. Report that the checks did not appear for the check SHA.

   On failure, name the failed checks in [Stop without merging](merge-pr.md#stop-without-merging) for a standalone pull request. For a slice with a spec, send the `CHECKS` message and write `owner: sub_session`. The fix gives a new head and a new round.
7. **Merge.** Write `merge <number> at <approved_sha>` in `next`. Then run `gh pr merge <number> --repo <host>/<repo> --<merge.method> --match-head-commit <approved_sha>`. The command has no `--auto`. `--match-head-commit` takes the SHA of 40 characters, and GitHub merges only when the head is that SHA. Then run [After the merge](#after-the-merge).

The plugin deletes no branch. The repository setting "Automatically delete head branches" (`delete_branch_on_merge`) deletes the branch of a pull request that GitHub merged. Preflight reads it and names it in its message.

Each merge with `deploy.workflow` deploys. The start of a run is the request of the user to merge and deploy each approved pull request, unless `no_merge` is true. Then a Resume with `--merge` is that request.

## Rebase

Only the **Base** point of the [merge gate](#merge-gate) starts a rebase.

For an entry with `spec: null`, use [Standalone Rebase](merge-pr.md#rebase) while holding the same lock. The steps below are for a slice with a spec.

1. In the worktree, `<old base>` is `git merge-base <tip> <approved_sha>`. The pull request has merge commits when `git rev-list --merges <old base>..<approved_sha>` prints a line. Write `base_sha` (`<old base>`), the `next` "send REBASE", and a new turn out prefix to the ledger, as [Turns](SKILL.md#turns), point 1, says. Send the `REBASE` message of [session-brief.md](session-brief.md) with `<approved_sha>`. Use the merge form when the pull request has merge commits, else the rebase form. Then write the `next` "compare the ranges after the pr_open report" and `owner: sub_session`.
2. A `pr_open` report of a pull request with `base_sha` comes back here, not to a review round. `<new base>` is `git merge-base <base.remote>/<base.branch> <new head>` after a fetch. The shortcut applies only when neither `<base_sha>..<approved_sha>` nor `<new base>..<new head>` has a merge commit, because `git range-diff` leaves out merge commits. With the shortcut, run `git range-diff <base_sha>..<approved_sha> <new base>..<new head>` in the worktree. When each patch is the same (each line of the output has `=`), check the new head by the **Checks** point of the [merge gate](#merge-gate), with the new head in place of `approved_sha`. A pending check waits as that point says, and then this point runs again from its start. When the checks pass, write the new head to `approved_sha`, set `base_sha` to null, and run the merge gate. A failed check sends no `CHECKS` message here. It is one of the other cases. In each other case, set `base_sha` to null and start a new round at point 1 of [review.md](review.md).
3. A `blocked` report after a `REBASE` message with a `DROPPED:` line parks the slice with `needs_user`, when the head on GitHub and the head of the worktree are both `<approved_sha>`. Put the line and the `range-diff` output of the report in `reason`. Another round on that head would get the same rebase. Each other `blocked` report after a `REBASE` message, for example a push that GitHub rejected because the branch has a commit that the worktree has not, sets `base_sha` to null and starts a new round at point 1 of [review.md](review.md).

## After the merge

Use these steps for each merged pull request in the ledger, including a merge by the user. Keep any lock that this pull request holds through the waits.

1. **Confirm.** `gh pr view <number> --json state,baseRefName,mergeCommit,autoMergeRequest,headRefOid,isDraft`. A failed read, including `MERGED` without a merge SHA, writes a `pause` with `github_unreadable` and keeps the action in `next`.
   - `MERGED`: when `baseRefName` is not `base.branch`, release the lock and park the slice with `needs_user` and the base in `reason`. For a standalone entry, use [Stop without merging](merge-pr.md#stop-without-merging) for that park. Else write `merged: true` and that `merge_sha`, with `owner: orchestrator`. Write `After the merge: wait for pull request <number>` in `next` for a new wait. Keep a more specific `After the merge` continuation that the caller already set.
   - `CLOSED`: release the lock. Then write `closed: true` and park with `pr_closed`. For a standalone entry, use [Stop without merging](merge-pr.md#stop-without-merging) for that park.
   - `OPEN`: for a standalone pull request, use [Stop without merging](merge-pr.md#stop-without-merging) with the reason from **Pull request** of the merge gate. If it gives `ready`, report that the merge did not happen. For a slice with a spec, if `autoMergeRequest` is not null, run `gh pr merge <number> --disable-auto`. Then release the lock and park that slice with `needs_user` and the state.
2. **Waits.** Use the first case that applies.
   - If `failures` already records an accepted hammer failure for this merge SHA, slice and pull request, go to **Finish**. If `next` records the decision to accept a failed deploy by command with hammer, continue at point 7 of [Deploy by command](#deploy-by-command).
   - A Resume whose `next` says a newer owned pull request must cover this merge follows **Older merge of the same run** in [Deploy by command](#deploy-by-command).
   - A Resume with `deploy.command` and a recorded lock take for **Take before a command** reads the lock again. Use current ownership for `<locked>`. Run the route filter in [Deploy by command](#deploy-by-command) with the current ledger before following the saved action. On `0`, go to **Finish** before a production read or a command. Follow the route for each other result.
   - A Resume whose `next` records a lock take before a CI rerun follows **Take** in [Merge lock](#merge-lock).
   - For a failed deploy by command on Resume, use the route filter before entering Repair. Follow the result of [Deploy by command](#deploy-by-command), also when `next` records Repair. For a standalone deploy whose `next` records a stale SHA repair and whose route is `1`, enter [Deploy repair](#deploy-repair) without starting a command.
   - For each other record in `deploys` for this `merge_sha`, use the same route filter before reading CI again.
   - A Resume whose `next` records terminal CI repair follows [Deploy repair](#deploy-repair). With `deploy.workflow`, follow the same section when `next` records a failed deploy's Repair.
   - For a standalone pull request with `deploy.workflow`, or when `next` records the production check of an already merged pull request or a lock take or wait for that check, follow [Already merged](#already-merged). Then continue to the next case if that step did not finish or stop the waits.
   - With `ci.workflow` or `deploy.workflow`, wait for the runs of the merge as the rest of this section says. With `deploy.command`, run [Deploy by command](#deploy-by-command) after the `ci.workflow` run passes, or right away without `ci.workflow`.
3. **Finish.** When the waits pass, when there is nothing to wait for, or when hammer mode records a failed deploy in `failures`, release the lock. The continuation is Finish the pull request in [step 6](SKILL.md#6-finish-the-pull-request). This also applies to a parked slice.

### Already merged

Before a standalone `deploy.workflow` wait, keep the held lock or take it by [Merge lock](#merge-lock). Do the same before this production check when `ci.workflow` and `deploy.command` are set and `no_deploy` is false. Keep `After the merge` and the full continuation in `next`. When another pull request holds the lock, wait by [Waiting for the merge lock](SKILL.md#waiting-for-the-merge-lock) and return to **Confirm** with that continuation. On Resume of a recorded take for this check, use **Take** in [Merge lock](#merge-lock) with that continuation.

When `next` is `After the merge: check production for already merged pull request <number>`, check production with `deploy.workflow` or with `ci.workflow` and an enabled `deploy.command`. Read [Production of a merge](#production-of-a-merge). Use **Production outcome** with `allow_containing_sha` true. On `passed`, go to **Finish**. On `unverified`, keep the lock and stop by the failed production read rule of [Deploy repair](#deploy-repair). On `failed`, continue the normal waits. With only `deploy.command`, its **Take before a command** step does this check before any command starts. With deploy off or not configured, continue the normal CI wait or **Finish**.

**Terminal CI failure.** When only CI is due for this merge, including a merge with no deploy configured or enabled, release the lock and stop the run. The release continuation keeps the CI wait in `next` for a later Resume and names the failure for this report. If the CI failure prevents a deploy, keep the lock. Write `After the merge: Repair CI for pull request <number> at <merge_sha>` in `next`, along with the recorded CI action or wait. Keep that original action if repair fails again. Go to step 7 and report the failure.

**The `ci.workflow` run of the merge** is the push run of `gh run list --workflow "<ci.workflow>" --branch <base.branch> --commit <merge_sha> --event push`.

**The deploy of the merge** with `ci.workflow` comes from [Deploy state](#deploy-state). Use the CI attempt that passed for this merge. The filter also accepts a direct deploy of the same branch and SHA.

```bash
jq --arg base "<base.branch>" --arg sha "<merge_sha>" --argjson ci_id "<CI run id>" --argjson attempt "<CI attempt>" '[.[] | select(.source.branch == $base and .source.sha == $sha and (.status != "completed" or .conclusion != "skipped") and (.event != "workflow_run" or (.source.ci_configured == true and .source.ci_event == "push" and .source.ci_conclusion == "success" and .source.ci_id == $ci_id and .source.ci_attempt == $attempt)))] | max_by(.updatedAt)' <deploy list>
```

When this filter matches a `workflow_run` deploy, write `After the merge: wait for deploy <deploy id> from CI <CI run id> attempt <CI attempt> at <merge_sha>` in `next`. On Resume, read that deploy's state and that CI attempt's outcome. Reconcile their source by [Workflow deploy source](#workflow-deploy-source) before continuing its wait. If the saved pair can no longer be matched, try **Workflow wait without a match** before stopping. On a failed read, keep the recorded wait and lock.

When no deploy matches within `deploy.start_limit_minutes`, use the kind `not_started` if no deploy appeared in that window with an unknown source. When a deploy appeared with an unknown source, try **Workflow wait without a match**. If that wait or the saved pair still has no proof, write a `pause` with `github_unreadable`. Name the run in the report and keep the recorded wait and any held lock.

**The deploy of the merge without `ci.workflow`** is the run of `deploy.workflow` for the merge SHA. A rerun or a dispatch gives the merge SHA more than one run, and the run with the latest `updatedAt` counts. Read the runs with the first line, and get the state of the deploy from its output with the filter of the second line:

```bash
gh run list --workflow "<deploy.workflow>" --commit <merge_sha> --limit 100 --json databaseId,status,conclusion,startedAt,updatedAt,url
jq -r 'max_by(.updatedAt) | if . == null then "not_started" elif .status != "completed" then "pending" elif .conclusion == "success" then "success" elif .conclusion == "skipped" then "skipped" else "failed" end' <merge deploy list>
```

Read both lines every 30 seconds, as [Turns](SKILL.md#turns) waits for a command, until the filter gives `success`, `skipped` or `failed`, or the limit of the table passes. A read that exits non-zero gives no state, and the wait reads again. At the limit, the deploy failed with the kind `not_started` when no read found a run, and with the kind `time_limit` in each other case. The match is never unsure.

With `ci.workflow`, wait for each run with this loop, as [Turns](SKILL.md#turns) waits for a command:

```bash
END=$(( $(date +%s) + <limit in seconds> ))
until [ "$(gh run view <workflow run id> --json status --jq .status)" = completed ] || [ "$(date +%s)" -ge "$END" ]; do sleep 30; done
gh run view <workflow run id> --json status,conclusion,attempt,headSha,url
```

| Wait for | Limit |
|---|---|
| The `ci.workflow` run of the merge ends | `ci.limit_minutes` after the merge |
| The deploy run of the merge starts | `deploy.start_limit_minutes` after `ci.workflow` passes, or after the merge without `ci.workflow` |
| The deploy run ends | `deploy.limit_minutes` after it starts |

Without `deploy.workflow`, only the first row applies, and a passed `ci.workflow` run ends the wait. Without `ci.workflow`, the first row does not apply.

**Workflow wait without a match.** Use this only when the pull request holds the lock. Read current CI and deploy activity by [Deploy state](#deploy-state). Wait within the existing limits for active CI on the base and active deploys of the base or unknown source. Read [Production of a merge](#production-of-a-merge) again after that work ends. Use the result from this call, with its winning `deployment` field. Pass `true` as `<production dependencies idle>` only when the activity reads show that none of that work is active. A failed activity read or production read stops by **GitHub reads**. Keep the recorded wait and lock.

```bash
jq -r --argjson idle "<production dependencies idle>" '$idle == true and .result == "verified" and (.deployment | type == "object")' <production result>
```

On `true`, use **Production outcome** of [Production of a merge](#production-of-a-merge). Allow the current base tip only when Resume is continuing a saved workflow wait. On `passed`, report the deployment record and go to **Finish**. In each other case, keep the original handling of the unmatched wait.

**Verify a workflow deploy.** Use this when the deploy workflow completes. If the pull request holds the lock, read [Production of a merge](#production-of-a-merge) and use its **Production outcome**. Allow the current base tip when Resume is continuing this merge's saved workflow wait. For a new wait after a merge started by this call, require the exact merge SHA. A read-only wait for a merge without the lock uses the workflow result. In that case `success` passes, and `skipped` or a failed conclusion gives a failed deploy.

Use `passed` to finish the wait. Use `failed` as a deploy failure with the kind `failed`, or `skipped` if the workflow gives `skipped`. Include the production result in the cause when the run read production. On `unverified`, write a `pause` with `github_unreadable` and keep the recorded wait and lock in either hammer mode. Include a raw workflow failure in the final report with its URL, conclusion and the wait outcome. Use the wait outcome for the hammer rules.

**Hammer mode.** Read `hammer` of the ledger before each step of these waits, because a Resume can change it.

**Hammer off.** For a terminal failure of the CI wait, follow **Terminal CI failure**. For a failed deploy wait, write `After the merge: Repair <number> at <merge_sha>` in `next`, unless `next` already records the stale deploy repair. Keep any held lock. Go to step 7 and put the failed deploy first in the report. When retaining the lock, the notice says the run holds it and gives the Resume command to use after repair. The user decides the revert or the rollback.

**Hammer on.**

1. **`ci.workflow` fails.** Follow [CI rerun](#ci-rerun) once. A second failure, or a run that passes its limit, follows **Terminal CI failure**.
2. **The deploy passes.** Write its run id, or `k` of a deploy by command, to `cleared_by` of each record of `failures` that has none. The pass ships each earlier merge.
3. **The deploy wait fails.** Add one record to `failures` of the ledger with the slice, the pull request, the merge SHA, the run id and URL, the kind (`failed`, `not_started`, `time_limit` or `skipped`), the cause in one sentence, and `unsure` for an unsure match. When the workflow failed, also include the failed job and step from `gh run view <workflow run id> --json jobs` and the last 20 lines of `gh run view <workflow run id> --log-failed`. When the deployment record failed, include its state in the cause. Then go to **Finish**. The user starts the deploy again and decides each revert. [Deploy by command](#deploy-by-command) has the record of a failed deploy by command.

### CI rerun

Read `status,conclusion,attempt` with `gh run view <workflow run id> --repo <host>/<repo> --json status,conclusion,attempt`. Keep the attempt that failed as `<observed attempt>`. When Resume or a lock wait already recorded an attempt, keep that value. Read `hammer` of the ledger. Apply the wait and stop rules below before taking a lock. Only a rerun of the same failed attempt with hammer on can need a new lock.

With `deploy.workflow`, a passing rerun can start a deploy. Take the [merge lock](#merge-lock) for this merged pull request before starting the rerun. A read-only CI wait needs no lock. When taking a free lock, keep the observed run and attempt in `next` with the take. When another run holds the lock, write `After the merge: wait for merge lock for pull request <number>, then recheck CI run <workflow run id> at attempt <observed attempt>` in `next`. Follow [Waiting for the merge lock](SKILL.md#waiting-for-the-merge-lock). For a different holder of this run, follow [Give post-merge work the lock](SKILL.md#give-post-merge-work-the-lock) with the same CI continuation. Repeat these reads when the wait ends.

Once holding the lock with `deploy.workflow`, read [Production of a merge](#production-of-a-merge). When production has this merge or a newer commit that contains it, go to **Finish**. When the base tip differs from the merge SHA and production still lacks it, release the lock with the CI repair step as the continuation. Keep the observed attempt in that step. Write a `pause` with `deploy_failed` and name the base tip in the report. A rerun of the older merge could deploy an older commit. On a failed production read, stop with `github_unreadable` and keep the recorded action and lock.

Read `hammer` and the deploy config from the ledger again. Read `status,conclusion,attempt` of the CI run again. Let `<workflow deploy>` be true when `deploy.workflow` is set. Let `<owned by this pull request>` be true only when the lock owner matches this pull request as [Merge lock](#merge-lock) says. After a valid read, use this filter. Start the rerun only when it exits 0 and prints `true`.

```bash
jq -r --argjson hammer "<hammer>" --argjson workflow "<workflow deploy>" --argjson locked "<owned by this pull request>" --argjson attempt "<observed attempt>" '$hammer and ($locked or ($workflow | not)) and .status == "completed" and (.conclusion | type == "string" and . != "" and . != "success") and (.attempt | type == "number" and . > 0 and . == $attempt)' <fresh CI read>
```

If the run passed, continue its waits. If the attempt advanced, wait for that attempt as the one rerun. Keep the observed attempt in `next` so Resume can recognize it. When the same attempt is still pending, wait for its result again. When hammer is off, follow its rules. A failed read, a missing status or attempt, or a completed run without a conclusion stops as a GitHub read error.

On `true`, write `After the merge: rerun <workflow run id> from attempt <observed attempt>` in `next`. Then run `gh run rerun <workflow run id> --repo <host>/<repo> --failed` once. The wait reads `status,attempt`. Only an attempt above the recorded one is the result of the rerun. Keep any lock through the post-merge waits.

## Production of a merge

With `deploy.workflow`, wait for an active deploy of the base or of unknown source with the limits of [After the merge](#after-the-merge). Then read the production result in [Deploy state](#deploy-state) and fetch the tip of the base. With `deploy.command`, fetch the tip of the base and read [Production by command](#production-by-command) with that tip. Its `current` and `behind` results give a verified SHA. A failed read or fetch gives no proof. A valid production SHA is on the base. Check ancestry with `git -C "<main checkout>" merge-base --is-ancestor "<ancestor sha>" "<descendant sha>"`. Exit 0 proves ancestry. Exit 1 means there is no ancestry.

**Production outcome.** Set `production_result` and `production_sha` to the result and SHA of the read. Use `verified` for a verified SHA and `unverified` for a failed read or fetch. Set `tip` to the fetched tip and `merge_sha` to the confirmed merge SHA. Set `allow_current_tip` to `true` only where the caller allows the current base tip. Set `allow_containing_sha` to `true` only where the caller allows any verified production SHA that contains the merge. Use `main_checkout` for the main checkout path.

```bash
case "$production_result" in
  verified)
    if [ "$production_sha" = "$merge_sha" ]; then
      printf '%s\n' passed
    elif [ "${allow_containing_sha:-false}" = true ] || { [ "$allow_current_tip" = true ] && [ "$production_sha" = "$tip" ]; }; then
      if git -C "$main_checkout" merge-base --is-ancestor "$merge_sha" "$production_sha"; then
        printf '%s\n' passed
      else
        case "$?" in
          1) printf '%s\n' failed ;;
          *) printf '%s\n' unverified ;;
        esac
      fi
    else
      printf '%s\n' failed
    fi ;;
  failed|none) printf '%s\n' failed ;;
  *) printf '%s\n' unverified ;;
esac
```

## Deploy repair

When `next` records terminal CI repair and `no_deploy` is true, continue the recorded CI checks and any recorded rerun without fetching the base or reading production. Keep any recorded attempt in `next`. If CI passes, continue from the end of the CI wait in [After the merge](#after-the-merge). If a terminal CI failure remains, follow its **Terminal CI failure** rule.

For each other repair, read [Production of a merge](#production-of-a-merge) and use its **Production outcome** with `allow_current_tip` true. For a standalone deploy by command, use `allow_containing_sha` true too. On `passed`, go to **Finish** in [After the merge](#after-the-merge). Keep the old record of a failed deploy by command. On `unverified`, follow the failed-read rule below. On `failed`, follow the rule for this repair.

- **Failed deploy.** Read production on Resume when `next` records Repair or a record of `deploys` shows a failed deploy for the held merge. A Resume with `--no-merge` or `--no-deploy` still checks a failed deploy whose lock it holds. The holder needs proof of the repair even when Resume switches to hammer. Without proof keep the lock and report the failed repair at step 7. Keep the recorded Repair or write it to `next`. For a failed deploy with no lock, follow the failed deploy rule for the current hammer mode. A failed command in this case uses point 7 and records the hammer decision first when hammer is on. Repair itself starts no deploy.
- **Terminal CI failure.** A repair can pass after the user deploys by hand, even when the original CI still failed. When the read succeeds without proof of repair, continue the recorded CI checks and any recorded rerun. If CI passes, continue the normal waits and deploy. If CI still has a terminal failure, keep the terminal CI action and lock.

On `unverified` or a failed production read, keep the lock and the recorded repair. Write a `pause` with `github_unreadable` for a failed GitHub read or base check, or `production_unreadable` as [Production by command](#production-by-command) says.

## Deploy by command

With `deploy.command`, the run can deploy a merge from the machine. [After the merge](#after-the-merge) runs these points one time for each `merge_sha`. When `deploys` has a record with this `merge_sha`, continue it. Let `<locked>` be a JSON boolean that is true only when this pull request holds the lock. The filter gives the next point. `1` means that no record exists. `0` means that the run starts no deploy for this merge and its deploy wait passes:

```bash
jq -r --arg m "<merge_sha>" --argjson locked "<locked>" '.no_deploy as $off | [.deploys[] | select(.merge_sha == $m)] | first | if . == null then (if $off then 0 else 1 end) elif .result == "passed" then 7 elif .started == null and .result == null then 2 elif .result == null then 4 elif $off and ($locked | not) then 0 else 8 end' "<run directory>/run.json"
```

**Deploy off.** With `no_deploy` true, the filter prints `0` for a merge without a record and for a past failure whose pull request has no lock. A failed deploy whose pull request holds the lock goes to point 8. A record whose `result` is null continues to its result at point 2 or point 4. A merge finished with `0` gets no deploy later, also after a Resume with `--deploy`. The [final report](#final-report) says when the user deploys the tip of the base.

**Take before a command.** Points 1 and 2 need this pull request's lock. This also applies to a merge by the user and to a merge recorded before the lock existed. When the lock is free, take it by [Merge lock](#merge-lock). Name `deploy.command` in the take so Resume uses the route in [After the merge](#after-the-merge). When another pull request holds it, write `After the merge: wait for merge lock for pull request <number>` in `next`. Use [Waiting for the merge lock](SKILL.md#waiting-for-the-merge-lock), then run [After the merge](#after-the-merge) again. When point 4 finds that a recorded command never ran, it goes back through this check before points 2 and 3.

Once the lock is held, read [Production of a merge](#production-of-a-merge). On a failed read, stop as [Production by command](#production-by-command) says. If the valid production SHA equals or contains the merge SHA, the deploy wait passes without a command. If a record already exists for that command, keep it. Write `result: passed`, `exit: null`, the observed SHA to `version`, and the time to `ended`. Then go to point 6 for a worktree that already exists and go to point 7.

**Stale standalone deploy.** For a standalone pull request, if the merge is absent from production and `merge_sha` differs from the fetched base tip, go to the failed deploy wait of **Hammer off**. Record `After the merge: Repair stale deploy for pull request <number> at <merge_sha>` in `next` and name the tip and the merge SHA in the report. For a command already recorded but never started, set its `result` to `failed` and its `ended` to the time of this check.

**Final base check.** Fetch the base branch again and compare the newly fetched tip:

```bash
git -C "<main checkout>" fetch --no-tags "<base.remote>" "refs/heads/<base.branch>" || exit 1
tip=$(git -C "<main checkout>" rev-parse --verify 'FETCH_HEAD^{commit}') || exit 1
printf '%s\n' "$tip"
[ "$tip" = "<merge_sha>" ] || exit 2
```

On exit 2, use **Stale standalone deploy** with that tip. On a failed fetch or commit read, stop by **GitHub reads**.

**Older merge of the same run.** When this run holds the lock for another pull request, use [Give post-merge work the lock](SKILL.md#give-post-merge-work-the-lock). With a confirmed newer owner whose merge SHA contains this merge, write `After the merge: wait for owned pull request <owner number> to cover pull request <number>`. In the ordered list of [Resume](SKILL.md#resume), keep each earlier read-only wait in place and skip this local deploy until the owner finishes. Resume reads that marker even after the owner releases the lock. Read production and check if it contains the older merge by **Take before a command**. If it does, finish the waits. Otherwise keep its `next`, write a `pause` with `deploy_failed`, and say that the user needs to repair production. An older deploy would replace the newer release.

1. **Record.** Add 1 to `deploy` of the ledger. `<k>` is the new value. `<deploy worktree>` is the absolute path `<main checkout>/<worktree_dir>/<run id>.deploy-<k>`, by the pattern of a [probe](SKILL.md#probes). `<out prefix>` is `<run directory>/deploy-<k>`. Add a record to `deploys` with `k`, `slice`, `pr`, `merge_sha`, `<out prefix>.log` in `log`, and null in `started`, `ended`, `exit`, `version` and `result`. Write `After the merge: deploy <k> of <merge_sha>` in `next`, and write the ledger.
2. **Worktree.** On Resume of a standalone command that has not started, repeat **Take before a command** before continuing here. For a standalone pull request, run **Final base check**. For a slice, run `git fetch <base.remote> <base.branch>`.

   Then create a detached worktree at the merge SHA. No Git hook of the repository runs. When the path exists from an earlier try of this deploy, use it. On failure, write `failed` to `result` and the time to `ended` with the same `next` rule as point 5. Go to point 7 with the output as the cause:

   ```bash
   git -C "<main checkout>" -c core.hooksPath=/dev/null worktree add --detach "<deploy worktree>" <merge_sha>
   ```

3. **Start.** Write the time in epoch seconds to `started` of the record, and write the ledger. Then run [deploy.sh](scripts/deploy.sh) as a detached process. `<limit seconds>` is `deploy.limit_minutes` times 60:

   ```bash
   nohup sh "<skill>/scripts/deploy.sh" "<run directory>/run.json" "<out prefix>" "<deploy worktree>" <limit seconds> > "<out prefix>.out" 2>&1 &
   ```

   `deploy.sh` runs `deploy.command` of the ledger with `sh -c` in the worktree, with its output in `<out prefix>.log`. The command starts only after `<out prefix>.pid` exists, in the format of the [adapter contract](adapters/README.md). At the time limit, `deploy.sh` reads `ps -A -o pid= -o ppid=` one time and sends TERM to the command and to each process below it. After `SHIP_FEATURES_STOP_GRACE` seconds, default 30, it sends KILL to each of them that still runs with the same start. Then it writes `<out prefix>.result.json` with `exit`, `time_limit` and `log`, and last `<out prefix>.exit`. Its own exit is 124 at the time limit, else the exit of the command.
4. **Wait.** Run `sh "<skill>/scripts/wait.sh" "<out prefix>" <started> <limit> 0` as [Turns](SKILL.md#turns), point 3, says. `done` and `stopped` go to point 5. `timeout` waits again, because `deploy.sh` keeps its own time limit. `not_started` runs points 2 and 3 again, because the command never runs without its `.pid`. For `dead`, write a failed result and its `next` as in point 5, with the cause "the deploy process ended without an exit". Then go to point 7. `unknown` follows its row of the table of [Turns](SKILL.md#turns).
5. **Check.** Read the production commit as [Production by command](#production-by-command) says, with `<merge_sha>` as `<tip>`. The deploy passed when `<out prefix>.result.json` has `exit` 0 and `time_limit` false, and the read gives `current`. Each other case is a failed deploy, also a failed read, which writes no `pause` here. Write the time in epoch seconds to `ended`, `exit` of `.result.json` to `exit`, `output` of the read to `version`, and `passed`, `time_limit` or `failed` to `result`. For a failure, record the route for the current hammer mode in the same write. With hammer off write `After the merge: Repair <number> at <merge_sha>`. With hammer on write `After the merge: record hammer failure for pull request <number>`.
6. **Remove.** Remove the worktree, also after a failed deploy. When the remove fails, name the path in the final report for the user to remove:

   ```bash
   git -C "<main checkout>" worktree remove --force "<deploy worktree>"
   ```

7. **Result.** A passed deploy is a passed wait of [After the merge](#after-the-merge), point 2. When the command passed and hammer is on, write `<k>` to `cleared_by` of each record of `failures` that has none. A record with `exit: null` from **Take before a command** clears no failure. When `next` records a hammer failure, add one record to `failures` when it has none with this merge SHA. Give the record the slice, the pull request, the merge SHA, the kind `time_limit` or `failed`, null in `workflow_run_id` and `workflow_run_url`, its log in `log`, the cause in one sentence, `unsure` false and `cleared_by` null. Then go to **Finish**. Each other failed deploy stops the run by **Hammer off**.
8. **Repair.** A record with `failed` or `time_limit` comes from an earlier call. Use [Deploy repair](#deploy-repair) for it, or point 7 when the deploy just failed.

## Guard for migrations

`deploy.guard` of the config. While production is not current, production runs a release that is several merges old. A deploy that fails after its migrations ran moves the schema and keeps the old code.

At the **Deploy** point of the [merge gate](#merge-gate), read each file of `gh pr diff <number> --name-only` under a path of `deploy.guard.paths`. Park the slice with `deploy_behind` and leave the pull request open when a file does one of the things in `deploy.guard.rules`. `git show <production commit>:<deploy.guard.schema_file>` is the schema on production. When `deploy.guard` is set, a changed file matches `deploy.guard.paths`, and there is no production commit, the schema on production is unknown. Then park the slice with `needs_user` before the rules of `deploy.guard.rules`, leave the pull request open, and write in `reason` that no deploy run passed, so the guard has no schema to compare.

Each slice that needs the parked slice stays `waiting`. Each other slice continues. On a later turn, a slice with `deploy_behind` runs the [merge gate](#merge-gate) when production is current. The park holds nothing that another run waits for.

## Final report

With `deploy.workflow` and `deploy.command` null, or with `no_deploy` true, the run deploys nothing. The final report has a merge section right after the run id:

- Each merged pull request of the run, with its `merge_sha`, or the line that the run merged nothing.
- The tip of `<base>` after a fetch, and whether it is ready to deploy. The tip is ready only when it is the `merge_sha` of a pull request of the run and, with `ci.workflow`, the newest run of `gh run list --workflow "<ci.workflow>" --commit <tip> --event push --json status,conclusion` has the status `completed` and the conclusion `success`. Then the user deploys this commit. With `no_deploy` true and `deploy.command`, the section says that `--no-deploy` turned the deploy off, and that the user runs `deploy.command` in a checkout of this commit. In each other case, the section says that the tip is not ready to deploy, and names the cause: a run of `ci.workflow` that failed or did not end, a read that failed, or a tip that the run did not merge.

With hammer on, or with `deploy.command` and `no_deploy` false, the final report has a deploy section right after the run id:

- The production commit and the tip of `<base>`, after a fetch. With `deploy.command`, a new read of [Production by command](#production-by-command) gives the production commit.
- Each merged pull request of the run whose `merge_sha` is not an ancestor of the production commit. `git merge-base --is-ancestor <merge_sha> <production commit>` gives the answer.
- Each record of `failures`, with its cause, its run URL, `unsure` and `cleared_by`.
- With `deploy.command`, each record of `deploys` whose `result` is not `passed`, with its `result`, its `exit` and the path of its log. The report copies no line of the log. After `time_limit`, it says that the deploy tool can keep a lock on the server.
- Each slice that is parked with `deploy_behind`.
- The steps for the user after the fix: the deploy documentation of the repository, and `gh workflow run "<deploy.workflow>"` to deploy the tip again. With `deploy.command`, run `deploy.command` in a checkout of the tip.
- With hammer on, the sentence that no slice of the run was tested on production.
