---
name: direction
description: A lead's look at the whole plan — whether the items closed and added since the last report lead to the queue's target, and whether the next ones stand in the right order; a report with at most 8 proposals, each for the owner to decide
argument-hint: "[start of the period, YYYY-MM-DD; default: the last report]"
disable-model-invocation: true
---

Judge the direction of the work since: $ARGUMENTS (nothing given: since the last report). Backlog #0-429.

`/autopilot:audit` measures the autopilot's runs, and a review one change. This asks what neither does: whether the work,
most of it done in the owner's sessions, still leads to the target in the order that costs least. A script counts, one
read-only agent judges, the owner decides. Until the owner has decided, nothing changes but the report.

**Before any agent: the plugin's guards are live.** Run `plugins/autopilot/scripts/plugin-live.sh` (exactly that command, from the repository's root). It prints `{"live": true}` only when the autopilot plugin's probe hook saw the call and the session's Claude Code is the version the product pins (backlog #0-365); every agent's guard (read-only Bash, write and read scopes, the verifier's WebFetch allow-list) is a hook of that plugin, and the session that installs it may run without them (backlog #0-346). On anything else, stop and tell the owner its `reason`, which names what to do: for a Claude Code other than the pin's, quit and start a new session with the pinned one (in the devcontainer, rebuild it from the base branch first); for hooks that are not live, start a new session in this repository (and accept the repository's marketplace, the one `plugins/.claude-plugin/marketplace.json` names, if Claude Code asks); for anything else, tell the owner what the `reason` says to do. Then run this again.

## Step 1: The facts

1. The repository is on the base branch (`.factory/autopilot.json`'s `baseBranch`), clean, and up to date with origin's
   (`git status`, `git fetch origin`, `git log -1 refs/remotes/origin/HEAD`). If not, say what is off and stop; do not fix
   it on the owner's behalf. The agent reads the working tree, so anything else would be judged as if it were decided.
2. Run `plugins/autopilot/scripts/direction-facts.sh`, with the day when one is given in the form `YYYY-MM-DD`. Given
   anything else, ask for the day. On `"ok": false` stop and tell the owner the `reason`. When it says that there is no
   target, the owner writes the section `## Target` of `.ai/plan/queue.md`; you may propose a text, never judge without it.

## Step 2: The judgement

Invoke one `autopilot:audit-direction` agent. Its task: the script's whole output, and the path of the newest
`.ai/audit/*-direction.md` when there is one. Add no view of your own on the items or the order: this session may have
made them. An answer that is not the JSON its definition asks for: ask it once more, then stop and say so.

## Step 3: The report

Check every proposal first: open the lines it quotes. One whose fact is not there goes to "Considered and dropped", with
that reason. Then write `.ai/audit/<YYYY-MM-DD>-direction.md` (today's; `<YYYY-MM-DD>-2-direction.md` when that exists, then
`-3-`), in this form:

```markdown
# Direction: <date>

Base: <the facts' base, all 40 characters>
Period: since <since.from> (<since.commit, 12 characters>)
Target: <the target, in one sentence>

## Numbers
<the script's counts; of the closed items, how many toward the target and how many outside it for a reason>

## Findings
<closed items sideways or away; added items with a problem; drift; each with its evidence, or "none">

## Proposals
### 1. <title>
**Fact:** …
**Change:** <the exact edit>
**If left:** …
**Decision:** [ ] accept  [ ] reject  [ ] modify  [ ] defer
**Owner note:**

## Considered and dropped
## Not checked
```

The report's file name and its line `Base:` are what the next period starts from: `direction_last`
(`plugins/autopilot/scripts/_backlog.sh`) reads both, so keep their form, and change them only together with it.

Show the owner the numbers, the findings and every proposal with your recommendation, in the language they work in. Then
stop and wait for the decisions, also when there is no proposal.

## Step 4: What the owner decided

1. Tick each decision in the report, with the owner's words in the note. No answer is `defer`, never `accept`.
2. Make a branch from the base branch, named as the product's `CLAUDE.md` says for work with no item of its own. Make
   exactly the accepted changes, in `.ai/plan/queue.md` and `BACKLOG.md` alone. A change of code, a rule or a decision record
   is not made here: it becomes a backlog item, with its place in the queue (`plugins/autopilot/rules/planning.md`,
   "Follow-ups"). An item's `**Autopilot:**`, `**Risk:**` and `**Touches:**` are not changed here either, whatever a
   proposal says: they decide whether the autopilot may take the item, and `/autopilot:ready` checks them first.
3. Run `plugins/autopilot/scripts/check-queue.sh`; when `valid` is false, show its errors and correct your edit, never the
   owner's decision.
4. Show the diff, then stop with the next step named: `/autopilot:review <digits>`, then the owner's ship step
   (`/autopilot:ship`, unless the product's `CLAUDE.md` names its own). The report is part of that change, also when
   nothing was accepted: until it is on the base branch, the next period does not start from it.

Not `/autopilot:apply-audit`: that one changes the reviewers' calibration, keeps a ledger and resets the autopilot's audit
counter, none of which this is about.
