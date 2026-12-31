#!/usr/bin/env bash
# ============================================================
# Local autopilot state in state.json of the run's state directory (_common.sh's STATE_DIR, in git's directory; backlog #0-236).
#   state.sh get
#   state.sh record <shipped|blocked> <item> [pr-url|-] [stage|-] [<run id>]   (also releases the lock; with a run
#     id only that run's, backlog #0-251: a run that lost its lock to another never removes the other's)
#     stage: the autopilot phase a blocked item stopped in (pick, plan, implement, review, settle, acceptance, ship),
#     so the audit can tell where a problem was detected from where it was introduced (backlog #0-122; #0-42's
#     history said only "blocked", with no PR and no stage). "-" stands for "no PR", or for no stage.
#     With a run id the history entry names it (`run`), and what the run cost is then written to traces/<run id>.json
#     beside state.json (run-trace.sh; backlog #0-204): the measuring comes last, once the lock is released, the state
#     written and printed, so nothing that goes wrong in it can lose either. A trace that fails says so in its file;
#     no file is written when the run id is no file name (a path) or the file itself cannot be written.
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

# write_trace <run id> <base sha> <branch>: the run's trace in its own file, never in the history, whose every entry
# `record` prints for an agent to copy. Prints nothing and never fails its caller (backlog #0-204).
write_trace() {
    local dir="$STATE_DIR/traces" out new
    # The run id becomes a file's name: the preflight's form (digits and a hyphen) and nothing that is a path.
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] || return 0
    mkdir -p "$dir" 2>/dev/null || return 0
    out=$("$FACTORY_SCRIPTS_DIR/run-trace.sh" "$1" "$2" "$3" 2>/dev/null)
    jq -e 'type == "object" and has("measured")' <<<"$out" >/dev/null 2>&1 \
        || out=$(jq -cn --arg r "$1" '{run: $r, measured: false, reason: "run-trace.sh gave no answer"}')
    # A temporary file of its own, not $tmp, whose name the state's move left free for anyone in a shared /tmp.
    new=$(mktemp "$dir/.XXXXXX" 2>/dev/null) || return 0
    { printf '%s\n' "$out" > "$new" && mv "$new" "$dir/$1.json"; } 2>/dev/null || rm -f "$new"
}
case "${1:-get}" in
    get) cat "$STATE_FILE" ;;
    record)
        outcome=${2:?shipped or blocked}; item=${3:?item id}; pr=${4:-}; stage=${5:-}; owner=${6:-}
        [ "$pr" = "-" ] && pr=""
        [ "$stage" = "-" ] && stage=""
        # $t, $i, $p, $s and $r are jq's variables (the --arg below), not the shell's (backlog #0-149).
        # shellcheck disable=SC2016
        case "$outcome" in
            shipped) filter='.consecutiveBlocked=0 | .shippedSinceAudit+=1 | .history=(.history+[{t:$t,item:$i,outcome:"shipped",pr:$p}])[-200:]' ;;
            blocked) filter='.consecutiveBlocked+=1 | .history=(.history+[{t:$t,item:$i,outcome:"blocked",pr:$p} + (if $s == "" then {} else {stage:$s} end)])[-200:]' ;;
            *) echo "unknown outcome: $outcome" >&2; exit 2 ;;
        esac
        # shellcheck disable=SC2016
        [ -z "$owner" ] || filter="$filter"' | .history[-1].run=$r'
        # Read before the lock goes: the trace places the branch's commits in the run's calls.
        base="" branch=""
        if [ -n "$owner" ] && [ "$(lock_field 1)" = "$owner" ]; then base=$(lock_field 2) branch=$(lock_field 3); fi
        # Release the lock even if the state cannot be updated; never replace the state with a failed write. With a run
        # id, only that run's lock (backlog #0-251); the state is recorded either way.
        if [ -z "$owner" ] || [ "$(lock_field 1)" = "$owner" ]; then
            rm -f "$STATE_DIR/LOCK"
        fi
        { jq --arg i "$item" --arg p "$pr" --arg s "$stage" --arg t "$now" --arg r "$owner" "$filter" "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"; } \
            || { echo '{"error":"state update failed; state file left unchanged"}'; exit 1; }
        cat "$STATE_FILE"
        [ -z "$owner" ] || write_trace "$owner" "$base" "$branch" ;;
    unlock)
        if [ $# -lt 2 ]; then rm -f "$STATE_DIR/LOCK"; echo '{"unlocked":true}'; exit 0; fi
        want=$2 lock="$STATE_DIR/LOCK"
        [ -f "$lock" ] || { echo '{"unlocked":false,"reason":"no run holds the lock"}'; exit 0; }
        run=$(lock_field 1)
        if [ -n "$run" ] && [ "$run" = "$want" ]; then rm -f "$lock"; echo '{"unlocked":true}'
        else jq -n --arg r "${run:-?}" '{unlocked: false, reason: ("the lock is held by run " + $r)}'; fi ;;
    touch)
        want=${2:-} lock="$STATE_DIR/LOCK"
        [ -n "$want" ] || { echo '{"touched":false,"reason":"usage: state.sh touch <run id>"}'; exit 0; }
        [ -f "$lock" ] || { echo '{"touched":false,"reason":"no lock"}'; exit 0; }
        run=$(lock_field 1)
        if [ -n "$run" ] && [ "$run" = "$want" ]; then
            if touch "$lock"; then echo '{"touched":true}'; else echo '{"touched":false,"reason":"cannot touch the lock"}'; fi
        else jq -n --arg r "${run:-?}" '{touched: false, reason: ("the lock is held by run " + $r)}'; fi ;;
    lock)
        lock="$STATE_DIR/LOCK"
        [ -f "$lock" ] || { echo '{"locked":false}'; exit 0; }
        run=$(lock_field 1) branch=$(lock_field 3)
        mtime=$(stat -c %Y "$lock" 2>/dev/null || stat -f %m "$lock" 2>/dev/null) \
            || { jq -n --arg r "${run:-?}" '{locked: true, runId: $r, error: "cannot read the time of the lock"}'; exit 0; }
        jq -n --arg r "${run:-?}" --arg b "${branch:-}" --argjson m $(( ( $(date +%s) - mtime ) / 60 )) \
            '{locked: true, runId: $r, branch: (if $b == "" then null else $b end), minutesSinceHeartbeat: $m}' ;;
    branch)
        # The run's own branch (backlog #0-131): the one guard-git-push.sh lets the autopilot push. Recorded once per
        # run, into the lock preflight.sh wrote (`<runId> <sha>` becomes `<runId> <sha> <branch>`); a second call, a
        # missing lock or a name that is not a feature branch is refused, so the branch cannot move mid-run.
        name=${2:-}
        lock="$STATE_DIR/LOCK"
        fail() { jq -n --arg e "$1" '{error: $e}'; exit 1; }
        [[ $name =~ ^[a-z]+/[A-Za-z0-9._-]+$ ]] || fail "not a feature branch name: ${name:0:80}"
        case "$name" in */main) fail "not a feature branch name: $name" ;; esac
        [ -f "$lock" ] || fail "no run holds the lock"
        [ -r "$lock" ] || fail "cannot read the lock"
        run=$(lock_field 1) sha=$(lock_field 2) recorded=$(lock_field 3) rest=$(lock_field 4)
        [ -n "${run:-}" ] && [ -n "${sha:-}" ] || fail "the lock holds no run and base commit"
        [ -z "${recorded:-}${rest:-}" ] || fail "this run already recorded its branch (${recorded:-?})"
        printf '%s %s %s\n' "$run" "$sha" "$name" > "$lock" || fail "cannot write the lock"
        jq -n --arg b "$name" '{branch: $b}' ;;
    *) echo "usage: state.sh get|record|unlock [<run id>]|branch <name>|touch <run id>|lock" >&2; exit 2 ;;
esac
