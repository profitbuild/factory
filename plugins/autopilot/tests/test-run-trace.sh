#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/run-trace.sh and for `state.sh record`, which runs it at a run's end (backlog
# #0-204), in a temporary repository with fixture transcripts shaped as Claude Code writes a Workflow run's: the run found
# by its id in this session alone; each call's stage, round, model, tokens, time and commits; a commit older than the run
# or in no single call kept apart; "not measured" with its reason, never a zero, wherever a value cannot be read; and the
# lock released and the state written whatever the trace does.
# Run: plugins/autopilot/tests/test-run-trace.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }
# expect_jq <name> <json> <jq expression that must be true>
expect_jq() {
    if printf '%s' "$2" | jq -e "$3" >/dev/null 2>&1; then ok "$1"; else fail "$1: '$3' is false for: $(printf '%s' "$2" | head -c 900)"; fi
}

export CLAUDE_CONFIG_DIR="$WORK/claude" CLAUDE_CODE_SESSION_ID=session-1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.org GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.org
RUN=20261220-100000
mkdir -p "$WORK/repo/plugins/autopilot/scripts"
for s in _common.sh state.sh run-trace.sh run-summary.sh; do
    cp "$SRC/plugins/autopilot/scripts/$s" "$WORK/repo/plugins/autopilot/scripts/" || exit 1
done
cd "$WORK/repo" || exit 1
git init -q -b main || exit 1
TRACE=plugins/autopilot/scripts/run-trace.sh
ST=plugins/autopilot/scripts/state.sh

# commit <time> <message>: an empty commit with that commit time; prints its sha.
commit() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q --allow-empty -m "$2" && git rev-parse HEAD; }
base=$(commit 2026-12-19T08:00:00Z base) || exit 1
git switch -q -c feat/0-7-x || exit 1
old=$(commit 2026-12-20T09:00:00Z "an earlier run's")
plan=$(commit 2026-12-20T10:00:15Z plan)
code=$(commit 2026-12-20T10:01:30Z code)
gap=$(commit 2026-12-20T10:03:00Z "in no call")
both=$(commit 2026-12-20T10:04:10Z "while two reviewers ran")
fix=$(commit 2026-12-20T10:05:10Z fix)
# The base moved during the architect's call and was merged into the branch after the run: not the architect's commit.
git switch -q main && commit 2026-12-20T10:00:16Z "another item's" >/dev/null && git switch -q feat/0-7-x || exit 1
GIT_COMMITTER_DATE=2026-12-20T18:00:00Z git merge -q --no-ff -m "merge the base" main || exit 1
merge=$(git rev-parse HEAD)

# call <dir> <id> <type> <phase> <label> <from> <to> <in> <out> [<prompt>]: an agent's meta file, transcript and journal
# lines. <in> "-": it ended before any answer of the model. As in a real run, Claude Code's relay of what the user typed
# comes first (RELAY; empty: none, as in the older ones), then the prompt under a header of its own.
RELAY="/autopilot:backlog-autopilot #0-7"
call() {
    local d=$1 id=$2 prompt=${10:-"You are running as the \`autopilot:$3\` agent. Autopilot run $RUN."$'\n\n'"task"}
    mkdir -p "$d"
    jq -cn --arg t "autopilot:$3" --arg p "$4" '{agentType: $t, workflowPhase: $p}' > "$d/agent-$id.meta.json"
    {
        if [ -n "$RELAY" ]; then
            jq -cn --arg ts "$6" --arg p "[Workflow harness — user request] The harness relays the user request."$'\n\n'"    $RELAY" \
                '{type: "user", timestamp: $ts, message: {content: $p}}'
            prompt="[Workflow harness — computed task] The task text below was computed."$'\n\n'"$prompt"
        fi
        jq -cn --arg ts "$6" --arg p "$prompt" '{type: "user", timestamp: $ts, message: {content: $p}}'
        if [ "$8" != - ]; then
            jq -cn --arg ts "$7" --argjson i "$8" --argjson o "$9" '{type: "assistant", timestamp: $ts, message: {id: "m1",
                model: "claude-opus-5-5", content: [{type: "text", text: "done"}],
                usage: {input_tokens: $i, output_tokens: $o, cache_read_input_tokens: 100, cache_creation_input_tokens: 10}}}'
        else jq -cn --arg ts "$7" '{type: "user", timestamp: $ts, message: {content: "stopped"}}'; fi
    } > "$d/agent-$id.jsonl"
    jq -cn --arg id "$id" --arg l "$5" '{type: "started", agentId: $id, label: $l}' >> "$d/journal.jsonl"
    [ "$8" = - ] || jq -cn --arg id "$id" '{type: "result", agentId: $id, result: "{}"}' >> "$d/journal.jsonl"
}
runs="$CLAUDE_CONFIG_DIR/projects/-workspace/session-1/subagents/workflows"
d="$runs/wf_one"
# The preflight comes before the workflow knows its run id, as in a real run.
call "$d" a0 factory-ops Preflight preflight 2026-12-20T10:00:00.000Z 2026-12-20T10:00:05.000Z 1 2 "Autopilot run unknown."
call "$d" a1 architect Plan architect 2026-12-20T10:00:10.500Z 2026-12-20T10:00:20.250Z 5 50
call "$d" a2 implementer Implement implementer 2026-12-20T10:01:00.000Z 2026-12-20T10:02:00.000Z 7 70
call "$d" a3 review-general Review "general r1" 2026-12-20T10:04:00.000Z 2026-12-20T10:04:30.000Z 3 30
call "$d" a4 review-security Review "security r1" 2026-12-20T10:04:00.000Z 2026-12-20T10:04:20.000Z - -
call "$d" a5 implementer Review "fix r1" 2026-12-20T10:05:00.000Z 2026-12-20T10:05:20.000Z 2 20
call "$d" a6 review-general Settle "general rsettle" 2026-12-20T10:06:00.000Z 2026-12-20T10:06:05.000Z 1 1
# Another run of the same session, started by words that name this one and quoting it later on, and one of another session.
RELAY="look at Autopilot run $RUN. and take the next item"
call "$runs/wf_two" b1 architect Plan architect 2026-12-20T12:00:00.000Z 2026-12-20T12:00:05.000Z 1 1 "Autopilot run 20261220-120000."
jq -cn --arg p "Autopilot run $RUN." '{type: "user", timestamp: "2026-12-20T12:00:06Z", message: {content: $p}}' >> "$runs/wf_two/agent-b1.jsonl"
call "$CLAUDE_CONFIG_DIR/projects/-workspace/session-2/subagents/workflows/wf_three" c1 architect Plan architect 2026-12-20T10:00:00.000Z 2026-12-20T10:00:05.000Z 1 1

echo "run-trace.sh: a run with a fix round"
out=$($TRACE "$RUN" "$base" feat/0-7-x)
expect_jq "the run's own directory, by its id in an agent's first message" "$out" '.measured == true and .workflow == "wf_one" and (.calls | length) == 7'
expect_jq "a call's stage, model, tokens and time" "$out" '.calls[] | select(.type == "autopilot:architect")
    | .stage == "Plan" and .models == ["claude-opus-5-5"] and .durationMs == 9750 and .answered == true
      and .tokens == {input: 5, output: 50, cacheRead: 100, cacheCreation: 10}'
expect_jq "the round, from the label" "$out" '[.calls[] | {(.label): .round}] | add
    == {preflight: null, architect: null, implementer: null, "general r1": "1", "security r1": "1", "fix r1": "1", "general rsettle": "settle"}'
expect_jq "each commit in the call that added it, the fix round's too" "$out" "[.calls[] | select(.commits != []) | {(.label): .commits}] | add
    == {architect: [\"$plan\"], implementer: [\"$code\"], \"fix r1\": [\"$fix\"]}"
expect_jq "a commit older than the run, and those in no call, or in two at once, are kept apart; the base's own are not listed" "$out" ".commits == {before: [\"$old\"], unplaced: [\"$merge\", \"$both\", \"$gap\"]}"
expect_jq "the run's totals of tokens and time" "$out" '.tokens == {input: 19, output: 173, cacheRead: 600, cacheCreation: 60} and .wallMs == 365000'
expect_jq "a call the model never answered has no tokens, not zero, and is counted" "$out" '.callsWithoutTokens == 1 and
    (.calls[] | select(.label == "security r1") | .tokens == "not measured" and .models == "not measured" and .answered == false)'

RELAY=""
call "$runs/wf_plain" d1 architect Plan architect 2026-12-20T13:00:00.000Z 2026-12-20T13:00:05.000Z 1 1 "Autopilot run 20261220-130000."
expect_jq "a run without the relayed message is found too" "$($TRACE 20261220-130000)" '.measured == true and .workflow == "wf_plain"'

echo "run-trace.sh: what cannot be read is not measured"
expect_jq "no branch: every call's commits" "$($TRACE "$RUN")" '.measured == true and .commits == "not measured" and ([.calls[].commits] | unique) == ["not measured"]'
expect_jq "a branch git does not have" "$($TRACE "$RUN" "$base" feat/0-8-none)" '.measured == true and .commits == "not measured"'
expect_jq "a branch that is no item's" "$($TRACE "$RUN" "$base" main)" '.measured == true and .commits == "not measured"'
expect_jq "a branch that is an option" "$($TRACE "$RUN" "$base" --output=x)" '.measured == true and .commits == "not measured"'
unmeasured() { expect_jq "$1" "$2" ".measured == false and (.reason | test(\"$3\")) and (has(\"tokens\") | not)"; }
unmeasured "a run no transcript names" "$($TRACE 20261220-999999 "$base" feat/0-7-x)" "no transcripts"
unmeasured "no session id" "$(env -u CLAUDE_CODE_SESSION_ID $TRACE "$RUN")" "no session id"
unmeasured "a session id that is a path" "$(CLAUDE_CODE_SESSION_ID='../session-2' $TRACE "$RUN")" "no session id"
unmeasured "a run id that is a path" "$($TRACE ../x)" "usage:"
cp -R "$d" "$runs/wf_again"
unmeasured "two directories of one run: none is taken" "$($TRACE "$RUN")" "2 transcript directories"
rm -rf "$runs/wf_again"
jq -c 'del(.message.usage)' "$d/agent-a1.jsonl" > "$WORK/kept" && cp "$d/agent-a1.jsonl" "$WORK/a1" && cp "$WORK/kept" "$d/agent-a1.jsonl"
unmeasured "a transcript shape it does not know" "$($TRACE "$RUN")" "could not be read: agent-a1"
cp "$WORK/a1" "$d/agent-a1.jsonl"
RELAY=""
call "$runs/wf_error" e1 architect Plan architect 2026-12-20T14:00:00.000Z 2026-12-20T14:00:05.000Z 0 0 "Autopilot run 20261220-140000."
jq -c 'if .type == "assistant" then .message.model = "<synthetic>" | .message.usage |= map_values(0) else . end' "$runs/wf_error/agent-e1.jsonl" > "$WORK/kept" \
    && cp "$WORK/kept" "$runs/wf_error/agent-e1.jsonl"
expect_jq "a call that ended in an API error has no tokens, not zero" "$($TRACE 20261220-140000)" '.measured == true
    and .tokens == "not measured" and .callsWithoutTokens == 1 and .calls[0].tokens == "not measured" and .calls[0].models == "not measured"'
mv plugins/autopilot/scripts/run-summary.sh "$WORK/run-summary.kept"
printf '#!/usr/bin/env bash\nexit 126\n' > plugins/autopilot/scripts/run-summary.sh; chmod +x plugins/autopilot/scripts/run-summary.sh
unmeasured "a summary that gives no answer is named as the reason" "$($TRACE "$RUN")" "could not be read: run-summary.sh gave no answer"
mv "$WORK/run-summary.kept" plugins/autopilot/scripts/run-summary.sh

echo "state.sh record keeps the trace"
traces=.git/autopilot/traces
echo "$RUN $base feat/0-7-x" > .git/autopilot/LOCK
out=$($ST record shipped 0-7 https://github.com/o/r/pull/9 - "$RUN")
expect_jq "it prints the state alone, the entry naming the run" "$out" ".history[-1] == {t: .history[-1].t, item: \"0-7\", outcome: \"shipped\", pr: \"https://github.com/o/r/pull/9\", run: \"$RUN\"}"
expect_jq "the trace, with the commits of the lock's branch" "$(cat $traces/$RUN.json)" ".measured == true and (.calls[] | select(.label == \"fix r1\") | .commits == [\"$fix\"])"
if [ -e .git/autopilot/LOCK ]; then fail "the lock stayed"; else ok "the lock is released"; fi
out=$($ST record blocked 0-8 - plan)
expect_jq "without a run id: no run in the entry, the older ones as they were" "$out" "(.history[-1] | has(\"run\") | not) and .history[-2].run == \"$RUN\""
if [ "$(find $traces -type f | wc -l)" -eq 1 ]; then ok "and no trace"; else fail "a trace without a run id: $(ls $traces)"; fi
$ST record blocked 0-8 - plan ../state >/dev/null
expect_jq "a run id that is a path does not reach the state's file" "$(cat .git/autopilot/state.json)" '.history[-1].run == "../state" and .consecutiveBlocked == 2'

# broken <name> <run> <reason>: the state is recorded and the lock gone all the same.
broken() {
    echo "$2 $base feat/0-7-x" > .git/autopilot/LOCK
    out=$($ST record blocked 0-9 - implement "$2"); rc=$?
    expect_jq "$1: the state is recorded (exit $rc)" "$out" ".history[-1].run == \"$2\" and .history[-1].stage == \"implement\""
    if [ "$rc" -eq 0 ] && [ ! -e .git/autopilot/LOCK ]; then ok "$1: exit 0, the lock released"; else fail "$1: exit $rc, lock $(cat .git/autopilot/LOCK 2>/dev/null)"; fi
    expect_jq "$1: the trace says so" "$(cat "$traces/$2.json")" ".run == \"$2\" and .measured == false and (.reason | test(\"$3\"))"
}
broken "no transcripts" R-none "no transcripts"
printf '#!/bin/sh\necho "{"; exit 1\n' > $TRACE
broken "a trace script that breaks" R-broken "gave no answer"
rm -f $TRACE
broken "no trace script" R-gone "gave no answer"

echo
if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "all run-trace tests passed"
