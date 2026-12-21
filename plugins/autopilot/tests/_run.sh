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
# <n>, <s> s`. The slots are polled (bash 3.2, macOS, has no `wait -n`), as incident-platform's run-parallel.sh does
# (its backlog #0-339). Its own variable: every file inherits the environment.
#
# Returns 0 when all passed; 1 when one did not, a tool is missing, or a file does not exist (a pattern nothing matched
# arrives as itself); all of these are known before any file starts.
# ============================================================
run_files() {
    local what=$1 file name i rc secs ran=0 failed=() out jobs_max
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
    i=0
    for file in "$@"; do
        while [ "$(jobs -rp | wc -l)" -ge "$jobs_max" ]; do sleep 0.2; done
        (
            start=$SECONDS
            case "$file" in
                *.mjs) node "$file" ;;
                *) "$file" ;;
            esac </dev/null >"$out/$i.log" 2>&1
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
        # No result file: the subshell itself died, which is no pass.
        read -r rc secs <"$out/$i.result" 2>/dev/null || { rc=255; secs='?'; }
        echo "=== $name: exit $rc, $secs s"
        ran=$((ran + 1))
        [ "$rc" -eq 0 ] || failed+=("$name (exit $rc)")
        i=$((i + 1))
    done
    rm -rf "$out"
    if [ "${#failed[@]}" -gt 0 ]; then
        printf '::error::failed: %s\n' "${failed[@]}"
        echo "$what: ${#failed[@]} of $ran test file(s) failed."
        return 1
    fi
    echo "$what: all $ran test files passed."
}
