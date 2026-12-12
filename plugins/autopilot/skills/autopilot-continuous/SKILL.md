---
name: autopilot-continuous
description: "The owner's continuous autopilot session. Runs /autopilot:backlog-autopilot, waits for the owner's merge of each PR in a background script with no model turn, then takes the next item, until something stops it or the item limit is reached. Never merges."
argument-hint: "[max items, default 5, at most 25] [after <pr number>]"
disable-model-invocation: true
allowed-tools: Bash(plugins/autopilot/scripts/wait-merge.sh *)
---

Run the autopilot continuously: $ARGUMENTS

Backlog #0-326, ADR-0066 point 2. You are the glue of a loop whose every step is code: the workflow
`backlog-autopilot` does an item and pushes its outcome to the owner's phone; `plugins/autopilot/scripts/wait-merge.sh` waits
for the owner's merge in the background and pushes any stop. Your part is only to start the next step from the last
one's answer, by the rules below. Decide nothing else, and when a rule does not say what to do, stop.

**The arguments.** `$ARGUMENTS` is empty, or a number, or `after <pr number>`, or a number then `after <pr number>`.
- The number is the most items to ship in this session: a whole number from 1 to 25; none means 5.
- `after <pr number>` (1 to 7 digits): the session starts after that merged PR, so its first run cleans up the PR's
  branch (backlog #0-326, review round 1: the last PR of a session that stopped at its limit, or one merged while no
  session ran).
- Anything else: stop now and say why.

Count the items shipped (`SHIPPED`) so far, starting at 0.

**The loop.**
1. Run the workflow `autopilot:backlog-autopilot` (the plugin's, backlog #0-347) with the Workflow tool: the first time with no args (or `after <pr number>`
   when the arguments gave one), after a merge with the words `after <pr number>` as its args. Wait for its outcome
   (you are told when it ends).
2. Read the outcome's `outcome` field:
   - `SHIPPED`, whatever its `mode` (`needs-decision` too: acceptance left a question on a risk-high item, and the
     owner answers it by merging or not, so the session waits for that as for any PR; ADR-0066 point 2, #0-227): add
     one to the count. Take the PR number from the outcome's `pr` URL (the digits after `/pull/`).
     Run, with the Bash tool and `run_in_background: true`, exactly
     `plugins/autopilot/scripts/wait-merge.sh <pr number>` — or `plugins/autopilot/scripts/wait-merge.sh <pr number> --last` when the
     count has reached the limit. Then end your turn with one line: which PR you wait for. You are woken when it
     ends.
   - anything else (`BLOCKED`, `NOT_STARTED`, `NOTHING_TO_DO`, `FAILED`, `SHIPPED_WITH_ERROR`, or no outcome): stop.
     The workflow has pushed it to the owner already.
3. Woken by the wait: read the JSON it printed.
   - `{"state":"MERGED"}` and the count is below the limit: go to 1 with `after <pr number>`.
   - anything else (`MERGED` after `--last`, `CLOSED`, `TIMEOUT`, `ERROR`, or no JSON): stop. The script has pushed
     it to the owner already.

**When you stop**, say in two or three lines: the items shipped (their PRs), and why the loop ended. Nothing more.

**Never**: merge, approve or label a PR; edit, write or delete a file; run any command but the two above; start the
workflow with other args; go on after a stop. The owner stops the session after the current item by opening an issue
labelled `autopilot-stop` (the next preflight refuses, and pushes `stopped preflight`), or with `x` in `/workflows`.
