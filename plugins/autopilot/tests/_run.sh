#!/usr/bin/env bash
# ============================================================
# Runs the plugin's test files (incident-platform backlog #0-393): the body of tests/run.sh and of checks/run.sh, two
# entry points since the second needs Ruby, which the job on git 2.43 has not. Each file runs to its end, whatever
# another did; the last lines name the ones that failed. Sourced, not run:
#
#   run_files <what they test> <tool>... -- <file>...      PLUGIN_TEST_JOBS=<n> to bound it (default: one per processor)
#
# The files run at the same time, at most PLUGIN_TEST_JOBS at once (incident-platform backlog #0-413): one after another
# they took 4 of the 6.5 minutes of CI's `Test` job, and every review round of a factory pull request waits for it.
# Each works in a temporary directory of its own, so none races another. Each one's output goes to a file of its own
# and is printed whole once all have ended, in the order given, as before: `=== <name>`, its output, `=== <name>: exit
# <n>, <s> s`. The slots are polled (bash 3.2, macOS, has no `wait -n`), as the runner of incident-platform backlog
# #0-339 does. Its own variable: every file inherits the environment. A file may run a pool of its own
# (checks/test-agent-commands.sh, `JOBS`), so up to PLUGIN_TEST_JOBS x JOBS processes can run at once; accepted, its
# processes are short.
#
# Stopped before the end (a signal: CI's timeout or cancel, Ctrl-C), it stops the files still running (each file's
# runner passes the TERM on to its file; what a file started itself is the file's to stop), and prints what every file
# said so far, naming the ones that had not ended: one that hangs is named, not lost with its log (review round 1 of
# #0-413). It then ends the caller's shell, 130 for an INT and 143 for a TERM, without the caller's own INT or TERM
# trap: a caller does nothing after run_files that a stopped run should still do (backlog #0-416, review round 2 of
# #0-413).
# Only the TERM is tested (test-runners.sh): a non-interactive bash starts a job in the background with SIGINT ignored,
# so a test cannot send its INT to a runner it starts.
#
# Returns 0 when all passed; 1 when one did not, a tool is missing, or a file does not exist (a pattern nothing matched
# arrives as itself); all of these are known before any file starts. A file whose runner left no result (it died) is
# no pass: exit 255.
# ============================================================

# _run_files_report <directory> <file>... — every file's output so far, in the order given; the ones without a result
# are named as not ended.
_run_files_report() {
    local out=$1 i=0 file
    shift
    for file in "$@"; do
        echo "=== $(basename "$file")"
        cat "$out/$i.log" 2>/dev/null
        [ -f "$out/$i.result" ] || echo "=== $(basename "$file"): had not ended when the run was stopped"
        i=$((i + 1))
    done
}

run_files() {
    local what=$1 file name i rc secs ran=0 failed=() out jobs_max prev_traps
    shift
    while [ "$1" != -- ]; do
        command -v "$1" >/dev/null || { echo "::error::$what need $1"; return 1; }
        shift
    done
    shift
    [ "$#" -gt 0 ] || { echo "::error::$what: no test file named"; return 1; }
    for file in "$@"; do
        [ -f "$file" ] || { echo "::error::no test file $file"; return 1; }
    done
    jobs_max=${PLUGIN_TEST_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
    [[ $jobs_max =~ ^[1-9][0-9]*$ ]] || { echo "::error::PLUGIN_TEST_JOBS must be a positive number, not: $jobs_max"; return 1; }
    out=$(mktemp -d) || { echo "::error::$what: no temporary directory"; return 1; }
    # The caller's INT and TERM traps come back once the files have ended. Its EXIT trap is never touched: in a command
    # substitution `trap -p` shows the caller's, and setting it again there would run it when that subshell ends.
    prev_traps=$(trap -p INT TERM)
    # shellcheck disable=SC2064 # expanded now on purpose: this call's directory and files
    trap "_run_files_stop 130 $(printf '%q ' "$out" "$@")" INT
    # shellcheck disable=SC2064 # as above
    trap "_run_files_stop 143 $(printf '%q ' "$out" "$@")" TERM
    i=0
    for file in "$@"; do
        while [ "$(jobs -rp | wc -l)" -ge "$jobs_max" ]; do sleep 0.2; done
        (
            start=$SECONDS
            # The file is this runner's own child, in the background, so that a TERM to the runner reaches it too (no
            # pkill in every image). Not a backgrounded `case`: that is one more subshell between the two.
            if [[ $file == *.mjs ]]; then node "$file" </dev/null >"$out/$i.log" 2>&1 &
            else "$file" </dev/null >"$out/$i.log" 2>&1 &
            fi
            child=$!
            # It waits for the file it stopped: a child left unreaped would be a zombie under a PID 1 that reaps none
            # (a CI job's container), still "alive" to `kill -0` (review round 1, CI of the second commit).
            trap 'kill -TERM "$child" 2>/dev/null; wait "$child" 2>/dev/null; exit 143' TERM
            wait "$child"
            echo "$? $((SECONDS - start))" >"$out/$i.result"
        ) &
        i=$((i + 1))
    done
    wait
    i=0
    for file in "$@"; do
        name=$(basename "$file")
        echo "=== $name"
        cat "$out/$i.log"
        # No result file: the runner itself died, which is no pass.
        { read -r rc secs <"$out/$i.result"; } 2>/dev/null || { rc=255; secs='?'; }
        echo "=== $name: exit $rc, $secs s"
        ran=$((ran + 1))
        [ "$rc" -eq 0 ] || failed+=("$name (exit $rc)")
        i=$((i + 1))
    done
    rm -rf "$out"
    trap - INT TERM
    eval "$prev_traps"
    if [ "${#failed[@]}" -gt 0 ]; then
        printf '::error::failed: %s\n' "${failed[@]}"
        echo "$what: ${#failed[@]} of $ran test file(s) failed."
        return 1
    fi
    echo "$what: all $ran test files passed."
}

# _run_files_stop <exit status> <directory> <file>... — a signal stopped the run: the files still running are stopped
# (each runner passes the TERM on), what each said is printed, and the run ends in failure with the signal's status.
_run_files_stop() {
    local status=$1 out=$2 pid
    shift 2
    for pid in $(jobs -p); do kill -TERM "$pid" 2>/dev/null; done
    wait 2>/dev/null
    _run_files_report "$out" "$@"
    echo "::error::the run was stopped before every file had ended"
    rm -rf "$out"
    exit "$status"
}
