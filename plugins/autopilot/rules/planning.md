# Planning rules: the execution queue

Owned by the maintainer; agents never edit it. Read by `planner` (and `/autopilot:plan-backlog`), `ready-checker`,
`architect` (section "Touches"), `implementer` (section "Follow-ups") and `shipper`.

The planner proposes the order in which backlog items are worked on; the owner approves it by merging the proposal.
It is **one queue for the owner's sessions and the autopilot** (backlog #0-402): the owner's own work (`human-only`
items) stands in it where it belongs, so the order is kept in one place and checked by one script. The planner only proposes: what it may write is limited by a hook, and
`plugins/autopilot/scripts/check-queue.sh` rejects a queue that is inconsistent, whatever the planner thought.
Which item runs next is then decided by code (`plugins/autopilot/scripts/next-item.sh`), from the queue on `main`.

**One item at a time.** The autopilot never works on two items at once (decided 2026-10-09, backlog
#0-114 closed): each item starts from a `main` that contains the previous one, reviewed and merged.

## The queue file

`.ai/plan/queue.md`, human-owned like `.ai/rules/` (CODEOWNERS; the autopilot may not write it). The
part the scripts read is the table between the markers; everything else is for the owner:

```markdown
# Execution queue — <date>

## Target
<what the work is meant to reach, one target at a time, and where its reasons stand>

<!-- queue:start -->
| # | Item | Why here |
|---|---|---|
| 1 | #0-108 | the architecture test first: guards every later item |
| 2 | #0-25 | unblocks #0-28 |
| 3 | #0-28 | needs the version column of #0-25 |
<!-- queue:end -->

## Items
### 1. #0-108 — <title>
<what the item contains, in 2–3 lines> · Touches: <modules> · Risk / Complexity · Why at this position.
…

## Not queued
- #0-N: <why: design not decided, waits for an ADR, too big — split proposed, …>

## Changes to BACKLOG.md in this proposal
- #0-N: Touches added / Depends on #0-M added — <one line why>
```

- **Target** (backlog #0-429): the owner's, in a few sentences; no agent writes or changes it. `/autopilot:direction`
  judges the finished items and the order against it, and judges nothing without one. The autopilot does not read it.
- **Item**: one backlog item per row, `#0-N`. Rows are in execution order; `#` is informational.
- **Group** (optional, a column of its own between `#` and `Item`): a name for rows done as one piece of work, such as
  the packages of a plan; its rows stand together. The columns are read by their header's names, and a queue without
  the column reads as before. An item that is usually one pull request needs none.
- **Strict order**: the autopilot takes the first row that is neither done nor `human-only`. When that row cannot start
  (not `ready`, a dependency not done, its PR waiting for the owner's merge, BLOCKED), nothing starts — the queue does
  not skip ahead. In shadow mode this means one item per merge, which is the point: the next item is built on code the
  owner has reviewed. A `human-only` row is passed over, never chosen; an item that depends on one waits until it is
  done, as on any open dependency.
- **Why here**: one line; the reasoning goes into "Items".

## What may be queued

- `ready` items. An item that is `not-ready` or `proposed` may be queued when the planner thinks it
  should come next anyway: `check-queue.sh` warns, and the queue stops at it until the owner runs `/autopilot:ready`
  on it. Say so in "Why here".
- `human-only` items: the owner's work, in the order with the rest. The autopilot never runs one, so the rules that
  keep the autopilot within bounds do not apply to it: it may be of type `design`, and its Touches may name a protected
  path or work in another repository (it is not checked; see "Touches"). Its dependencies are checked as any row's.
- Never an item of type `design` that is not `human-only` (decide first, in an ADR; then queue the implementation
  item), nor one whose Touches names a protected path: `check-queue.sh` refuses both, and an item the autopilot could
  never finish would stop the queue for good.
- Done items may stay in the table (they are skipped); a new proposal drops them, except a group's, which stay until
  its last row is done ("When to re-plan").

## Order

Hard rule, checked by code: every `**Depends on:**` that is not done is queued **before** the item that
needs it. The order comes from the dependencies first, then from what matters most; **Touches never decides it**
(below). A preference of the owner's that is no dependency ("this package after that one") is the order of the rows,
not a `**Depends on:**`: a dependency says an item cannot start before another is done, and whoever shows the queue
shows it as waiting. **The autopilot keeps the order of the rows it may take, and passes over a `human-only` row**: so
only a `**Depends on:**` holds it back until the owner's item is done. Where it must not start before an item of the
owner's (the owner's own plan comes first), that is a dependency, and it is written as one. Then, in this order of
weight:

(Outside the queue, in code: a ready follow-up of a done item, then a ready bug of Priority `High`, is taken **before**
the next queue row, `next-item.sh`. The High-bug lane is the owner's, for a bug found while testing (ADR-0066 point 3,
backlog #0-329): narrow on purpose, a bug and High, nothing else. So a High bug need not be queued, and queueing one
changes nothing.)

1. **Unblockers and guards first**: an item others depend on, or one that makes later items safer — a
   test, a CI check, an architecture-test rule (#0-108), mutation testing (#0-112) — goes before the items it
   protects. A deterministic check pays off on every item after it.
2. **Priority**: `High`, then `Medium`, then `Low`.
3. **Same module together**: consecutive items in one module share context, and each builds on code
   the previous one just left in a reviewed state.
4. **Small before large** when the rest is equal: early feedback on a cheap item is worth more than a
   long item at the head of the queue.
5. **Risk-high items deliberately placed**: each one waits for the owner's merge, and the queue waits with
   it. Put one where the owner expects to have time for it, not at the head before a weekend.

If you find a dependency the backlog does not record (item B cannot work before A), propose a
`**Depends on:**` for B in "Changes to BACKLOG.md" and queue accordingly.

## Touches

`**Touches:**` is the predicted reach of an item, on its own line under the `**Autopilot:**` line:

```
**Touches:** orders-service (orders.queue, orders.scheduler), common (customer)
```

- Modules: the `modules` of the product's `.factory/autopilot.json`, and its `areas` (which files an area covers is
  `plugins/autopilot/scripts/_backlog.sh`'s: the root files and `.ai/context/` for `root`, the factory's plugin under
  `ci` since backlog #0-346). Anything else, and parentheses that do not balance, is refused by `check-queue.sh` for a
  queued or ready item (backlog #0-201). Packages in parentheses are for the reader, nested ones too; the scripts
  compare the modules, the parts between the top-level commas. The line may wrap: it goes on to the next blank line,
  heading or `**` field (backlog #0-335).
- Determine it from the code, not from the title: the classes, endpoints, topics, migrations and tests
  the item names, found with Grep.

**Two items are not worked on at the same time when they change the same behaviour, or when one changes what the other
builds on** (a shared module, a message's contract, a table), by two sessions or by a session and the autopilot, even in
different files: git reports no conflict there. Sharing a file is fine when the edits are independent and a conflict would
be resolved without rethinking either change (an index, separate sections of a document). In doubt, one after another. The
one that merges second takes in the base branch, runs its checks again and checks that the numbers it took (an item, an
ADR, a migration) are still free (backlog #0-420).

Touches is a forecast of the files, so it is where to start looking, not the answer. One script compares two items'
Touches, the owner's view of the queue (`plugins/autopilot/bin/autopilot-backlog`, backlog #0-403): it warns when two of
the rows in progress, or of the groups it shows that can start, name one path or a path above or below it. A file Touches
names only in words ("the architect's definition") is not compared, nor are the queue's own files, the pin and the
plugin's copy named as a whole, which every item changes; a file or a directory in that copy is compared. The warning
blocks nothing, and nothing orders the queue by it. The autopilot passes over a `human-only` row the owner
may be working on and takes the next one, whatever it touches: where it must keep off the owner's files until that item
is done, that is a `**Depends on:**`. A `human-only` item's Touches is not checked at all (no autopilot runs on it), and an item of work in
another repository names that repository there.

**What it is for: a measurement, never a gate.** The same reach is predicted three times, at different
moments and from different knowledge — the item's Touches (at `/autopilot:ready`, from the item and a search of the
code), the architect's planned modules (just before implementing, after reading the code closely), and
the areas the diff actually reached (`changed-paths.sh`). The autopilot writes all three and a category
into the PR ("Scope"); which pair disagrees says which stage was off (`plugins/autopilot/rules/audit.md`, "Scope").
Nothing is blocked on a mismatch.

**It is an experiment with an exit.** If after three audits the category `backlog-estimate-off` (the
diff went beyond Touches but stayed within the plan) has never led to a finding, or never changed anything in how items
are prepared, the owner removes the Touches requirement from `ready.md` and keeps the comparison of plan
and diff alone.

## Follow-ups

Work that an item shows is needed, but that is not part of the item:

- **The item cannot meet its own criteria without it** → not a follow-up: the item is BLOCKED (the
  architect or implementer proposes the split) and the owner decides.
- **The item is complete, and the further work completes or extends it** (the next step of the same
  change, a related fix the change made possible or necessary) → a follow-up. The implementer describes
  it in `handoff.md` under "Follow-up needed"; the shipper turns each entry into a backlog item with
  `**Autopilot:** proposed`, `**Depends on:**` and `**Follow-up of:**` the parent, in the parent's PR.
- **An unrelated defect noticed on the way** → "Noticed, not touched" (a proposal in the PR, no item).
- At most 3 follow-ups per item. More means the item was scoped wrong: the implementer stops the item
  instead (BLOCKED, "mis-scoped: <split>").
- A follow-up runs only after the owner approves it: `/autopilot:ready #0-N` (and the merge of that change). Once
  `ready`, and once its parent is done, it is taken **before** a High bug and the next queue row (`next-item.sh`), so it
  runs right after the item it came from, without a new plan.

**An item added in the owner's session** (a review's follow-up, a research's, a challenge's) gets its place in the same
change: a row of the queue, or a line under "Not queued" with why it has none (backlog #0-429). A product may say in its
`CLAUDE.md` which of the two is the default. The autopilot's follow-ups above are outside this: an agent cannot write the
queue, and they have a lane of their own.

## When to re-plan

The queue is done (`next-item.sh` says so), a BLOCKED item changes what can follow, an audit or an ADR
changes priorities, or several new items became `ready`. Run `/autopilot:plan-backlog`; the new proposal replaces
the queue's other rows, and keeps every group the owner put in it (rows with a `Group`, done rows too) until the last
row of the group is done: such a plan is ordered already and moves whole. The planner's own rows come after the kept
groups, unless a dependency puts one earlier: 5 to 15 of them, besides the groups; what is further away keeps its
priority only.

Whether the queue still leads to its target is asked by `/autopilot:direction` (backlog #0-429), which the owner starts:
it judges the items closed and added since its last report, the order of the next open groups and any drift from a
decision, and proposes at most 8 changes. It does not write a new queue. `autopilot-backlog` shows how many items were
closed since the last report.

## Calibration

Added only by `/autopilot:apply-audit` from accepted audit recommendations. Empty until the first audit of the
planner.
