#!/usr/bin/env bash
# ============================================================
# Tests tests/_run.sh, the body of tests/run.sh and checks/run.sh, and the rule of checks/run.sh that a check has a file of
# cases (incident-platform backlog #0-393): what would leave CI green with a test not run. On files made up here, with a
# stub `ruby`, so it runs in the job without Ruby too.
# Run: plugins/autopilot/tests/test-runners.sh   (tests/run.sh runs it in profitbuild/factory's CI)
# ============================================================
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
# shellcheck source=_run.sh
. "$here/_run.sh" || exit 1

# file <name> <exit status> — a test file that says its name and exits so.
file() { printf '#!/bin/sh\necho "ran %s"\nexit %s\n' "$1" "$2" >"$WORK/$1" && chmod +x "$WORK/$1"; }
# expect <exit status> <name> <text the output must contain> <command...>
expect() {
    local want=$1 name=$2 text=$3 out rc=0
    shift 3
    out=$("$@" 2>&1) || rc=$?
    if [ "$rc" -eq "$want" ] && grep -qF -- "$text" <<<"$out"; then echo "  ok: $name"
    else echo "::error::$name: exit $rc, wanted $want and \"$text\": ${out//$'\n'/ | }"; failures=$((failures+1)); fi
}

echo "tests/_run.sh"
file test-a.sh 0; file test-b.sh 3; file test-c.sh 0
expect 0 "every file passes" "X: all 2 test files passed." run_files X git -- "$WORK/test-a.sh" "$WORK/test-c.sh"
expect 1 "one fails, and is named" "failed: test-b.sh (exit 3)" run_files X git -- "$WORK/test-a.sh" "$WORK/test-b.sh" "$WORK/test-c.sh"
expect 1 "the files after it still run" "ran test-c.sh" run_files X git -- "$WORK/test-b.sh" "$WORK/test-c.sh"
expect 1 "a tool that is missing" "X need no-such-tool" run_files X no-such-tool -- "$WORK/test-a.sh"
expect 1 "a file that does not exist (a pattern nothing matched)" "no test file $WORK/none-*.sh" run_files X git -- "$WORK"/none-*.sh
expect 1 "no file at all" "X: no test file named" run_files X git --
chmod -x "$WORK/test-c.sh"
expect 1 "a file that cannot be run" "failed: test-c.sh" run_files X git -- "$WORK/test-c.sh"

echo "checks/run.sh: a check has a file of cases"
mkdir -p "$WORK/p/checks" "$WORK/p/tests" "$WORK/bin"
cp "$here/../checks/run.sh" "$WORK/p/checks/"; cp "$here/_run.sh" "$WORK/p/tests/"
printf '#!/bin/sh\n' >"$WORK/bin/ruby"; chmod +x "$WORK/bin/ruby"
runner() { PATH="$WORK/bin:$PATH" "$WORK/p/checks/run.sh"; }
: >"$WORK/p/checks/check-x.rb"
# shellcheck disable=SC2016 # $HERE is the stub's own text
printf '#!/bin/sh\n: "$HERE/check-x.rb"\n' >"$WORK/p/checks/test-x.sh"; chmod +x "$WORK/p/checks/test-x.sh"
expect 0 "a check with its cases" "all 1 test files passed." runner
: >"$WORK/p/checks/check-y.rb"
expect 1 "a check no test file runs" "no test-*.sh of checks/ runs check-y.rb" runner
echo '# tests ./check-y.rb' >>"$WORK/p/checks/test-x.sh"
expect 1 "... nor one named in a comment alone" "no test-*.sh of checks/ runs check-y.rb" runner

if [ "$failures" -gt 0 ]; then echo "$failures runner test(s) failed."; exit 1; fi
echo "All runner tests passed."
