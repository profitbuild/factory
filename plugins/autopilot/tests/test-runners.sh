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

# At the same time (incident-platform backlog #0-413), shown by the order of what the files write, not by a clock:
# a file of two may start while the other runs, and with a bound of 1 never does. The output keeps the order given.
M="$WORK/marks"
printf '#!/bin/sh\necho "start slow" >>"%s"; sleep 1; echo "end slow" >>"%s"; echo "slow done"\n' "$M" "$M" >"$WORK/test-slow.sh"
printf '#!/bin/sh\nsleep 0.3; echo "start fast" >>"%s"; echo "end fast" >>"%s"; echo "fast done"\n' "$M" "$M" >"$WORK/test-fast.sh"
chmod +x "$WORK/test-slow.sh" "$WORK/test-fast.sh"
# marks_say <name> <bound> <the marks wanted, one line> — runs both files under the bound and compares the marks.
marks_say() {
    local name=$1 bound=$2 want=$3 out rc got
    : >"$M"
    out=$(PLUGIN_TEST_JOBS=$bound run_files X git -- "$WORK/test-slow.sh" "$WORK/test-fast.sh" 2>&1); rc=$?
    got=$(tr '\n' ' ' <"$M")
    if [ "$rc" -eq 0 ] && [ "$got" = "$want" ] && [ "$(grep -o 'slow done\|fast done' <<<"$out" | tr '\n' ' ')" = "slow done fast done " ]
    then echo "  ok: $name"
    else echo "::error::$name: exit $rc, marks '$got', wanted '$want': ${out//$'\n'/ | }"; failures=$((failures+1)); fi
}
marks_say "the files run at once, their output in the order given" 2 "start slow start fast end fast end slow "
marks_say "a bound of 1: one after another" 1 "start slow end slow start fast end fast "
# shellcheck disable=SC2016 # $1 and $2 are the inner bash's arguments, not this script's
expect 1 "a bound that is no number" "PLUGIN_TEST_JOBS must be a positive number" env PLUGIN_TEST_JOBS=0 bash -c '. "$1"; run_files X git -- "$2"' _ "$here/_run.sh" "$WORK/test-a.sh"
# A file whose runner dies leaves no result: no pass, and no shell message about the missing file.
# shellcheck disable=SC2016 # the stub's own $PPID: its runner
printf '#!/bin/sh\nkill -9 $PPID\n' >"$WORK/test-dies.sh"; chmod +x "$WORK/test-dies.sh"
expect 1 "a runner that died: exit 255" "failed: test-dies.sh (exit 255)" run_files X git -- "$WORK/test-dies.sh"
out=$(run_files X git -- "$WORK/test-dies.sh" 2>&1)
if grep -q 'No such file' <<<"$out"; then echo "::error::a runner that died: the shell's message leaked: ${out//$'\n'/ | }"; failures=$((failures+1))
else echo "  ok: a runner that died: no shell message"; fi
# Stopped before the end (review round 1 of #0-413): the file that hangs is named, what the others said is printed,
# the hanging one is stopped, and the run fails.
printf '#!/bin/sh\necho $$ >"%s"\necho "hanging"\nsleep 30\n' "$WORK/hang.pid" >"$WORK/test-hang.sh"; chmod +x "$WORK/test-hang.sh"
rm -f "$WORK/hang.pid"
bash -c '. "$1"; run_files X git -- "$2" "$3"' _ "$here/_run.sh" "$WORK/test-hang.sh" "$WORK/test-a.sh" >"$WORK/stopped" 2>&1 &
runner=$!
# Until the hanging file has started (the runner prints nothing before the end), then a moment for the other to end.
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$WORK/hang.pid" ] && break; sleep 0.3; done
sleep 0.5; kill -TERM "$runner"; wait "$runner"; rc=$?
hang=$(cat "$WORK/hang.pid" 2>/dev/null)
if [ "$rc" -eq 143 ] && grep -q 'test-hang.sh: had not ended when the run was stopped' "$WORK/stopped" \
    && grep -q '^hanging' "$WORK/stopped" && grep -q 'ran test-a.sh' "$WORK/stopped" && sleep 0.5 && ! kill -0 "$hang" 2>/dev/null
then echo "  ok: stopped by a TERM: exit 143, the hanging file named and stopped, every output printed"
else echo "::error::stopped: exit $rc, hang $hang alive: $(kill -0 "$hang" 2>/dev/null && echo yes || echo no): $(tr '\n' '|' <"$WORK/stopped")"; failures=$((failures+1)); kill "$hang" 2>/dev/null; fi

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
