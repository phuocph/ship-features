# Port map

The skill of this plugin started as a skill of one private project. This file maps each section of that skill to its place in this plugin. "10.7" names a row of the table of changes in the design plan, which this repository does not hold. The rows of that table are named in the last column.

| Old file | Old section | New place |
|---|---|---|
| `SKILL.md` | Models | [SKILL.md](../skills/ship-features/SKILL.md), "Roles", and `models` of [ledger.md](../skills/ship-features/ledger.md). 10.7: no fixed model id, the probe records the default of each CLI |
| `SKILL.md` | State | SKILL.md, "State" and "Which run is mine", and ledger.md, "State directory" |
| `SKILL.md` | 1. Preflight | SKILL.md, "1. Preflight" and "Probes". Fixed project checks moved to `preflight.commands` of [config.md](../skills/ship-features/config.md) |
| `SKILL.md` | 2. Start the sub session | SKILL.md, "2. Start a slice" and "Turns", and the `start` verb of [adapters/README.md](../skills/ship-features/adapters/README.md). 10.6: `limits.parallel` counts the slices in flight of one ledger |
| `SKILL.md` | State, the merge lock and the parallel policy of the last run | SKILL.md, "Limits", and ledger.md, "Runs at the same time". 10.6: runs share no local state |
| `SKILL.md` | 3. Read the report | SKILL.md, "3. Read the report" |
| `SKILL.md` | 4. Review the plan and the design briefs | SKILL.md, "4. Gates", and `gates` of config.md. 10.7: one loop over the gates, `STAGE: <gate name>` |
| `SKILL.md` | 5. Run the Codex review loop | [review.md](../skills/ship-features/review.md) and the `review` verb. 10.7: the loop calls the verb, and each heading names the agent and the model of the reviewer |
| `SKILL.md` | 6. Finish the pull request | SKILL.md, "6. Finish the pull request", and [deploy.md](../skills/ship-features/deploy.md), "Merge gate". 10.6: the merge gate reads GitHub right before the merge, with no lock. 10.7: `ci.workflow` and `deploy.workflow` |
| `SKILL.md` | 7. Continue or stop | SKILL.md, "7. Continue or stop". 10.7: `notify.command` and `report.language` |
| `SKILL.md` | Dry run | SKILL.md, "Dry run" |
| `SKILL.md` | Resume | SKILL.md, "Resume" and the result table of "Turns". 10.7 and 10.8: `wait.sh` reads the `.pid` and `.exit` files and gives `done`, `stopped`, `dead` or `not_started` in place of the app session states. Resume asks the user before it takes a run that another chat wrote in the last 30 minutes |
| `SKILL.md` | Confirm on the first run | SKILL.md, "Not proven by a run". 10.7: one section |
| `SKILL.md` | Later | SKILL.md, "Not proven by a run". 10.7: one section |
| `ledger.md` | Example | ledger.md, "Fields", and [tests/fixtures/run.json](../tests/fixtures/run.json). 10.7: `slices` keyed by id, `run_id`, `agent`, `config`, three roles in `models` |
| `ledger.md` | Fields | ledger.md, "Fields", and [run.schema.json](../skills/ship-features/schemas/run.schema.json) |
| `ledger.md` | Deploy record | deploy.md, "Deploy state". 10.7: no stored record. Each read asks GitHub, and hammer failures go to `failures` of the ledger |
| `ledger.md` | Status values | ledger.md, "Status values" |
| `ledger.md` | Owner | SKILL.md, the result table of "Turns", and `owner` and `next` of ledger.md, "Fields" |
| `ledger.md` | Pause reasons | ledger.md, "Pause reasons", with the new reason `agent_quota` |
| `ledger.md` | Park reasons | ledger.md, "Park reasons" |
| `session-brief.md` | Template | [session-brief.md](../skills/ship-features/session-brief.md), "Template". 10.7: "Branch" became "Setup", and the rule for questions fits each agent |
| `session-brief.md` | Later messages | session-brief.md, "Later messages" and "Replacement setup" |
| `hammer.md` | Deployed commit | deploy.md, "Deploy state", and "The deploy of the merge" of "After the merge" |
| `hammer.md` | After each merge | deploy.md, "After the merge" |
| `hammer.md` | Guard for migrations | deploy.md, "Guard for migrations", with the paths and rules in `deploy.guard` of config.md |
| `hammer.md` | Final report | deploy.md, "Final report" |
| The stall script of the old skill | The whole script | The result `stalled` of [scripts/wait.sh](../skills/ship-features/scripts/wait.sh), and the stall notice of SKILL.md, "Turns". 10.7: no stall process |
