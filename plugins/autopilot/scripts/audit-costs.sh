#!/usr/bin/env bash
# ============================================================
# What the autopilot's runs of a period cost, beside the period of the same length before it (backlog #0-204, AC6): one
# JSON object that audit-data.sh puts into the audit's data as `costs`. How an analyst reads it: rules/audit.md, "Costs".
#   audit-costs.sh <since YYYY-MM-DD>
# Prints {"since", "period": P, "previous": P}, where P is
#   {"runs", "historyCut", "measured", "notMeasured": [{"run", "item", "reason"}], "items", "median": {"tokens", "wallMs"},
#    "costliest": [at most 5 {"item", "runs", "partial", "outcome", "tokens", "wallMs", "rounds", "testFixes"}],
#    "perStage" and "perAgent": {<name>: {"calls", "callsWithoutTokens", "tokens": {by kind}, "durationMs"}},
#    "rounds": {<review rounds>: <runs>}, "testFixes", "stops": {<stage>: <blocked runs>}}
#
# From the run history (state.json, at most the last 200 runs) and each run's trace (traces/<run id>.json,
# run-trace.sh), both in this clone's git directory. The history gives the item, the outcome and the stage of a stop
# of every run that recorded its end; one that did not (killed, its lock lost, stopped before it had an item) is in
# neither and in no number here. What a run cost is known only from its trace. A run without one is named in
# `notMeasured` with the reason, its item is `partial`, and neither the median nor a total takes it for zero (AC7). An
# item is `partial` too when a call of its runs has no tokens: its sum is then only what is known; and when the
# history holds a run of it outside the period. With no measured run the medians are "not measured".
# `historyCut` says that the history was full, or made anew after its file was unreadable (state_init), and begins
# after the period does: runs of the period may be gone from it, so every number of the period may be too low, and
# nothing else here would show it (review round 1).
#
# `tokens` is the sum of the four kinds: over 43 past runs it orders them nearly as their price does (rank correlation
# 0.97 with the ratios input 1, output 5, cache write 1.25, cache read 0.1), and needs no price list to keep up to
# date.
# `rounds` counts the panel's rounds alone: a gate is numbered by the round it precedes, and the panel's look at a fix
# of the acceptance stage is numbered 3 whatever came before (backlog-autopilot.js).
# `testFixes` counts the calls that asked the implementer to fix a failed test gate, by the workflow's label for them;
# the gate's last failure, which stops the item, is in `stops`.
# Tested by plugins/autopilot/tests/test-audit-costs.sh.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"

since=${1:-}
[[ $since =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo '{"error":"usage: audit-costs.sh <since YYYY-MM-DD>"}'; exit 1; }
# The form alone lets 2026-13-45 through, and jq reads 2026-02-30 as a day of March.
jq -ne --arg d "$since" '$d + "T00:00:00Z" | fromdateiso8601 | todate | startswith($d)' >/dev/null 2>&1 \
    || { echo '{"error":"no such date"}'; exit 1; }
state_init
traces=$(mktemp) || exit 1
trap 'rm -f "$traces"' EXIT

# One line per trace of a run in the history, through a file: 200 of them pass what one argument may hold.
while IFS= read -r run; do
    # A run id becomes a file's name here, as in state.sh's write_trace, which wrote it by the same rule.
    [[ $run =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] && [ -f "$STATE_DIR/traces/$run.json" ] || continue
    jq -cs --arg r "$run" 'if length == 1 and (.[0] | type) == "object" and .[0].run == $r
            and (.[0].measured == false or (.[0].measured == true and (.[0].calls | type) == "array"
                and all(.[0].calls[]; type == "object" and all(.type, .label, .stage; type == "string")
                    and (.tokens | type == "string" or (type == "object" and all(.[]; type == "number"))))))
        then .[0] else error("not a trace") end' "$STATE_DIR/traces/$run.json" 2>/dev/null \
        || jq -cn --arg r "$run" '{run: $r, measured: false, reason: "its trace could not be read"}'
done < <(jq -r '.history[]? | .run // empty' "$STATE_FILE") > "$traces"

jq --arg since "$since" --slurpfile traces "$traces" '
    def nm: "not measured";
    def total: if type == "object" then [.[] | numbers] | add // 0 else 0 end;
    def median: sort | if length == 0 then nm elif length % 2 == 1 then .[length / 2 | floor]
                       else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    def kinds: reduce (.[] | .tokens | objects) as $t ({input: 0, output: 0, cacheRead: 0, cacheCreation: 0};
                 with_entries(.value += ($t[.key] // 0)));
    def grouped(f): group_by(f) | map({key: (.[0] | f), value: {calls: length,
                      callsWithoutTokens: (map(select(.tokens | type != "object")) | length),
                      tokens: kinds, durationMs: (map(.durationMs | numbers) | add // 0)}}) | from_entries;
    ($traces | map({key: .run, value: .}) | from_entries) as $trace
    | (.history // []) as $h
    # state.sh keeps the last 200 runs; state_init leaves its note in a history it made anew.
    | (($h | length) >= 200 or .note != null) as $lossy
    | def cut($from): $lossy and ($h == [] or ($h | map(.t) | min) > $from);
    def of($from; $to):
        map(select(.t >= $from and ($to == null or .t < $to))
            | . + {trace: (if .run == null then {measured: false, reason: "the history names no run id"}
                           else $trace[.run] // {measured: false, reason: "no trace in this clone"} end)}
            | . + {rounds: ([.trace.calls[]? | select(.stage == "Review" and (.type | test("(^|:)review-"))) | .round | strings | select(test("^[0-9]+$")) | tonumber] | max),
                   testFixes: ([.trace.calls[]? | select(.label | startswith("fix tests r"))] | length)})
        | . as $runs
        | map(select(.trace.measured)) as $measured
        | [$measured[].trace.calls[]] as $calls
        | ($runs | group_by(.item) | map(
             .[0].item as $item
             | map(select(.trace.tokens | type == "object")) as $m
             | {item: $item, runs: length, partial: (length > ($m | length)
                    or ([$h[] | select(.item == $item)] | length) > length or any($m[].trace.calls[]; .tokens | type != "object")),
                outcome: (max_by(.t).outcome),
                tokens: (if ($m | length) == 0 then nm else [$m[] | .trace.tokens | total] | add end),
                wallMs: (if ([$m[] | .trace.wallMs | numbers] | length) == 0 then nm else [$m[] | .trace.wallMs | numbers] | add end),
                rounds: ([$m[].rounds | numbers] | max), testFixes: ([$m[].testFixes] | add // 0)})) as $items
        | {runs: ($runs | length), historyCut: cut($from), measured: ($measured | length),
           notMeasured: [$runs[] | select(.trace.measured | not) | {run: (.run // null), item, reason: .trace.reason}],
           items: ($items | length),
           median: {tokens: ([$items[] | select(.partial | not) | .tokens | numbers] | median),
                    wallMs: ([$items[] | select(.partial | not) | .wallMs | numbers] | median)},
           costliest: ([$items[] | select(.tokens | type == "number")] | sort_by(-.tokens) | .[:5]),
           perStage: ($calls | grouped(.stage)), perAgent: ($calls | grouped(.type)),
           rounds: ([$measured[] | .rounds | numbers | tostring] | group_by(.) | map({key: .[0], value: length}) | from_entries),
           testFixes: ([$measured[].testFixes] | add // 0),
           stops: ([$runs[] | select(.outcome == "blocked") | .stage // "not recorded"] | group_by(.)
                   | map({key: .[0], value: length}) | from_entries)};
    ($since + "T00:00:00Z" | fromdateiso8601) as $start
    # The same length before it: from $since to now, a day at least.
    | ($start - ([now - $start, 86400] | max) | floor | todate) as $before
    | {since: $since, period: ($h | of($since; null)), previous: ($h | of($before; $since))}
' "$STATE_FILE"
