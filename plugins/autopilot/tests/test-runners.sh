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

# At the same time (incident-platform backlog #0-413): files of 3 s and 2 s end in under 5 s (one after another they take
# 5 or more; whole seconds are measured), and the output keeps the order given, though the second ends first.
printf '#!/bin/sh\nsleep 3\necho "slow done"\n' >"$WORK/test-slow.sh"; printf '#!/bin/sh\nsleep 2\necho "fast done"\n' >"$WORK/test-fast.sh"
chmod +x "$WORK/test-slow.sh" "$WORK/test-fast.sh"
start=$(date +%s)
out=$(PLUGIN_TEST_JOBS=2 run_files X git -- "$WORK/test-slow.sh" "$WORK/test-fast.sh" 2>&1); rc=$?
took=$(( $(date +%s) - start ))
if [ "$rc" -eq 0 ] && [ "$took" -lt 5 ] && [ "$(grep -o 'slow done\|fast done' <<<"$out" | tr '\n' ' ')" = "slow done fast done " ]
then echo "  ok: the files run at once, their output in the order given"
else echo "::error::at once: exit $rc, $took s: ${out//$'\n'/ | }"; failures=$((failures+1)); fi
# shellcheck disable=SC2016 # $1 and $2 are the inner bash's arguments, not this script's
expect 1 "a bound that is no number" "PLUGIN_TEST_JOBS must be a positive number" env PLUGIN_TEST_JOBS=0 bash -c '. "$1"; run_files X git -- "$2"' _ "$here/_run.sh" "$WORK/test-a.sh"
# shellcheck disable=SC2016 # as above
expect 0 "one at a time, bounded to 1" "X: all 2 test files passed." env PLUGIN_TEST_JOBS=1 bash -c '. "$1"; run_files X git -- "$2" "$3"' _ "$here/_run.sh" "$WORK/test-a.sh" "$WORK/test-fast.sh"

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
