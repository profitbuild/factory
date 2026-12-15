#!/usr/bin/env bash
# ============================================================
# Runs the plugin's test files one after another (incident-platform backlog #0-393): the body of tests/run.sh and of
# checks/run.sh, two entry points since the second needs Ruby, which the job on git 2.43 has not. Each file runs to its
# end, whatever another did; the last lines name the ones that failed. Sourced, not run:
#
#   run_files <what they test> <tool>... -- <file>...
#
# Returns 0 when all passed; 1 when one did not, a tool is missing, or a file does not exist (a pattern nothing matched
# arrives as itself).
# ============================================================
run_files() {
    local what=$1 file name start rc ran=0 failed=()
    shift
    while [ "$1" != -- ]; do
        command -v "$1" >/dev/null || { echo "::error::$what need $1"; return 1; }
        shift
    done
    shift
    [ "$#" -gt 0 ] || { echo "::error::$what: no test file named"; return 1; }
    for file in "$@"; do
        [ -f "$file" ] || { echo "::error::no test file $file"; return 1; }
        name=$(basename "$file") start=$SECONDS
        echo "=== $name"
        case "$name" in
            *.mjs) node "$file" ;;
            *) "$file" ;;
        esac </dev/null
        rc=$?
        ran=$((ran+1))
        echo "=== $name: exit $rc, $((SECONDS - start)) s"
        [ "$rc" -eq 0 ] || failed+=("$name (exit $rc)")
    done
    if [ "${#failed[@]}" -gt 0 ]; then
        printf '::error::failed: %s\n' "${failed[@]}"
        echo "$what: ${#failed[@]} of $ran test file(s) failed."
        return 1
    fi
    echo "$what: all $ran test files passed."
}
