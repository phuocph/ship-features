.run_id = "20261206-1100-abcd1234"
| .config.sub_session.runner = "desktop"
| .orchestrator.agent = "codex"
| .agent = "codex"
| .models.orchestrator = {agent: "codex", model: null, effort: null}
| .models.sub_session = {agent: "codex", model: null, effort: null, confirmed: false}
| .probe = 0
| .merge_lock_wait = null
| .answers = []
| .deploy = 0
| .deploys = []
| .requested = ["pr-12"]
| .order = .requested
| .slices = {"pr-12": (.slices["order-export"]
    | .spec = null
    | .source = "pull-request"
    | .session_id = null
    | .next = "Verify the published rebase of pull request 12."
    | .turn = 0
    | .out_prefix = null
    | .out_started = null
    | .report_seen = 0
    | .gates_passed = []
    | .prs[0] |= (
        .try = 0
        | .verdict = "correct"
        | .approved_sha = .reviewed_sha
        | .base_sha = "1111111111111111111111111111111111111111"
        | .rebase = {
            head: "3333333333333333333333333333333333333333",
            tip: "4444444444444444444444444444444444444444",
            source_repo: "example/shop",
            source_ref: "refs/heads/feature/order-export",
            published: true
          }
        | .check_wait = {head: .rebase.head, deadline: 1796550000}
      )
  )}
