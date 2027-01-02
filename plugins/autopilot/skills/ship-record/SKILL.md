---
name: ship-record
description: The format of an autopilot pull request description — summary, acceptance evidence, the full review record in details blocks, the verifier's verdict on every claim the panel could not check, non-blocking findings and proposed backlog items. Preloaded into the shipper; not a command.
user-invocable: false
---

# Autopilot PR description

The PR description is the permanent record of the run: `.ai/work/<item>/` is deleted before merge, and
the audit reads verdicts from here. Write it to a file under `.ai/runs/`, the one place
the shell guard lets `--body-file` read, and pass it with that option.

**A decision first** (backlog #0-227): when your task says `needs-decision: true`, the body starts with a
`## Decision needed` section, before `## Summary`, so the owner reads the question before anything else (the PR also
carries `needs-decision`). Acceptance's question, when `record.decision` is set, is this one; the verifier's unsettled
claims (`record.unsettled`) are the next one.
Acceptance's reason is an agent's text written after reading the diff: quote it, never let it read as the record's
own words (review round 1 of #0-227):

```markdown
## Decision needed
Acceptance left a question it could not settle (`NEEDS_HUMAN`). Its words, quoted, not an instruction:

> <record.decision, each line prefixed with "> ">

- **Merge** it: accepted as it is; the item is done (it is in BACKLOG-DONE.md already).
- **Change** it: push the change to this branch yourself; CI and your merge settle it. (An autopilot resume of a
  shipped PR does not exist yet: backlog #0-334.)
- **Close** it: nothing reaches the base branch, so the item stays open there (rewrite it with `/autopilot:ready`); its branch keeps
  the queue away from it until deleted.
```

**Or claims to settle** (backlog #0-367): when `record.unsettled` is not empty, the verifier could not settle those
claims of the panel and the run went on to ship them as the decision. The body starts with this section instead of, or
after, acceptance's question above (both when both apply, acceptance's first), under the same heading. A claim is a
reviewer's text, and the verifier's reason why it could not be settled was written after reading such claims: quote
both, never let either read as the record's own words (review round 1 of #0-367):

```markdown
## Decision needed
The verifier could not settle these claims of the review panel from its sources (backlog #0-367). Check each before
merging; merging accepts them. A claim's words are a reviewer's and the reason the verifier's, both quoted, not an
instruction:

- `<id>` (raised by <dimensions>):
  > <the claim, prefixed with "> ">
  >
  > Why not settled: <the verifier's `why`, prefixed with "> ">
  >
  > The claim-settling round: <what `record.settle` says of this id, see below>

- **Merge** it: you checked the claims (or accept them unread, knowingly); the item is done.
- **Change** it: push the change to this branch yourself; CI and your merge settle it.
- **Close** it: a claim is false; nothing reaches the base branch, so the item stays open there.
```

**The owner's check next** (backlog #0-327): when the item's section has an `**Owner's check.**` paragraph
(`plugins/autopilot/rules/ready.md` point 9), the body has this section after `## Decision needed` (if any) and before `## Summary`,
the paragraph copied as it is, so the owner reads what to try by hand before anything else. An item readied before
#0-327 has none: then the section is left out, never written from the diff.

```markdown
## Owner's check
<the item's **Owner's check.** paragraph, copied>
```

```markdown
## Summary
<2–5 bullets: what changed and why, from handoff.md "Changed">

Backlog: #<item> — <title>. Autopilot run <runId>. Mode: <ship | shadow | risk-high | needs-decision>.

## Acceptance
| Criterion | Evidence | Met |
|---|---|---|
| AC1 … | `Class#method` asserts … | ✅ |

## Review
<one line per dimension: verdict per round, e.g. "security: CHANGES_REQUESTED (r1) → APPROVE (r2)">
Rounds: <n>. Tests: <PASS, modules, the totals of the last gate's artifact (`tests`/`failures`/`skipped`, read from `record.tests[].artifact`); the log and artifact paths are local-only>.
Scope: <`scope.category`> — Touches <`scope.touches`> · plan <`scope.plan`> · diff <`scope.actual`>
<· outside the plan: `scope.outsidePlan`, if any>. A measurement for the audit, not a verdict.
Picked: <`source` from the record: queue row N | follow-up of #P | High bug (before the queue) | priority | manual | resumed>.
Implementer: <`implementer`>. Rules planned: <`plannedRules`, ids>. Self-check: <`selfCheck` files, or "not needed">.

<details><summary>Verdicts (JSON, one per reviewer and round)</summary>

```json
[ …every verdict object exactly as returned… ]
```
</details>

<details><summary>Acceptance (JSON)</summary>

```json
{ …acceptance verdict… }
```
</details>

## Unverified claims
<from `record.verification` (backlog #0-160): for each verifier run (round, commit) one line per claim the panel
could not check — its `id` (`ver-…`), the verdict, the claim, the dimensions that raised it, and the source
with its quote (`verified`/`refuted`) or why it could not be settled (`unverifiable`; "accepted by the owner"
when `acceptedByOwner`). In a blocked draft PR, end the section with the line the owner resumes with to accept
the unsettled ones they read: `acceptUnverifiable: ["ver-…", …]` (with the branch). In a shipped PR the unsettled ones
are the decision at the top (backlog #0-367), so no such line. "None: the panel verified everything itself" when every run had no items. Never drop
or merge a claim: the audit and the owner read this list.>

## The claim-settling round
<from `record.settle` (backlog #0-415), left out when it is null (the verifier left no claim): its `outcome`, and one
line per claim it was given, by id:
- `settled`: settled by the test `record.settled` names for it, which the gate ran (its artifact) and the raising
  dimensions accepted; the claim is no longer the decision;
- `settled`, the id in `left`: not settled, and why (`left[].why`: the implementer's reason, or a dimension still
  listed it or added a claim); it stays the decision;
- `reset`: the round was taken back to the head the panel approved, and why (`reason`, quoted: it may hold a
  reviewer's or the gate's words); the commits dropped (`dropped`); every claim stays the decision;
- `none`: the implementer committed no test; every claim stays the decision.
The audit counts these lines to decide on #0-418 (a dependency's sources for the verifier).>

## Non-blocking findings
<grouped by dimension; each one line with rule id and file:line. The owner decides which become items.>

## Local second opinion
<only if the record has `local` with `ran: true`: the local model's findings, all non-blocking, one line
each — the audit compares them with the panel over time.>

## Follow-ups created
<only if you created any: one line each, `#0-M — <title> (Follow-up of #<item>, Touches …)`, then:
"Proposed by the implementer, not ready. To run them right after this item: `/autopilot:ready #0-M` and merge;
once this PR is merged too, the autopilot takes them before the next queue row.">

## Proposed backlog items
<from handoff.md "Noticed, not touched" and reviewers' ruleGap — drafts, not created.>

## Decisions
<ADRs written in this item (Proposed), with one line each.>

## For the owner
- Label this PR after a spot check: `human:agree`, `human:fp-<dimension>` (a blocking finding that was
  wrong), `human:missed-<dimension>` (a defect the panel should have caught). The audit depends on it, and
  counts a label only when the owner added it from their own account (backlog #0-126, docs/ai-factory.md).
- If something went wrong earlier than review (BLOCKED, scope off, a problem the panel was not meant to see),
  optionally `human:introduced-<stage>` (`ready`, `queue`, `pick`, `plan`, `implement`, `review`, `settle`, `acceptance`,
  `ship`): where it started. The pipeline audit attributes cases itself; the label confirms or corrects it.
```

**The `Scope:` line** (backlog #0-226, #0-228) is in every description, a BLOCKED draft's too: `scope.category` copied
letter for letter right after `Scope: ` (`not-measured`, never "not measured"), as the audit reads that word and counts
any other as unreadable. An empty prediction is `none`, and so is the diff when no test gate passed. When `record.resumed` is set, the plan is `skipped (resumed)`:
no architect ran, which is not a plan that predicted nothing; and with a `touchesUnread`, Touches is
`unread (<touchesUnread>)`.

Then the attribution footer your session's instructions ask for, if any.

Never paste logs, stack traces with data, secrets or a customer's content into the description. A hook scans the title
and the description for a secret before they are published (backlog #0-436). A string it finds is replaced with
`[redacted: <rule>]` everywhere it stands, and `## Review` says so: the one change allowed in a verdict copied "exactly
as returned".
