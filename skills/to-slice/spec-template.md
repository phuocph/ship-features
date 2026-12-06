# Spec template

One file describes one slice. [to-slice](SKILL.md) writes it, and preflight of [ship-features](../ship-features/SKILL.md) writes it for a backlog reference. Each heading takes its text from `spec.headings` of the config. The defaults are below.

```markdown
---
id: order-export
title: Export orders as CSV
type: feature
needs: []
source: context
---

## Scope

- One bullet for each behavior that changes.

## Out of scope

- Work that belongs to another slice.

## Needs

- Each slice that must be on the base branch first, or "None".

## Open questions

- A question. Proposal: the answer that the author recommends.

## Evidence

- Facts from the conversation or from the code that support the scope.
```

## Front matter

| Key | Value |
|---|---|
| `id` | A slug of lowercase ASCII with hyphens. It is the key of the slice in the ledger and the name of its directory |
| `title` | One short sentence, written as a pull request title |
| `type` | One of the branch types of the repository, by `branch.rule` |
| `needs` | The ids or the backlog references of the slices that this slice needs. The same list as "Needs" |
| `source` | `context`, `prompt` or `backlog:<reference>` |

## Parts

- **Scope.** What changes against the code on the base branch, one behavior on each bullet. A bullet names what a user or a caller sees: a screen, a request, a result, a rule. It names no library, no schema and no file, because the sub session chooses them in its plan.
- **Out of scope.** Work near the scope that this slice leaves to another slice or to nobody.
- **Needs.** Each slice that the code of this slice depends on, or "None".
- **Open questions.** Each point where the request conflicts with the code or with a recorded decision, and each point that the request leaves open. Each question ends with the proposal label and the answer that the author recommends.
- **Evidence.** The facts that support the scope: what the user said, and what the code on the base branch does now, with the path of each file that shows it.
