#!/usr/bin/env bash
# ============================================================
# What one autopilot run cost, per agent call: its stage and round, model, tokens by kind, time, and the commits it added
# (backlog #0-204). Prints one JSON object:
#   {"run", "measured": true, "workflow", "startedAt", "wallMs", "tokens", "callsWithoutTokens", "calls": [{"type",
#    "label", "stage", "round", "models", "tokens", "startedAt", "durationMs", "answered", "commits"}], "commits":
#    {"before", "unplaced"}}   or   {"run", "measured": false, "reason"}
#
#   run-trace.sh <run id> [<base sha> <branch>]      without the last two no commit is read
#
# `state.sh record` runs it at the end of a run and keeps its answer; code reads the numbers, no agent copies them. A value
# that could not be read is the text "not measured", never a zero and never left out (AC7).
#
# The run's transcripts: the workflow cannot know its own wf_<id>, nor the time (Claude Code gives its script neither),
# but it writes "Autopilot run <run id>." into the prompt of every agent after the preflight, which gives the id
# (test-autopilot-workflow.mjs holds the two texts equal). So the run's directory is the one of this
# session (CLAUDE_CODE_SESSION_ID) with an agent whose prompt says so: 43 of 43 runs had exactly one, no run id in two
# (measured 2026-12-31). None, or more than one (a run started again after a stop), is not measured: no guess.
#
# A call's commits: those of the branch itself (not what a merge of the base brought: --first-parent) whose commit time
# falls within the call, by the second. The agents that commit work one after another, so one call holds it: 125 of 125
# commits of 27 runs (the same measurement). A commit older than the run (a resumed branch's) is in `commits.before`; one
# no single call holds is in `commits.unplaced`. Placed at the run's end, since a branch rewritten later has other commits.
#
# The calls after this one (the return to main, the pushes to the owner's phone) are not in the trace, and the call that
# runs it is not whole.
# Tested by plugins/autopilot/tests/test-run-trace.sh.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"

run=${1:-} base=${2:-} branch=${3:-}
unmeasured() { jq -cn --arg r "$run" --arg w "$1" '{run: $r, measured: false, reason: $w}'; exit 0; }

[[ $run =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] || unmeasured "usage: run-trace.sh <run id> [<base sha> <branch>]"
session=${CLAUDE_CODE_SESSION_ID:-}
[[ $session =~ ^[A-Za-z0-9_-]+$ ]] || unmeasured "no session id (CLAUDE_CODE_SESSION_ID), so the run's transcripts cannot be found"

# names_run <transcript>: the agent's prompt, which the workflow built, names this run. It is the first user message,
# after the one in which Claude Code relays what the user typed to start the workflow (694 of 874 calls had it): that
# text is the owner's and may name another run, so it is passed over, by its header.
names_run() {
    jq -en --arg s "Autopilot run $run." '
        first(inputs | select(.type == "user") | .message.content
              | if type == "string" then . elif type == "array" then (map(.text? // "") | join("\n")) else "" end
              | select(startswith("[Workflow harness — user request]") | not))
        | contains($s)' "$1" >/dev/null 2>&1
}
found=()
for dir in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$session"/subagents/workflows/wf_*/; do
    for transcript in "$dir"agent-*.jsonl; do
        [ -f "$transcript" ] || continue
        if names_run "$transcript"; then found+=("${dir%/}"); break; fi
    done
done
[ "${#found[@]}" -gt 0 ] || unmeasured "no transcripts of this run in its session"
[ "${#found[@]}" -eq 1 ] || unmeasured "${#found[@]} transcript directories name this run, so none is taken for it"

summary=$("$FACTORY_SCRIPTS_DIR/run-summary.sh" "${found[0]}" 2>/dev/null)
if ! jq -e '.ok == true' <<<"$summary" >/dev/null 2>&1; then
    why=$(jq -r '.reason // empty' <<<"$summary" 2>/dev/null)   # nothing, and no error, for an empty answer
    unmeasured "the transcripts could not be read: ${why:-run-summary.sh gave no answer}"
fi

# The branch's commits with their times, or null when they cannot be read. The lock's words, checked before git sees them.
commits=null
if [[ $base =~ ^[0-9a-f]{40}$ ]] && [[ $branch =~ $ITEM_BRANCH_RE ]] \
    && log=$(GIT_NO_REPLACE_OBJECTS=1 git log --first-parent --format='%H %ct' "$base..refs/heads/$branch" -- 2>/dev/null); then
    commits=$(jq -Rn '[inputs | select(length > 0) | split(" ") | {sha: .[0], t: (.[1] | tonumber)}]' <<<"$log") || commits=null
fi

jq -c --arg run "$run" --argjson commits "$commits" '
    def nm: "not measured";
    # The seconds a call covers; null for one without a time, which then holds no commit.
    def span: if .startedMs == null then null
              else [(.startedMs / 1000 | floor), ((.startedMs + .durationMs) / 1000 | ceil)] end;
    # No model answered: no assistant message at all, or only the one Claude Code writes itself for an error of the API
    # (model <synthetic>, its usage all zeros), which run-summary.sh counts as a turn and names no model for.
    def silent: .models == [];
    def holds($t): span as $s | $s != null and $s[0] <= $t and $t <= $s[1];
    .calls as $calls
    | ([$calls[] | select(.startedMs != null) | span[0]] | min) as $start
    | (if $commits == null then null
       else [$commits[] | . as $c
             | $c + {before: ($start != null and $c.t < $start),
                     in: [$calls[] | select(holds($c.t)) | .agentId]}] end) as $placed
    | {run: $run, measured: true, workflow: .run.id, startedAt: (.run.startedAt // nm),
       wallMs: (if $start == null then nm else .run.wallMs end),
       tokens: (if ([$calls[] | select(silent | not)] | length) == 0 then nm else .run.tokens end),
       callsWithoutTokens: ([$calls[] | select(silent)] | length),
       calls: [$calls[] | . as $call
         | {type, label: (.label // nm), stage: (.phase // nm),
            round: (((.label // "") | capture(" r(?<n>[0-9]+|acc|settle)$").n) // null),
            models: (if silent then nm else .models end), tokens: (if silent then nm else .tokens end),
            startedAt: (.startedAt // nm), durationMs: (if .startedMs == null then nm else .durationMs end),
            answered: (if .answered == null then nm else .answered end),
            commits: (if $placed == null then nm
                      else [$placed[] | select(.before | not) | select(.in == [$call.agentId]) | .sha] end)}],
       commits: (if $placed == null then nm
                 else {before: [$placed[] | select(.before) | .sha],
                       unplaced: [$placed[] | select((.before | not) and (.in | length) != 1) | .sha]} end)}
' <<<"$summary" 2>/dev/null || unmeasured "the summary could not be turned into a trace"
