# Definition of ready

Owned by the maintainer; agents never edit it. A backlog item gets `**Autopilot:** ready` only from the
owner, and only when everything below holds. The `/autopilot:ready` skill (and the `ready-checker` agent behind it)
checks an item against this list and drafts what is missing; it never sets `ready` itself.

Most failures of an unattended run are decided before it starts: an item that a human would have to
clarify in round 3 should have been clarified before the picker ever saw it.

## An item is ready when

1. **Numbered acceptance criteria** (`AC1.`, `AC2.`, …), each checkable by a test or a CI check script
   (`plugins/autopilot/rules/acceptance.md`) — not by a command someone runs by hand. "Works correctly", "is robust",
   "is clean" are not criteria. A *new* CI check script or workflow step lives in `.github/`, which the
   autopilot cannot write (point 3): such a criterion makes the item human-only, or the owner adds the
   check first and the criterion then refers to it (a criterion may name an existing check).
2. **No open decision.** The item's `design` questions are answered in the item or an ADR. An item of type
   `design` is never ready as such: the decision is taken first (by the owner, recorded in an ADR), then
   the implementation becomes a ready item.
   What was decided stands in one paragraph, `**Approach (decided).**`, confirmed by the owner: the existing mechanism
   the change follows, where it goes, and what to avoid. A direction, not a list of steps; one sentence is enough for
   a local edit. The architect follows it, so it holds what was decided and nothing that was not: an item whose
   approach is still "to decide", or whose text elsewhere says otherwise, is not ready. Fixed (backlog #0-383): #0-73
   was ready with an Approach the owner had just refused, the refusal only in its `**Ready check.**`.
3. **No irreversible step left to the autopilot.** Any of these makes an item `Risk: high` (owner merges)
   or not ready at all:
   - a destructive or contract-breaking migration (drop, rename, narrowing, a `NOT NULL` without
     default on an existing table);
   - a change to an API or a message contract another service or the frontend consumes;
   - a change to authentication, the shared security chains (and any fork of them), the shared mechanism that keeps
     customers' data apart, the operator's API, or a customer's status and its lifecycle (suspension, offboarding, any
     new state or transition): a change to the control itself, its shared code or configuration, not to code that
     applies it unchanged (a new scoped query, a consumer that resolves its customer as the others do); a change to how
     one place applies it, or one that removes it there, is a change to the control (the list this point named before #0-348 step 4c.2, in general words; the product's `CLAUDE.md` says
     what each is here);
   - a new dependency, build plugin or repository, external service, or GitHub workflow;
   - anything in a path of `.ai/rules/protected-paths.md`.

   `Risk: high` only says who merges; it does not let the autopilot write anything. An item that must
   **write** a path of `.ai/rules/protected-paths.md` (or `CLAUDE.md` outside its `agent-editable`
   blocks) is not autopilot work: make it `human-only`, or split it so the owner does that part first. Name
   such a path explicitly in `**Touches:**` (in the parentheses: `ci (.github/scripts)`, not only `ci`):
   `next-item.sh` and `check-queue.sh` then refuse the item before any agent runs. Fixed (backlog #0-122; #0-42's run, draft PR
   #477): an item marked ready with `Risk: high` and a new `.github/scripts` check in its criteria could only
   end BLOCKED at the implementer.
4. **Small enough for one PR**: one module that is not one of `sharedModules`, plus one shared module holding code
   (one of `sharedModules`, never a build-only parent) at most, no more than about 400 changed
   production lines expected, at most 3 review rounds plausible. Bigger items are split first.
5. **Dependencies named** (`**Depends on:**`) and all of them `Done`.
6. **No conflict with an ADR**, or the ADR that changes it exists.
7. **Risk and complexity set** (`**Risk:** low|high`, `**Complexity:** low|medium|high`).
   `Complexity: low` = a local edit in one class or file with an obvious test; only such items may go to
   the optional local-model implementer.
8. **Touches set**: a `**Touches:**` line with the modules (and packages) the change is expected to
   reach, determined from the code (`plugins/autopilot/rules/planning.md`, "Touches"). It is a measurement, not a
   limit: the autopilot compares it with the architect's plan and with the diff, and records the result
   in the PR. An experiment with an exit criterion (`planning.md`).
   It includes the files a convention makes the change write, not only the code: an item that adds, removes
   or weakens a security control, or closes a gap, updates README "Infrastructure Hardening" (CLAUDE.md
   "Security inventory") — list `root (README.md "Infrastructure Hardening")` and give it a criterion; an item
   that creates knowledge not inferable from the source, or a decision, writes `.ai/context/` or an ADR in
   `.ai/decisions/` (CLAUDE.md "`.ai/`") — list `root (.ai/context/…)` and give it a criterion.
   Fixed (backlog #0-125): `/autopilot:ready #0-124` left it out, and the run recorded `backlog-estimate-off` (PR #482).
9. **The owner's check**: a `**Owner's check.**` paragraph at the end of the item's section, before its `**Ready
   check.**`, one or two lines — how the owner checks the change by hand once it is merged (where to click or which
   call to make, and what to see). It is never an acceptance criterion: a step someone does by hand is no evidence
   (`acceptance.md`), and acceptance judges only the numbered criteria, which this paragraph is not; the shipper puts
   it in the PR, after `## Decision needed` (if any) and before `## Summary`, where the owner reviews from the phone.
10. **A defect says how it shows**: an item of Type `bug`, or of Type `security` that fixes a defect, has a
   `**Reproduction.**` paragraph with the steps, an `Expected:` line and an `Evidence:` line (a log line, a status
   code, a screenshot described in words), and `AC1.` is a regression test that fails without the fix (GEN-06). This
   repository is public and `BACKLOG.md` stays in its history, so:
   - the evidence carries **no customer's data**: no identifier of a customer, whatever the product calls it (an
     account, an organisation, a workspace: its id, whether a UUID or a readable name), no e-mail address, message or alert text, payload or
     token (the product's `CLAUDE.md` says what its customers and their content are called);
     replace each by a placeholder (`<customer>`, `<email>`);
   - a `security` defect's reproduction names the class of the problem and the behaviour expected, never the steps of
     an exploit (the details stay with the owner), and its `AC1.` names the refused behaviour, not a recipe.
11. **The impact named**, in `**Touches:**` or the criteria: the backend modules and, when the change reaches a
   screen, the frontend (the screens or components, the endpoints they call); the API (an endpoint or an
   event, or none) and the migration (the new migration, of which module, or none). An API or migration change is weighed by
   point 3. A frontend change cannot run in the autopilot yet — no frontend module, test gate or review rules
   (backlog #0-333) — so such an item is `not-ready` with `**Depends on:** #0-333` until that is done. In Touches the
   impact goes inside the parentheses of its module (`orders-service (orders.api; no migration)`), never after a
   `;` or outside them: that text reads as a module the configuration does not know, and `check-queue.sh` refuses a
   ready item with one (backlog #0-201).

Points 9–11 (backlog #0-327, ADR-0066 point 4): the owner checks about 25 items a week by hand, features and bugs
found in production; an item ready for the implementer still left the owner guessing what to test.

## Not ready, on purpose

Items of type `design` (until decided), anything the owner wants to do by hand to learn from, and
`human-only` items such as repository settings (#0-113). A `human-only` item may still stand in the queue, in the
owner's order (`planning.md`, "What may be queued"): the autopilot passes over it.

`proposed` items: follow-ups the shipper created from an implementer's "Follow-up needed"
(`planning.md`, "Follow-ups"). They are drafts written by an agent; they become `ready` like any other
item, through `/autopilot:ready` and the owner's merge — never automatically.

## Calibration

Added only by `/autopilot:apply-audit` from accepted audit recommendations. Empty until the first audit.
