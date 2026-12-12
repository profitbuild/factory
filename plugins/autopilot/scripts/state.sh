#!/usr/bin/env bash
# ============================================================
# Local autopilot state in .ai/runs/state.json (gitignored).
#   state.sh get
#   state.sh record <shipped|blocked> <item> [pr-url|-] [stage|-] [<run id>]   (also releases the lock; with a run
#     id only that run's, backlog #0-251: a run that lost its lock to another never removes the other's)
#     stage: the autopilot phase a blocked item stopped in (pick, plan, implement, review, acceptance, ship),
#     so the audit can tell where a problem was detected from where it was introduced (backlog #0-122; #0-42's
#     history said only "blocked", with no PR and no stage). "-" stands for "no PR", or for no stage.
#   state.sh unlock [<run id>]   with a run id, only that run's lock (the owner's /autopilot:factory-unlock, backlog #0-251)
#   state.sh branch <type/name>   records the run's own branch in the lock, once (backlog #0-131)
#   state.sh touch <run id>       the run's heartbeat: refreshes its lock's mtime, only its own (backlog #0-251)
#   state.sh lock                 who holds the lock and how long ago it was last refreshed (backlog #0-251)
# Backlog #0-251: a lock turns stale FACTORY_LOCK_HOURS after its mtime (preflight.sh). It was written once, at the
# start, so a live run longer than that could be taken over; the workflow now touches it at every stage, and the
# window counts from the run's last stage. A dead run's lock (the Mac asleep, a workflow stopped) still turns stale
# then, or the owner releases it by naming its run: `unlock <run id>` removes nothing else, so a typo or a run that
# started since cannot lose its lock.
# Resetting the breaker or the audit counter is the owner's: scripts/factory-admin/state-reset.sh, which
# autopilot sessions may not run.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
state_init
now=$(date -u +%FT%TZ)
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT   # only record moves it into place; every other command leaves it behind otherwise
case "${1:-get}" in
    get) cat "$STATE_FILE" ;;
    record)
        outcome=${2:?shipped or blocked}; item=${3:?item id}; pr=${4:-}; stage=${5:-}; owner=${6:-}
        [ "$pr" = "-" ] && pr=""
        [ "$stage" = "-" ] && stage=""
        # $t, $i, $p and $s are jq's variables (the --arg below), not the shell's (backlog #0-149).
        # shellcheck disable=SC2016
        case "$outcome" in
            shipped) filter='.consecutiveBlocked=0 | .shippedSinceAudit+=1 | .history=(.history+[{t:$t,item:$i,outcome:"shipped",pr:$p}])[-200:]' ;;
            blocked) filter='.consecutiveBlocked+=1 | .history=(.history+[{t:$t,item:$i,outcome:"blocked",pr:$p} + (if $s == "" then {} else {stage:$s} end)])[-200:]' ;;
            *) echo "unknown outcome: $outcome" >&2; exit 2 ;;
        esac
        # Release the lock even if the state cannot be updated; never replace the state with a failed write. With a run
        # id, only that run's lock (backlog #0-251); the state is recorded either way.
        if [ -z "$owner" ] || [ "$(awk 'NR == 1 { print $1 }' "$RUNS_DIR/LOCK" 2>/dev/null)" = "$owner" ]; then
            rm -f "$RUNS_DIR/LOCK"
        fi
        { jq --arg i "$item" --arg p "$pr" --arg s "$stage" --arg t "$now" "$filter" "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"; } \
            || { echo '{"error":"state update failed; state file left unchanged"}'; exit 1; }
        cat "$STATE_FILE" ;;
    unlock)
        if [ $# -lt 2 ]; then rm -f "$RUNS_DIR/LOCK"; echo '{"unlocked":true}'; exit 0; fi
        want=$2 lock="$RUNS_DIR/LOCK"
        [ -f "$lock" ] || { echo '{"unlocked":false,"reason":"no run holds the lock"}'; exit 0; }
        run=$(awk 'NR == 1 { print $1 }' "$lock" 2>/dev/null)
        if [ -n "$run" ] && [ "$run" = "$want" ]; then rm -f "$lock"; echo '{"unlocked":true}'
        else jq -n --arg r "${run:-?}" '{unlocked: false, reason: ("the lock is held by run " + $r)}'; fi ;;
    touch)
        want=${2:-} lock="$RUNS_DIR/LOCK"
        [ -n "$want" ] || { echo '{"touched":false,"reason":"usage: state.sh touch <run id>"}'; exit 0; }
        [ -f "$lock" ] || { echo '{"touched":false,"reason":"no lock"}'; exit 0; }
        run=$(awk 'NR == 1 { print $1 }' "$lock" 2>/dev/null)
        if [ -n "$run" ] && [ "$run" = "$want" ]; then
            if touch "$lock"; then echo '{"touched":true}'; else echo '{"touched":false,"reason":"cannot touch the lock"}'; fi
        else jq -n --arg r "${run:-?}" '{touched: false, reason: ("the lock is held by run " + $r)}'; fi ;;
    lock)
        lock="$RUNS_DIR/LOCK"
        [ -f "$lock" ] || { echo '{"locked":false}'; exit 0; }
        run=$(awk 'NR == 1 { print $1 }' "$lock" 2>/dev/null) branch=$(awk 'NR == 1 { print $3 }' "$lock" 2>/dev/null)
        mtime=$(stat -c %Y "$lock" 2>/dev/null || stat -f %m "$lock" 2>/dev/null) \
            || { jq -n --arg r "${run:-?}" '{locked: true, runId: $r, error: "cannot read the time of the lock"}'; exit 0; }
        jq -n --arg r "${run:-?}" --arg b "${branch:-}" --argjson m $(( ( $(date +%s) - mtime ) / 60 )) \
            '{locked: true, runId: $r, branch: (if $b == "" then null else $b end), minutesSinceHeartbeat: $m}' ;;
    branch)
        # The run's own branch (backlog #0-131): the one guard-git-push.sh lets the autopilot push. Recorded once per
        # run, into the lock preflight.sh wrote (`<runId> <sha>` becomes `<runId> <sha> <branch>`); a second call, a
        # missing lock or a name that is not a feature branch is refused, so the branch cannot move mid-run.
        name=${2:-}
        lock="$RUNS_DIR/LOCK"
        fail() { jq -n --arg e "$1" '{error: $e}'; exit 1; }
        [[ $name =~ ^[a-z]+/[A-Za-z0-9._-]+$ ]] || fail "not a feature branch name: ${name:0:80}"
        case "$name" in */main) fail "not a feature branch name: $name" ;; esac
        [ -f "$lock" ] || fail "no run holds the lock"
        read -r run sha recorded rest < "$lock" || fail "cannot read the lock"
        [ -n "${run:-}" ] && [ -n "${sha:-}" ] || fail "the lock holds no run and base commit"
        [ -z "${recorded:-}${rest:-}" ] || fail "this run already recorded its branch (${recorded:-?})"
        printf '%s %s %s\n' "$run" "$sha" "$name" > "$lock" || fail "cannot write the lock"
        jq -n --arg b "$name" '{branch: $b}' ;;
    *) echo "usage: state.sh get|record|unlock [<run id>]|branch <name>|touch <run id>|lock" >&2; exit 2 ;;
esac
