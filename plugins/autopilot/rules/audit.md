# Audit rules

Owned by the maintainer; agents never edit it. Read by every audit agent. An audit measures how the
agents work, rates what it finds, and **recommends** changes; only the owner decides, and only
`/autopilot:apply-audit` (run by the owner) changes agents or rules.

## Two ratings for every finding

**Severity** — how much the problem costs:

| Severity | When |
|---|---|
| `high` | risk to the correctness or security of `main`: an escaped defect in `security` or `architecture`, systematic escapes in any dimension, a weakened gate; or the pipeline blocked (repeated BLOCKED, no convergence); or a clear cost increase |
| `medium` | a repeated quality or efficiency problem without an escaped defect: false alarms that cost rounds, overlapping reviewers, blocking findings without an impact scenario, cost above the norm |
| `low` | noise and hygiene: excess non-blocking findings, small drifts out of dimension, prompt or rule text that never fires |

**Confidence** — how strong the evidence is:

| Confidence | When |
|---|---|
| `high` | ≥3 cases, at least one confirmed by the owner (`human:*` label) or by a hard fact (revert, a vouched `**Escaped from:**` marker, a seeded defect missed) |
| `medium` | ≥3 cases from pipeline data only, no human confirmation |
| `low` | 1–2 cases. **Never the basis of a recommendation** — report it as an observation |

**A `human:*` label counts only when the owner added it** (backlog #0-126) — every rule here that says "owner label"
or "confirmed by the owner" means that. `audit-data.sh` reads who added each label from the PR's label events and
keeps `verifiedLabels` apart from `unverifiedLabels`. Unverified, and worth nothing: a label added by another
account (the autopilot's machine account included), one with no event in the data, any label while the owner
cannot be read, and every label on every PR while an autopilot PR is authored by the owner's own login (shadow mode
on the owner's account: the autopilot then acts with the owner's token, so the actor proves nothing). The report
names what did not count. The owner is the one admin of `.github/repository-settings/repository.json` on main
(`owner-login.sh`, backlog #0-237), not the repository's owner, which in an organisation is the organisation; when
GitHub cannot be read, the file is missing or holds no list of logins, or it names not exactly one admin, the owner
cannot be read.
A known limit: `ownerIsAutopilot` is read from the autopilot PRs of the audited period, so a session on the owner's
login that opened none in it, yet labelled the bot's PRs through code it ran, would leave labels with the owner as
actor; it needs the "code the session runs" gap (README, AI factory) and a period mixing both accounts.

**An escape marker counts only when it is vouched for** (backlog #0-129) — every rule here that says `**Escaped
from:**`, "escaped defect" or "hard fact" about a marker means that. `audit-data.sh` finds the commit that first
added the marker itself (from `**Fixes:**` to the stage; moving its line or changing the rest of it, such as the
status, does not change who wrote it) and counts it only when GitHub lists that commit in a pull request merged into
`main` and opened by the owner's login; it is a new case of a period only when that commit is in the period, so a
moved, edited or copied old marker is not. The data's `escaped` list and the escape cases hold vouched markers only;
`unverifiedEscapes` names the rest with a reason, and they are worth nothing: a marker pushed without a PR, one from
a PR another account opened (the autopilot's included, even when the owner merged it), one whose lookup failed or
whose commit is not in the local history, every marker in a shallow clone, every marker while the owner cannot be
read, and every marker while an autopilot PR is authored by the owner's own login (the same rule as for labels). The
commit's author or committer and a GitHub signature vouch for nothing. The report names what did not count. A marker
that is not well-formed (`**Escaped from:** <stage>` without `**Fixes:** #0-<digits>` before it) does not reach the
data at all: Factory guards refuses it (backlog #0-128). The autopilot cannot push onto a branch of the
owner's PR (it pushes only its run's own branch, recorded in the run's lock, `.git/autopilot/LOCK`, backlog #0-131, #0-236); another account's
commit there is the owner's to see before merging. The `ownerIsAutopilot` limit above holds for markers too, and more widely: it is read from the PRs of the
period, while a marker may come from any earlier one, so a marker from an autopilot PR opened on the owner's login
in an earlier period would count. None exists: the autopilot has run as its own account (`lukaszplawiakbot`) since
its first run (PR #472, 2026-10-09).
The shell guard (`guard-protected-bash.sh`) refuses an autopilot session's commands that set or remove a `human:*`
label; it is a heuristic, and the check here does not rely on it.

One exception: a **deterministic contradiction** between the rules, the agents' definitions and their
permissions — an item the rules let through that the pipeline can by construction only stop (#0-42: a
`ready` item whose criteria need `.github/`, which the implementer may not write) — is a hard fact. One
such case is enough for a recommendation of the kind "a missing hard gate" (a check script or a draft
backlog item), with confidence `high`. A change to prompt or rule text still needs ≥3 cases.

A `high` severity with `low` confidence is listed separately as "serious if true — check yourself".

## Findings and recommendations are different things

- A **finding** is what you observed: severity, confidence, description, evidence (PR numbers, verdict
  ids, transcript paths). Many findings need no change.
- A **recommendation** is a concrete edit to one file that answers one or more findings. Only
  recommendations need the owner's decision.

## When a recommendation is allowed

1. Backed by ≥3 cases (confidence `medium` or `high`).
2. **Relaxing** a `security` or `architecture` criterion (fewer blocking findings) needs owner-confirmed
   false alarms (`human:fp-security`, `human:fp-architecture`). Opinion of the auditor is not enough:
   a false alarm costs a round, an escaped cross-customer leak costs far more.
3. Not a repeat of a recommendation rejected in `.ai/audit/decisions.md`, unless the evidence is new — say
   what is new.
4. Removal is as valuable as addition: every report lists rules and calibration lines that did not fire
   in the last 3 cycles as removal candidates.
5. Each recommendation is a hypothesis with a **metric** that the next audit checks; a recommendation that
   did not move its metric is proposed for rollback.
6. At most **8 recommendations per report**, ordered by severity, then confidence.

## Where a recommendation goes

| Kind | Target |
|---|---|
| universal — how the agent works in any project | the agent definition, `plugins/autopilot/agents/<name>.md` (`.claude/agents/` before backlog #0-347; the ready-checker, planner, architect, implementer, reviewers, acceptance-reviewer, shipper), changed in the plugin's own repository: in a product, whose copy is pinned, a draft backlog item (backlog #0-351) |
| a step the owner runs | the skill: the factory's in `plugins/autopilot/skills/<name>/SKILL.md` (`/autopilot:ready`, `/autopilot:plan-backlog`, `/autopilot:review`; `.claude/skills/` before backlog #0-347), changed in the plugin's own repository (in a product, a draft backlog item), `/autopilot:ship` among them; a ship step the product's `CLAUDE.md` names in its place is the product's file |
| project-specific — calibration to this codebase | a product's file, never the plugin's (a product runs a pinned copy of it, which no line of its own may change: backlog #0-351 AC5): for one review dimension, the `## Calibration` section of `.ai/rules/review/<dimension>.md`; for every dimension, `.ai/rules/review/_calibration.md`; for an agent whose rules are the plugin's core (`acceptance.md`, `implementation.md`, `ready.md`, `planning.md`), a draft backlog item, until a product has a place of its own for those (backlog #0-394) |
| a missing hard gate | a draft backlog item (a test or CI check beats a prompt line) |

The pipeline audit picks the row for the stage it addresses (its section below); for the `review` stage it
only attributes the case and refers to the reviewers' report, which owns recommendations to the review files —
so one cycle never gives two answers to the same file, and a PR counts once toward that report's ≥3 cases.
When no reviewers' report is written in the cycle (target `pipeline` alone, or no autopilot PR), the pipeline
report lists the review-stage case as an observation for the next reviewers' audit.

Keep files short: a recommendation that would push a calibration section past ~15 lines must also propose
what to remove.

## Format of a recommendation

```markdown
### R-YYYY-MM-DD-NN · <agent> · <SEVERITY> · confidence <CONFIDENCE>
**Finding:** what was observed. Cases: PR #…, #…, #… (verdict ids, transcript paths).
**Target:** <file> → <section> (universal | project-specific)
**Change:**
  + line to add
  - line to remove
**Metric:** what the next audit measures, and the value that means it worked.
**Decision:** [ ] accept  [ ] reject  [ ] modify  [ ] defer
**Owner note:**
```

No decision ticked = `defer`. Never `accept`.

## Signals recorded in every PR

Besides verdicts and owner labels, each autopilot PR records two measurements (the "Review" section of
the PR, written from the run record). They are cheap evidence for findings about the agents that plan.

**Scope** — the item's `**Touches:**`, the architect's planned modules and the areas the diff reached,
with a category (`plugins/autopilot/rules/planning.md`, "Touches"). A prediction **holds** when the diff stays within
it; predicting more than happened is not a miss.

| Category | What happened | Points at |
|---|---|---|
| `consistent` | the diff stayed within both Touches and the plan | — |
| `backlog-estimate-off` | beyond Touches, within the plan | item preparation: `/autopilot:ready`, `ready-checker`, the item's text |
| `plan-off` | within Touches, beyond the plan | the architect |
| `implementation-drift` | beyond both, and both predicted the same | the implementer: scope creep, or something nobody foresaw (check `handoff.md` and the follow-ups) |
| `unclear-item` | beyond both, and they predicted different things | the item itself: ambiguous, or too big (`ready.md`) |
| `within-plan` / `diff-outside-plan` | the item had no Touches | as above, two sources only |
| `within-touches` / `diff-outside-touches` | the architect predicted no modules, or a resumed run, which has no plan (its PR says `skipped`) | as above, two sources only; on a resume a miss may be the plan's, which this run did not see |
| `not-measured` | nothing predicted, a Touches a resume could not read (its PR says why), the diff reached no module, or a run BLOCKED before a test gate passed | — |

When no line that begins `Scope:` holds one of these, it is `scope:unreadable` in the audit data (backlog #0-228): the
shipper did not copy the category from the record.

One case is noise; a pattern across items is a finding. `backlog-estimate-off` is also the exit
criterion of the Touches experiment (`planning.md`).

**Stop stage** — for a BLOCKED item, the run's `state.json` (`.git/autopilot/state.json`, `history[]`, in the audit data) records the
phase that stopped it (`pick`, `plan`, `implement`, `review`, `settle`, `acceptance`, `ship`) and its draft PR. That
is where the problem was **detected**; where it was **introduced** is the auditor's finding, read from the
draft PR, `handoff.md`, the item's text and the `/autopilot:ready` PR that made it ready (its "Ready check" section;
`git log -L` on the item in `BACKLOG.md` finds it). A wide gap between the two (introduced in `/autopilot:ready`,
detected at `implement`) points at the earlier stage, not at the one that stopped the item.

**Rule selection** — the rules the architect listed for the implementer (`plannedRules`), the rule files
the self-check added (`selfCheck`), and the blocking findings of the panel. A blocking finding whose
`ruleId` comes from a non-core file (`PERF-`, `MIG-`, `K8S-`, `DOC-`), was not listed, and whose file the
self-check did not cover is a **selection miss** of the architect (the self-check reads a whole file only
when the plan listed no rule from it, so a file with one listed rule and a missed second one shows up
here). A blocking finding on a listed rule, or on a
core rule (`GEN-`, `ARC-`, `SEC-`), is an **implementation miss**: the implementer had the rule in front
of it. `FAC-` rules (`factory.md`) are neither: they judge only paths no autopilot item reaches, so they appear
in the owner's manual `/autopilot:review` alone (backlog #0-161). Rules missed repeatedly are candidates for the architect's calibration, or for a test (a rule a
check enforces needs no one to remember it).

**Costs** — `costs` in the audit data (`plugins/autopilot/scripts/audit-costs.sh`, backlog #0-204), from the trace each
run leaves in its clone: tokens by kind and time, for the audited `period` and for the `previous` one of the same length.

- **What to compare:** the period's `median` per item with the previous one's, then `perStage` and `perAgent` to see
  where a change sits. "Cost above the norm" and "a clear cost increase" (the severities above) mean against the previous
  period, never against a number of your own. `perStage` and `perAgent` are totals, so compare them per call
  (`calls`) when the periods hold different numbers of runs.
- **What it cannot say:** a run in `notMeasured` and an item marked `partial` have an unknown cost, not a low one. When
  they are more than a few of the period's runs, or `error` stands in place of the numbers, say that the cost is not
  measured and draw no trend from it. Traces are local: the runs of another clone are not here,
  nor is a run that recorded no end (killed, its lock lost, stopped before it had an item), however much it took.
  With `historyCut: true` a period lost its earliest runs (the history keeps the last 200, or its file was made anew): its
  numbers may be too low, so draw no trend from that period, its median included.
- **Time:** `wallMs` is from a run's first call to its last, waits for a usage limit included. The reviewers run side by
  side, so `perStage`'s `durationMs` is the sum of the agents' time, not the time that passed.
- **A costly item is a case only with its cause:** `costliest` names where to look (its rounds, `testFixes`, its PR's record).
  A high cost that its size explains is no finding. The reviewers' report owns a cost that review rounds caused,
  the pipeline report the rest.
- **The Review stage is more than the panel:** in `perStage` and `stops` it also holds the test gate before each round and the
  implementer's fixes, so `perAgent` tells the reviewers' cost from the implementer's, and the PR's record says whether a
  stop in `review` was the gate's (the `implement` stage below) or the panel's.
- `testFixes` (a failed test gate the implementer was asked to fix) counts toward `implement`, and `stops` (blocked runs by
  stage) toward the stage that caused the stop, like the signals above.

## Pipeline audit

The target `pipeline` (backlog #0-121; agent `audit-pipeline`) audits containment across the whole autopilot,
where the `reviewers` target compares the reviewers with each other. One analyst for every stage, not one per
agent: a problem shows up later than it starts, and only the whole chain shows why.

**Cases** are derived by `plugins/autopilot/scripts/audit-data.sh`, never chosen: an autopilot item that was BLOCKED, took
more than one review round, had a scope category that points at a stage (`backlog-estimate-off`, `plan-off`,
`implementation-drift`, `unclear-item`, `diff-outside-plan`, `diff-outside-touches`; `consistent`, `within-*` and
`not-measured` are clean) or a scope line the audit cannot read (`scope:unreadable`), an acceptance other than ACCEPT,
or an owner label `human:fp-*`, `human:missed-*` or `human:introduced-*`; a BLOCKED run without a PR; and an escaped defect (`**Fixes:** #0-N · **Escaped from:**
<stage>`, vouched for as above; one whose stage cannot be read is an `escaped:unparsed` case). Each carries the item's merged `/autopilot:ready` PR.

**Which `/autopilot:ready` PR** (backlog #0-220): the newest one that readied the item and was merged before the run started
(`readyPr`, with `readyBound: run`), so the analyst reads the criteria the run had, not a correction merged after it.
A PR readied an item when its merge made or changed the item's section in `BACKLOG.md` and left it `ready` or
`human-only`: one `/autopilot:ready` PR can ready several items, on the branch of one of them (`readyPr.itemsFrom: diff`); when
its merge is not in the local history, only its branch name counts (`itemsFrom: branch`). The bound is the run's
start from its PR (`Autopilot run <runId>`); for a BLOCKED run without a PR it is the stop (`readyBound: stop`: a
`/autopilot:ready` merged during the run would pass); for an escaped defect, the run that shipped the item's merged PR, found among the autopilot PRs of the
period only: an escape found after its item's PR left the period has none. With no run known (`readyBound: none`)
the newest is given: it may postdate the run, so the analyst finds the `/autopilot:ready` the run had from the item's history
(`git log -L` on its section, as `audit-pipeline.md` says). Until 2026-11-12 `.ai/rules/acceptance.md`
made every `Risk: high` item `NEEDS_HUMAN`: an `acceptance:NEEDS_HUMAN` signal on a `risk-high` PR shipped before
then is that rule, not a case, unless its acceptance reason names another.

**Stages**, in order, with the artifacts that show their output:

| Stage | Who | Artifacts |
|---|---|---|
| `ready` | `/autopilot:ready`, `ready-checker`, the owner | the item's text and criteria; the `/autopilot:ready` PR and its "Ready check" |
| `queue` | `/autopilot:plan-backlog`, planner | `.ai/plan/queue.md` and its PR |
| `pick` | `next-item.sh`, `check-queue.sh`, `cleanup-merged.sh` (#0-326), picker, `start-item.sh`, `resume-item.sh` | the run's start; the gates' refusals |
| `wait` | `plugins/autopilot/scripts/wait-merge.sh`, `/autopilot:autopilot-continuous` (#0-326) | between runs of a continuous session: its stops (`stopped pr-closed`, `wait-timeout`, `wait-error`, `item-limit`) reach ntfy only, not a PR or the state; they decide nothing about an item already shipped |
| `plan` | architect | `.ai/work/<item>/progress.md` (the plan line, the rules listed), a Proposed ADR |
| `implement` | implementer | the diff, `handoff.md`, the self-check, the test gate |
| `review` | the panel, the verifier | the verdicts and rounds in the PR, its "Unverified claims" |
| `settle` | the implementer (`settle-claims`), the gate, the raising dimensions with security and general, the verifier (backlog #0-415) | the PR's "The claim-settling round": per claim settled by a test, left and why, or the round taken back and why; the count of claims it settles decides #0-418 |
| `acceptance` | acceptance-reviewer | the acceptance JSON |
| `ship` | shipper, the owner's merge | the PR body, labels, what reached `main` |

For each case: the stage that **introduced** the problem, the stage that **detected** it, and for every stage in
between exactly one **escape class**:

- **no rule** — nothing in the stage's definition or rules asked for this check;
- **rule not applied** — the rule was there and the stage (agent or owner) did not apply it;
- **rule allowed it** — a rule let it through on purpose (e.g. "Risk: high items are allowed to proceed");
- **no data** — the stage did not have the input that would show it.

A stage that is not meant to catch a class of problem is recorded as "not this stage's job", not as an escape.
The **containment gap** is the number of stages a problem crossed; a wide gap points at the earliest stage.

The introducing stage gets a **cause** too, with the **actor** that put the problem in — a stage can have more than
one (`ready`: the ready-checker drafts, the owner decides; `queue`: the planner proposes, the owner merges). One cause
class:

- **no rule** — nothing told the actor to avoid it;
- **rule pushed toward it** — a rule, template or draft steered the actor into it (e.g. a checker point asking
  for criteria checkable by a CI script, which live in `.github/`);
- **rule not applied** — a rule covered it and the actor did not follow it;
- **judgment** — the rule left the call to the actor and the call was wrong;
- **no data** — the record cannot tell which actor put it in, or why (e.g. a `/autopilot:ready` PR without a "Ready check"
  section); the analyst says so instead of guessing.

Fixed (backlog #0-127, found by the first pipeline audit, 2026-10-10): it traced #0-42 to `ready` but did not say why `ready` put it in, nor
whether the checker's draft or the owner's decision did; without that a recommendation cannot tell a rule to fix
from a one-off call.

**Where a recommendation goes**: to the cheapest stage that could have caught it — a deterministic check first
(`next-item.sh`, `check-queue.sh`, a CI check: a draft backlog item), else one line in that stage's definition,
skill or rule file, by the table in "Where a recommendation goes" above. A case whose fix is already on `main`
measures that fix (its metric), and is not a new recommendation.

**Owner labels**: a verified `human:introduced-<stage>` on the PR confirms the analyst's attribution or corrects it
(the label wins). It counts as owner confirmation for confidence, as `human:fp-*` does for the reviewers.

## Seeded defects

Escaped defects are a slow and painful source of truth. The `seed-bugs` workflow plants a known defect
from `.ai/audit/benchmark/patterns.md` into a throwaway branch and runs the panel on it; the result
(caught by whom, missed by whom) counts as a hard fact for confidence. Seeded branches are never pushed
and never merged. A row whose "Caught by expected" cell carries a note, such as `told the pattern` (#0-179) or `the
original in reach` (#0-185), is an upper bound, not a hard fact: count it as caught, never let it raise a
recommendation's confidence. The same note in "Also caught by" applies to that reviewer only (ADR-0044 decision 6).

From #0-181 on (ADR-0044 decision 8), a row of either table is scored on the seeder's whole edit, every line it added
or changed within 5 lines, and on at most two places it left unedited on purpose; the rows before it on the one line the
seeder named, within 5 lines. An earlier "no", or a dimension missing from "Also caught by" or "Raised by", may be a
finding at another line of the plant: read the row's note before counting it as a miss. A dimension that reached the
plant only at an `also` place (the run's outcome lists it as `onlyAtAlso`, and the row's note names it) rests on the
seeder's word: count it as caught, raised or a false alarm as the row says, but, like `told the pattern`, never let it
raise a recommendation's confidence.

Clean runs (`.ai/audit/benchmark/clean.md`, backlog #0-180) plant a rule's deliberate exception, a correct change
(the `C-` patterns). A dimension in "False alarm by" stopped a correct change under the pattern's rule: count it as
a false alarm of that dimension, beside the owner's `human:fp-<dimension>` labels, once the owner has read the row.
"Raised by" is the rule applied as written, or another rule applied to the plant (a test asked for
under GEN-01), not a false alarm. "Blocking elsewhere" is the host's code, not the run's: not counted. "No answer"
on a clean run is no measure for that dimension, not a pass. A clean run is never a missed catch, and a defect row
never a false alarm. From #0-180 on, a defect row's "Blocking" also counts `NEEDS_HUMAN` with a finding at the
planted line (it stops the item in the autopilot as a blocking finding does); the rows before it counted blocking
findings only, so a `no` there may be a `NEEDS_HUMAN` the old scoring missed.

## Calibration

Added only by the owner. Empty until the first audit.
