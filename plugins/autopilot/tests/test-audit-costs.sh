#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/audit-costs.sh (backlog #0-204, AC6 and AC7), in a temporary repository with a run
# history and traces as state.sh record leaves them: medians, the costliest items, tokens and time per stage and agent,
# rounds, test fixes and stops, for the period and the one of the same length before it; and a run whose cost is
# unknown named with its reason, never counted as zero.
# Run: plugins/autopilot/tests/test-audit-costs.sh   (profitbuild/factory's CI runs it through run.sh)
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
    if printf '%s' "$2" | jq -e "$3" >/dev/null 2>&1; then ok "$1"; else fail "$1: '$3' is false for: $(printf '%s' "$2" | jq -c . 2>/dev/null | head -c 1500)"; fi
}

mkdir -p "$WORK/repo/plugins/autopilot/scripts"
cp "$SRC/plugins/autopilot/scripts/_common.sh" "$SRC/plugins/autopilot/scripts/audit-costs.sh" "$WORK/repo/plugins/autopilot/scripts/" || exit 1
cd "$WORK/repo" || exit 1
git init -q -b main || exit 1
COSTS=plugins/autopilot/scripts/audit-costs.sh
traces=.git/autopilot/traces
mkdir -p "$traces"
# day <n>: the time n days ago, so that the period (from 10 days ago) and the one before it hold still as the date moves.
day() { jq -rn --argjson n "$1" 'now - $n * 86400 | floor | todate'; }
since=$(day 10); since=${since%%T*}

# The history: 0-1 shipped by one run; 0-2 blocked, then shipped by a second run; 0-3's run left no trace; 0-4's trace
# says it was not measured; 0-5's entry is older than the run id. Before the period: 0-9, and 0-10 long before both.
entry() { jq -cn --arg t "$1" --arg i "$2" --arg o "$3" --arg r "$4" --arg s "$5" \
    '{t: $t, item: $i, outcome: $o, pr: ""} + (if $s == "" then {} else {stage: $s} end) + (if $r == "" then {} else {run: $r} end)'; }
{ entry "$(day 60)" 0-10 shipped R-old ""; entry "$(day 15)" 0-9 shipped R-9 ""; entry "$(day 8)" 0-1 shipped R-1 ""
  entry "$(day 7)" 0-2 blocked R-2a review; entry "$(day 6)" 0-2 shipped R-2b ""; entry "$(day 5)" 0-3 blocked R-3 plan
  entry "$(day 4)" 0-4 shipped R-4 ""; entry "$(day 3)" 0-5 blocked "" ""; } \
    | jq -s '{consecutiveBlocked: 0, shippedSinceAudit: 0, lastAudit: null, history: .}' > .git/autopilot/state.json

# trace <run> <wallMs> <call…>: a trace; a call is type|label|stage|round|output tokens ("-": none)|durationMs.
trace() {
    local run=$1 wall=$2; shift 2
    printf '%s\n' "$@" | jq -Rs --arg r "$run" --argjson w "$wall" '
        [split("\n")[] | select(length > 0) | split("|") | {type: ("autopilot:" + .[0]), label: .[1], stage: .[2],
           round: (if .[3] == "" then null else .[3] end), durationMs: (.[5] | tonumber), answered: true, commits: [],
           tokens: (if .[4] == "-" then "not measured" else {input: 1, output: (.[4] | tonumber), cacheRead: 100, cacheCreation: 10} end)}] as $c
        | [$c[].tokens | objects] as $t
        | {run: $r, measured: true, workflow: "wf_x", wallMs: $w, calls: $c, commits: "not measured",
           tokens: (if $t == [] then "not measured" else {input: ($t | map(.input) | add), output: ($t | map(.output) | add),
                    cacheRead: ($t | map(.cacheRead) | add), cacheCreation: ($t | map(.cacheCreation) | add)} end)}' > "$traces/$run.json"
}
# The label is the workflow's own, so that a rename there fails here instead of counting no test fix.
# shellcheck disable=SC2016 # the workflow's own `…${round}` text is meant, not an expansion
fix_label=$(sed -n '/Mode: fix-tests\./,/label:/s/.*label: `\([^`]*\)`.*/\1/p' "$SRC/plugins/autopilot/workflows/backlog-autopilot.js")
# shellcheck disable=SC2016 # as above
fix_label=${fix_label/'${round}'/1}
trace R-1 1000 "architect|architect|Plan||89|400" "implementer|implementer|Implement||189|500"
trace R-2a 2000 "implementer|implementer|Implement||889|600" "implementer|$fix_label|Review|1|889|100" "review-general|general r1|Review|1|389|200" \
    "implementer|fix r2|Review|2|389|100"
trace R-2b 3000 "review-general|general r3|Acceptance|3|889|200"
trace R-9 500 "architect|architect|Plan||889|300" "review-security|security r1|Review|1|-|50"
trace R-old 1 "architect|architect|Plan||99999|1"
echo '{"run":"R-4","measured":false,"reason":"no transcripts of this run in its session"}' > "$traces/R-4.json"

echo "audit-costs.sh: a period and the one before it"
out=$($COSTS "$since")
P='.period'
expect_jq "the period's runs and items, those measured apart" "$out" "$P | .runs == 6 and .measured == 3 and .items == 5"
expect_jq "a run of unknown cost is named with its reason" "$out" "$P.notMeasured == [
    {run: \"R-3\", item: \"0-3\", reason: \"no trace in this clone\"}, {run: \"R-4\", item: \"0-4\", reason: \"no transcripts of this run in its session\"},
    {run: null, item: \"0-5\", reason: \"the history names no run id\"}]"
expect_jq "the median over the measured items (500 and 4000 tokens, 1000 and 5000 ms)" "$out" "$P.median == {tokens: 2250, wallMs: 3000}"
expect_jq "the costliest items first, an item's runs added up, those of unknown cost not among them" "$out" "$P.costliest == [
    {item: \"0-2\", runs: 2, partial: false, outcome: \"shipped\", tokens: 4000, wallMs: 5000, rounds: 1, testFixes: 1},
    {item: \"0-1\", runs: 1, partial: false, outcome: \"shipped\", tokens: 500, wallMs: 1000, rounds: null, testFixes: 0}]"
expect_jq "tokens by kind and time per stage" "$out" "$P.perStage.Implement == {calls: 2, callsWithoutTokens: 0,
    tokens: {input: 2, output: 1078, cacheRead: 200, cacheCreation: 20}, durationMs: 1100}"
expect_jq "and per agent" "$out" "$P.perAgent | (.[\"autopilot:implementer\"].calls == 4) and (keys | length) == 3"
expect_jq "a call without tokens is counted apart, not as zero" "$out" ".previous.perAgent | (.[\"autopilot:review-security\"]
    == {calls: 1, callsWithoutTokens: 1, tokens: {input: 0, output: 0, cacheRead: 0, cacheCreation: 0}, durationMs: 50})"
expect_jq "the panel's rounds (not the acceptance stage's r3), test fixes and the stages of the stops" "$out" "$P | .rounds == {\"1\": 1} and .testFixes == 1 and .stops == {review: 1, plan: 1, \"not recorded\": 1}"
expect_jq "the period before, of the same length: not a run from long before it" "$out" '.previous | .runs == 1 and .measured == 1 and .costliest[0].item == "0-9"'
expect_jq "a call without tokens makes its item partial, out of the median" "$out" '.previous | .costliest[0].partial == true and .costliest[0].tokens == 1000 and .median.tokens == "not measured"'

echo "audit-costs.sh: what is not known is not zero"
rm "$traces/R-2b.json"
out=$($COSTS "$since")
expect_jq "an item with a run of unknown cost is partial and out of the median" "$out" "$P | .median == {tokens: 500, wallMs: 1000} and .costliest[0].partial == true and .costliest[0].tokens == 3000"
echo 'not json' > "$traces/R-1.json"; echo '{"run":"R-9","measured":false,"reason":"x"}' > "$traces/R-2a.json"
out=$($COSTS "$since")
expect_jq "a trace that is not one, or another run's, is named as unreadable" "$out" "[$P.notMeasured[] | select(.reason == \"its trace could not be read\") | .run] == [\"R-1\", \"R-2a\"]"
expect_jq "no measured run: the medians are not measured" "$out" "$P | .measured == 0 and .median == {tokens: \"not measured\", wallMs: \"not measured\"} and .costliest == [] and .stops.review == 1"
rm .git/autopilot/state.json
expect_jq "no history at all, and none lost" "$($COSTS "$since")" '.period.runs == 0 and .previous.runs == 0 and .period.historyCut == false and .period.median.tokens == "not measured"'
if out=$($COSTS ../x); then fail "a date that is not one passed: $out"; else expect_jq "a date that is not one" "$out" '.error | test("usage")'; fi
for d in 2026-13-45 2026-02-30; do
    if out=$($COSTS "$d"); then fail "no such date, and it passed: $d"; else expect_jq "no such date: $d" "$out" '.error == "no such date"'; fi
done

echo "audit-costs.sh: what looks measured and is not (the independent review of factory#75)"
state() { jq -s '{consecutiveBlocked: 0, shippedSinceAudit: 0, lastAudit: null, history: .}' > .git/autopilot/state.json; }
{ entry "$(day 12)" 0-20 blocked H-1 review; entry "$(day 2)" 0-20 shipped H-2 ""; entry "$(day 2)" 0-21 blocked G-1 review
  entry "$(day 2)" 0-22 shipped M-1 ""; entry "$(day 2)" 0-23 shipped M-2 ""; } | state
trace H-1 10 "architect|architect|Plan||89|5"; trace H-2 10 "implementer|implementer|Implement||89|5"
trace G-1 10 "factory-ops|tests r1|Review|1|89|5" "implementer|$fix_label|Review|1|89|5"
echo '{"run":"M-1","measured":true,"wallMs":1,"tokens":{"input":1},"calls":[{"type":"x","tokens":"not measured"}]}' > "$traces/M-1.json"
echo '{"run":"M-2","measured":true,"wallMs":1,"tokens":{"input":1},"calls":[{"type":"x","label":"x","stage":"x","tokens":{"input":"1"}}]}' > "$traces/M-2.json"
out=$($COSTS "$since")
expect_jq "an item with a run on each side of the date is partial in both periods" "$out" '[.period, .previous | .costliest[] | select(.item == "0-20") | .partial] == [true, true] and .previous.median.tokens == "not measured"'
expect_jq "a gate before a round no reviewer reached is no round" "$out" "$P | .rounds == {} and .testFixes == 1"
expect_jq "a trace with a call that is not one is unreadable, and the others still count" "$out" "$P | .measured == 2 and
    [.notMeasured[] | select(.reason == \"its trace could not be read\") | .run] == [\"M-1\", \"M-2\"]"
echo 'not json' > .git/autopilot/state.json
expect_jq "a history made anew after an unreadable file is cut, not empty" "$($COSTS "$since")" '.period.runs == 0 and .period.historyCut == true and .previous.historyCut == true'

echo "audit-costs.sh: a full history of long runs (more than one argument may hold on Linux)"
# As many runs as state.sh keeps, read from it, so that a limit changed there alone fails here.
cap=$(sed -n 's/.*\[-\([0-9]*\):\].*/\1/p' "$SRC/plugins/autopilot/scripts/state.sh" | sort -u)
[[ $cap =~ ^[0-9]+$ ]] || { fail "state.sh names no one limit of its history: '$cap'"; cap=200; }
for i in $(seq "$cap"); do entry "$(day 2)" "0-$i" shipped "L-$i" ""; done | jq -s '{consecutiveBlocked: 0, shippedSinceAudit: 0, lastAudit: null, history: .}' > .git/autopilot/state.json
calls=(); for i in $(seq 40); do calls+=("review-general|general r$i with a long label to fill the line|Review|$i|10|5"); done
trace L-1 1000 "${calls[@]}"
for i in $(seq 2 "$cap"); do sed "s/\"L-1\"/\"L-$i\"/" "$traces/L-1.json" > "$traces/L-$i.json"; done
expect_jq "every one is counted" "$($COSTS "$since")" "$P | .measured == $cap and .rounds == {\"40\": $cap} and .perStage.Review.calls == 40 * $cap"
expect_jq "a full history that begins after a period does cut it" "$($COSTS "$since")" '.period.historyCut == true and .previous.historyCut == true'
jq '.history |= .[1:]' .git/autopilot/state.json > short.json && cp .git/autopilot/state.json full.json && mv short.json .git/autopilot/state.json
expect_jq "a history one run short of full lost none, wherever it begins" "$($COSTS "$since")" ".period.runs == $cap - 1 and .period.historyCut == false"
mv full.json .git/autopilot/state.json
jq --arg t "$(day 15)" '.history[0].t = $t' .git/autopilot/state.json > state.new && mv state.new .git/autopilot/state.json
expect_jq "one that begins before the period does not" "$($COSTS "$since")" '.period.historyCut == false and .previous.historyCut == true'

echo
if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "all audit-costs tests passed"
