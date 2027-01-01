---
name: plan-backlog
description: Propose the execution queue of the backlog (.ai/plan/queue.md) with the planner agent, validate it, and let the owner approve or change it before it is committed
argument-hint: "[optional focus, e.g. \"orders-service\" or \"max 8 items\"]"
disable-model-invocation: true
---

Propose the order in which the autopilot works through the backlog. Focus, if any: $ARGUMENTS.
The owner approves the queue by merging it; until then nothing changes for the autopilot.

**Before any agent: the plugin's guards are live.** Run `plugins/autopilot/scripts/plugin-live.sh` (exactly that command, from the repository's root). It prints `{"live": true}` only when the autopilot plugin's probe hook saw the call and the session's Claude Code is the version the product pins (backlog #0-365); every agent's guard (read-only Bash, write and read scopes, the verifier's WebFetch allow-list) is a hook of that plugin, and the session that installs it may run without them (backlog #0-346). On anything else, stop and tell the owner its `reason`, which names what to do: for a Claude Code other than the pin's, quit and start a new session with the pinned one (in the devcontainer, rebuild it from the base branch first); for hooks that are not live, start a new session in this repository (and accept the repository's marketplace, the one `plugins/.claude-plugin/marketplace.json` names, if Claude Code asks); for anything else, tell the owner what the `reason` says to do. Then run this again.

1. Check the repository: on the base branch (`.factory/autopilot.json`'s `baseBranch`), clean working tree, up to
   date with origin's (`git status`, `git fetch origin`, `git log -1 refs/remotes/origin/HEAD`; backlog #0-372 AC6). If not, say what is off and stop — don't fix it
   on the owner's behalf.
2. Create the branch `plan/<YYYY-MM-DD>` (`git switch -c plan/$(date +%F)`; add `-2` if it exists).
3. List the open PRs for the planner (`gh pr list --state open --json number,headRefName,isDraft,title`),
   since it has no GitHub access.
4. Invoke the `autopilot:planner` agent (the plugin's, backlog #0-347) with the focus and that list.
5. Run `plugins/autopilot/scripts/check-queue.sh`. If `valid` is false, give the planner exactly the errors and let
   it fix the queue (at most two times). Still invalid: show the errors to the owner and stop.
6. Show the owner, in this order: the table, the warnings of `check-queue.sh`, the planner's summary,
   and `git diff --stat` plus the `BACKLOG.md` diff (Touches and Depends on lines only — anything else
   changed in `BACKLOG.md` is an error: revert it and say so).
7. Ask the owner to approve, or to change the order, Touches or dependencies. Apply exactly the changes
   asked for, run `check-queue.sh` again, show the table again. Repeat until the owner approves.
8. Once the owner approves, stop with the next step named: `/autopilot:review <digits>` (the owner's review skill,
   `plugins/autopilot/skills/review`, on the uncommitted diff of the branch; propose the digits with one line why), then
   the owner's ship step (`/autopilot:ship`, unless the product's `CLAUDE.md` names its own; backlog
   #0-372 AC7, #0-397); never commit, push or open the PR yourself, nor offer to (the owner, 2026-12-03). The ship step stays on the `plan/<date>` branch of step 2, runs no tests (no module changed), stages `.ai/plan/queue.md BACKLOG.md`,
   commits `docs(plan): execution queue <date>` and opens the PR of that title with the table as its body.
   The queue takes effect for the autopilot when the PR is merged.
