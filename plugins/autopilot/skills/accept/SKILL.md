---
name: accept
description: Check your own change against a backlog item's acceptance criteria with the acceptance-reviewer agent, before you ship it
argument-hint: "[backlog item, e.g. #0-58]"
disable-model-invocation: true
allowed-tools: Bash(git status) Bash(git status --short) Bash(git diff HEAD --name-only) Bash(git diff HEAD) Bash(plugins/autopilot/scripts/plugin-live.sh)
---

Run the `acceptance-reviewer` agent on the current change for backlog item $ARGUMENTS.

**Before any agent: the plugin's guards are live.** Run `plugins/autopilot/scripts/plugin-live.sh` (exactly that command, from the repository's root). It prints `{"live": true}` only when the autopilot plugin's probe hook saw the call and the session's Claude Code is the version the product pins (backlog #0-365); every agent's guard (read-only Bash, write and read scopes, the verifier's WebFetch allow-list) is a hook of that plugin, and the session that installs it may run without them (backlog #0-346). On anything else, stop and tell the owner its `reason`, which names what to do: for a Claude Code other than the pin's, quit and start a new session with the pinned one (in the devcontainer, rebuild it from the base branch first); for hooks that are not live, start a new session in this repository (and accept the repository's marketplace, the one `plugins/.claude-plugin/marketplace.json` names, if Claude Code asks); for anything else, tell the owner what the `reason` says to do. Then run this again.

1. If $ARGUMENTS names no item (`#0-N`), ask which one; don't guess.
2. Confirm there are changes (`git status`, `git diff HEAD --name-only`); if none, say so and stop.
3. Invoke `autopilot:acceptance-reviewer` (the plugin's agent, backlog #0-347) with: "Manual acceptance check of the uncommitted changes (`git diff HEAD`)
   for backlog item $ARGUMENTS. There is no proofs.md: find the evidence in the tests yourself. Write the
   readable report and end with the acceptance JSON."
4. Report its result as it is. If a criterion is not met, say what is missing; don't fix it here.
