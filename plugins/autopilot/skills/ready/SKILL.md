---
name: ready
description: Prepare a backlog item for the autopilot — check it against the definition of ready, draft numbered acceptance criteria and the Autopilot line, and write them into BACKLOG.md only after the owner confirms
argument-hint: "[backlog item, e.g. #0-25]"
disable-model-invocation: true
---

Prepare backlog item $ARGUMENTS for the autopilot. This is phase 0 work: the quality of every unattended
run is decided here.

**Before any agent: the plugin's guards are live.** Run `plugins/autopilot/scripts/plugin-live.sh` (exactly that command, from the repository's root). It prints `{"live": true}` only when the autopilot plugin's probe hook saw the call and the session's Claude Code is the version the product pins (backlog #0-365); every agent's guard (read-only Bash, write and read scopes, the verifier's WebFetch allow-list) is a hook of that plugin, and the session that installs it may run without them (backlog #0-346). On anything else, stop and tell the owner its `reason`, which names what to do: for a Claude Code other than the pin's, quit and start a new session with the pinned one (in the devcontainer, rebuild it from the base branch first); for hooks that are not live, start a new session in this repository (and accept the repository's marketplace, the one `plugins/.claude-plugin/marketplace.json` names, if Claude Code asks); for anything else, tell the owner what the `reason` says to do. Then run this again.

1. Check the repository first: on the base branch (`.factory/autopilot.json`'s `baseBranch`; `main` in the examples
   below), clean working tree, up to date with origin's (`git status`, `git fetch origin`, `git log -1
   refs/remotes/origin/HEAD`; backlog #0-372 AC6), so the checker reads the backlog as it is and the item's branch
   starts from it (review of #727, round 2). If not, say what is off and stop — don't fix it on the owner's behalf.
   If $ARGUMENTS names no item, list the five highest-priority open items without an `**Autopilot:**` line
   and ask which one; don't guess.
2. Invoke the `autopilot:ready-checker` agent (the plugin's, backlog #0-347) on the item. Show its report as it is.
3. Ask the owner, in one message, to confirm or correct: the approach (the checker's point 13, `ready.md` point 2;
   where it gives two ways, both with their costs; backlog #0-383), the acceptance criteria (`AC1.` …), `Risk`, `Complexity`,
   `Depends on`, `Touches`, the owner's check, for a bug its reproduction (the checker's points 10–12, `ready.md`
   points 9–11; backlog #0-327), and whether the item is `ready`, `not-ready` or `human-only`. Never choose `ready`
   on the owner's behalf; an unanswered question means `not-ready`. If a criterion or Touches needs a path the
   autopilot may not write (`ready.md` point 3, the checker's point 8), say so in that message: `ready` is then not
   an option — only `human-only` or a split. `Risk: high` does not make it one. Answer every question the checker
   raised; when the answer is "no" (a file it says must change, a criterion it proposes), give the reason in the
   item's `**Ready check.**` paragraph (step 6). Backlog #0-125: in `/autopilot:ready #0-124` the checker asked whether README
   "Infrastructure Hardening" had to change, the answer was "no" without checking CLAUDE.md "Security inventory", and
   the implementer then had to add it outside Touches.
4. Only after the owner answers: create the item's branch from that base branch, `git switch -c docs/backlog-ready-0-N`
   (exactly that name, no `#`, one item per branch; CLAUDE.md "Working style", branch first), and edit that item in
   `BACKLOG.md` there — the `**Autopilot:**` line under the Type/Priority/Status line (replace it if it exists, e.g.
   a follow-up's `proposed`; keep its `**Follow-up of:**`), the `**Touches:**` line under it (the `**Autopilot:**` and `**Touches:**` lines may
   wrap: `_backlog.sh` reads each to the next blank line, heading or line that starts with another `**` field, the
   Autopilot line's own Risk, Complexity, Depends on and Follow-up of continuing it, backlog #0-335; a blank line inside
   one ends it; the Type/Priority/Status line is read alone, so it does not wrap), the approach the owner confirmed as
   `**Approach (decided).**`, in place of the item's own `**Approach…**` paragraph, or after its `**Problem.**` when it
   has none (what another paragraph, `**Options.**` or `**Work.**` say, still says against it is corrected or removed: the
   architect follows this text, and the reasons go to the `**Ready check.**`; an approach not confirmed keeps its
   heading, and the item is `not-ready`), and an `**Acceptance
   criteria.**` block with the numbered criteria (keep the existing prose `**Acceptance.**` paragraph; a follow-up's
   draft criteria are replaced by the confirmed ones), and at the end of its section, in this order: a
   `**Reproduction.**` paragraph for a bug (its steps, `Expected:`, `Evidence:` with no customer's data, `ready.md` point
   10), an `**Owner's check.**` paragraph (`ready.md` point 9: never an `AC`; the shipper puts it in the autopilot's
   PR after `## Decision needed`, if any, and before `## Summary`), and a `**Ready check.**` paragraph (step 6). The
   impact (`ready.md` point 11) goes into Touches or the criteria. Touch nothing else in the file.
5. Show the owner the item's diff, and stop there with the next step named: `/autopilot:review <digits>`
   (the owner's review skill, `plugins/autopilot/skills/review`, on this uncommitted diff; propose the digits with one line why,
   e.g. `/autopilot:review 16`), then the owner's ship step,
   `/autopilot:ship`, unless the product's `CLAUDE.md` names its own (backlog #0-397); never commit, push or open the PR
   yourself, nor offer to (the owner, 2026-12-03). The ship step runs
   no tests (no module changed), commits `docs(backlog): ready #0-N for the autopilot` on this branch and opens the
   PR of that title (backlog #0-372 AC7: this step named one product's own command, which another product has not). `ready` takes effect for the picker only once it is on the base branch.
   The pipeline audit finds an item's `/autopilot:ready` PR, and its "Ready check", by the item sections its merge changed
   (`plugins/autopilot/scripts/audit-data.sh`, backlog #0-121, #0-220), and by the branch's name only when the merge is not in
   its history.
6. The `**Ready check.**` paragraph, a few lines: the checker's verdict per `ready.md` point, its recommendation,
   the questions it raised with the owner's answers (a "no" with its reason), and what the owner decided differently.
   The checker's report lives only in the conversation, so this paragraph is where the reasons stay (the owner,
   2026-12-03): the item's later readers (architect, implementer, acceptance) see why a criterion is there or what is
   out of scope, the review reads it with the change, and it moves with the section to `BACKLOG-DONE.md`. The ship step
   copies it into the PR description's `## Ready check` section, the one the pipeline audit reads to tell whether a
   problem found later began in `/autopilot:ready` (`plugins/autopilot/rules/audit.md`, "Stop stage"; `audit-data.sh` looks for that
   heading).
