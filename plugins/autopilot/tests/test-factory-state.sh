#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/state.sh, in a temporary repository (the real .git/autopilot/state.json is never
# touched). Covers the breaker and audit counters and the history entry of each outcome, including the
# stop stage and the "-" placeholder for "no PR" of a blocked item (backlog #0-122). And plugins/autopilot/scripts/isolation.sh,
# the reader of the isolation probe's record, the other runtime state a script reads for the workflow (#0-252).
# Run: plugins/autopilot/tests/test-factory-state.sh   (profitbuild/factory's CI runs it through run.sh)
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
    if printf '%s' "$2" | jq -e "$3" >/dev/null 2>&1; then ok "$1"; else fail "$1: '$3' is false for: $(printf '%s' "$2" | head -c 600)"; fi
}

mkdir -p "$WORK/repo/plugins/autopilot/scripts"
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/state.sh "$SRC"/plugins/autopilot/scripts/isolation.sh "$WORK/repo/plugins/autopilot/scripts/"
cd "$WORK/repo" || exit 1
git init -q -b main
ST=plugins/autopilot/scripts/state.sh

echo "state.sh"
expect_jq "a missing state starts at zero" "$($ST get)" '.consecutiveBlocked == 0 and .shippedSinceAudit == 0 and .history == []'

touch .git/autopilot/LOCK
out=$($ST record blocked 0-42 - implement)
expect_jq "blocked without a PR: empty pr, stage kept" "$out" \
    '.history[-1] == (.history[-1] | {t, item: "0-42", outcome: "blocked", pr: "", stage: "implement"}) and .consecutiveBlocked == 1'
if [ -e .git/autopilot/LOCK ]; then fail "record released no lock"; else ok "record releases the lock"; fi

out=$($ST record blocked 0-43 https://github.com/o/r/pull/7 ship)
expect_jq "blocked with a PR and a stage" "$out" '.history[-1].pr == "https://github.com/o/r/pull/7" and .history[-1].stage == "ship" and .consecutiveBlocked == 2'

out=$($ST record blocked 0-44)
expect_jq "blocked without stage: no stage key" "$out" '(.history[-1] | has("stage") | not) and .history[-1].pr == ""'

out=$($ST record shipped 0-45 https://github.com/o/r/pull/8)
expect_jq "shipped resets the breaker and counts for the audit" "$out" \
    '.consecutiveBlocked == 0 and .shippedSinceAudit == 1 and (.history[-1] | has("stage") | not) and .history[-1].outcome == "shipped"'

if $ST record merged 0-46 >/dev/null 2>&1; then fail "unknown outcome accepted"; else ok "unknown outcome refused"; fi

echo "state.sh branch (backlog #0-131)"
# expect_refused <name> <json output> <exit> <error text>
expect_refused() {
    if [ "$3" -eq 1 ] && printf '%s' "$2" | jq -e --arg e "$4" '.error | contains($e)' >/dev/null 2>&1; then ok "$1"
    else fail "$1: expected exit 1 and an error containing '$4', got $3: $2"; fi
}
rm -f .git/autopilot/LOCK
out=$($ST branch fix/0-1-x); rc=$?
expect_refused "no lock: refused" "$out" "$rc" "no run holds the lock"
echo "R1 0123456789abcdef0123456789abcdef01234567" > .git/autopilot/LOCK
for bad in main fix/main 'fix/a b' 'fix/x;rm' FIX/x fix ''; do
    out=$($ST branch "$bad"); rc=$?
    expect_refused "not a feature branch ('$bad'): refused" "$out" "$rc" "not a feature branch name"
done
expect_jq "the lock still holds no branch after refusals" "$(jq -Rn --arg l "$(cat .git/autopilot/LOCK)" '$l')" '. == "R1 0123456789abcdef0123456789abcdef01234567"'
out=$($ST branch fix/0-1-x); rc=$?
expect_jq "the run's branch is recorded" "$out" '.branch == "fix/0-1-x"'
if [ "$(cat .git/autopilot/LOCK)" = "R1 0123456789abcdef0123456789abcdef01234567 fix/0-1-x" ]; then ok "as the lock's third field"
else fail "as the lock's third field: $(cat .git/autopilot/LOCK)"; fi
out=$($ST branch fix/0-2-other); rc=$?
expect_refused "a second branch in one run: refused" "$out" "$rc" "already recorded its branch (fix/0-1-x)"
if grep -q 'fix/0-2-other' .git/autopilot/LOCK; then fail "the second branch reached the lock"; else ok "the lock keeps the first branch"; fi
echo "R1" > .git/autopilot/LOCK
out=$($ST branch fix/0-1-x); rc=$?
expect_refused "a lock without its base commit: refused" "$out" "$rc" "holds no run and base commit"
rm -f .git/autopilot/LOCK

echo "state.sh touch, lock, unlock <run id> (backlog #0-251)"
mtime() { stat -c %Y .git/autopilot/LOCK 2>/dev/null || stat -f %m .git/autopilot/LOCK; }
expect_jq "touch with no lock: not touched" "$($ST touch R1)" '.touched == false and .reason == "no lock"'
expect_jq "lock with no lock: not locked" "$($ST lock)" '. == {locked: false}'
expect_jq "unlock R1 with no lock: nothing to release" "$($ST unlock R1)" '.unlocked == false and .reason == "no run holds the lock"'
echo "R1 0123456789abcdef0123456789abcdef01234567 fix/0-1-x" > .git/autopilot/LOCK && touch -t 202001010000 .git/autopilot/LOCK
before=$(mtime)
expect_jq "touch of another run's lock: refused, naming it" "$($ST touch R2)" '.touched == false and .reason == "the lock is held by run R1"'
if [ "$(mtime)" = "$before" ]; then ok "another run's touch leaves the time"; else fail "another run's touch moved the time"; fi
expect_jq "touch without a run id: refused" "$($ST touch)" '.touched == false'
if [ "$(mtime)" = "$before" ]; then ok "a touch without a run id leaves the time"; else fail "a touch without a run id moved the time"; fi
expect_jq "lock: the run, its branch and minutes since the last heartbeat" "$($ST lock)" \
    '.locked == true and .runId == "R1" and .branch == "fix/0-1-x" and .minutesSinceHeartbeat > 60'
expect_jq "touch of its own lock" "$($ST touch R1)" '. == {touched: true}'
if [ "$(mtime)" -gt "$before" ]; then ok "its own touch moves the time"; else fail "its own touch left the time"; fi
expect_jq "lock after the heartbeat: 0 minutes" "$($ST lock)" '.minutesSinceHeartbeat == 0'
if [ "$(cat .git/autopilot/LOCK)" = "R1 0123456789abcdef0123456789abcdef01234567 fix/0-1-x" ]; then ok "touch never writes the lock's content"
else fail "touch changed the lock: $(cat .git/autopilot/LOCK)"; fi
expect_jq "unlock of another run: refused" "$($ST unlock R2)" '.unlocked == false and .reason == "the lock is held by run R1"'
if [ -f .git/autopilot/LOCK ]; then ok "another run's unlock leaves the lock"; else fail "another run's unlock removed the lock"; fi
expect_jq "unlock of its own run" "$($ST unlock R1)" '. == {unlocked: true}'
if [ -f .git/autopilot/LOCK ]; then fail "its own unlock left the lock"; else ok "its own unlock removes the lock"; fi
echo "R1 0123456789abcdef0123456789abcdef01234567" > .git/autopilot/LOCK
expect_jq "lock before the branch is recorded: no branch" "$($ST lock)" '.locked == true and .runId == "R1" and .branch == null'
expect_jq "unlock with no run id: as before, any lock" "$($ST unlock)" '. == {unlocked: true}'
if [ -f .git/autopilot/LOCK ]; then fail "a bare unlock left the lock"; else ok "a bare unlock removes the lock"; fi

echo "R1 0123456789abcdef0123456789abcdef01234567 fix/0-1-x" > .git/autopilot/LOCK
out=$($ST record blocked 0-47 - plan R2)
expect_jq "record with another run's id: the state recorded" "$out" '.history[-1].item == "0-47" and .history[-1].stage == "plan"'
if [ -f .git/autopilot/LOCK ]; then ok "record with another run's id leaves that run's lock"; else fail "record with another run's id removed the lock"; fi
out=$($ST record shipped 0-48 https://github.com/o/r/pull/9 - R1)
expect_jq "record with its own run id and no stage ('-'): no stage key" "$out" '.history[-1].item == "0-48" and (.history[-1] | has("stage") | not)'
if [ -f .git/autopilot/LOCK ]; then fail "record with its own run id left the lock"; else ok "record with its own run id releases its lock"; fi

echo '{not json' > .git/autopilot/state.json
expect_jq "an unreadable state trips the breaker" "$($ST get)" '.consecutiveBlocked == 99'

echo "isolation.sh (backlog #0-252)"
IS=plugins/autopilot/scripts/isolation.sh
rm -rf .git/autopilot/isolation .git/autopilot/LOCK
out=$($IS R7); rc=$?
expect_refused "no lock: refused" "$out" "$rc" "no run holds the lock (/"
# The lock is older than the records made below, as a run's lock is older than its probe.
echo "R7 x" > .git/autopilot/LOCK && touch -t 202001010000 .git/autopilot/LOCK
expect_jq "no record: no agent type, and why" "$($IS R7)" '.agentType == null and (.reason | contains("no isolation probe was recorded for run R7"))'
mkdir -p .git/autopilot/isolation && ln -sn review-general .git/autopilot/isolation/R7
expect_jq "the probe's record: its agent type" "$($IS R7)" '. == {agentType: "review-general"}'
expect_jq "another run's record is not this run's" "$($IS R8)" '.agentType == null'
ln -sn workflow-subagent .git/autopilot/isolation/R9
expect_jq "another agent type is answered as it is" "$($IS R9)" '.agentType == "workflow-subagent"'
ln -sn 'not a type' .git/autopilot/isolation/R10
out=$($IS R10); rc=$?
expect_refused "a record that holds no agent type: refused" "$out" "$rc" "holds no agent type"
# Backlog #0-347: the plugin's agent type, `<plugin>:<agent>`, one `:` at most.
ln -sn autopilot:review-general .git/autopilot/isolation/R13
expect_jq "the plugin's agent type is answered as it is" "$($IS R13)" '. == {agentType: "autopilot:review-general"}'
for bad in 'a:b:c' ':review-general' 'autopilot:' 'Autopilot:review-general' 'autopilot:Review-general'; do
    rm -f .git/autopilot/isolation/R14 && ln -sn "$bad" .git/autopilot/isolation/R14
    out=$($IS R14); rc=$?
    expect_refused "a record '$bad': refused" "$out" "$rc" "holds no agent type"
done
mkdir -p .git/autopilot/isolation/R11
out=$($IS R11); rc=$?
expect_refused "a record that is not a symlink: refused" "$out" "$rc" "is not a symlink"
for bad in '' '../R7' 'R7 R8' 'a/b'; do
    out=$($IS "$bad"); rc=$?
    expect_refused "a run id '$bad': refused" "$out" "$rc" "usage: isolation.sh <run id>"
done
out=$($IS R7 R8); rc=$?
expect_refused "two run ids: refused" "$out" "$rc" "usage: isolation.sh <run id>"
# Review round 1 (sec-3c8e): a record planted before the run, under the run id it would get, is not this run's probe.
# The link's own time counts (touch -h): it points to a type name, so a test that followed it would read nothing.
ln -sn review-general .git/autopilot/isolation/R12 && touch -h -t 201901010000 .git/autopilot/isolation/R12
expect_jq "a record older than the lock: not this run's" "$($IS R12)" \
    '.agentType == null and (.reason | contains("older than the lock, so it is not this run'"'"'s probe"))'
rm -rf .git/autopilot/isolation && mkdir -p "$WORK/elsewhere" && ln -sn review-general "$WORK/elsewhere/R7" && ln -s "$WORK/elsewhere" .git/autopilot/isolation
out=$($IS R7); rc=$?
expect_refused "the records' directory is a symlink: refused" "$out" "$rc" "is a symlink, so its records are not the probe's"
rm -rf .git/autopilot/isolation .git/autopilot/LOCK

if [ "$failures" -gt 0 ]; then echo "$failures state test(s) failed"; exit 1; fi
echo "All state tests passed."
