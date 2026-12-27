#!/usr/bin/env bash
# ============================================================
# The spring-boot profile's build for the test gate (backlog #0-345): plugins/autopilot/scripts/run-tests.sh decides what to
# build and writes the gate's answer and artifact; this runs Maven and reads what it produced. Prints one JSON object:
#   {"status": "pass|fixable|stop", "exitCode", "summary": [lines], "tests": {<module>: counts}, "coverage": {...}}
#   pass    — ./mvnw verify succeeded for the modules (tests + JaCoCo check), the reports read, dependency:tree written
#   fixable — the build or a test failed: the implementer gets the summary and fixes it
#   stop    — the environment failed (no Docker, a dependency could not be downloaded), or a report could not be read
#   build.sh <modules, comma-separated> <log> <dependency-tree file> <marker file> [clean]
# clean: `clean verify`, nothing of an earlier build kept (run-tests.sh --clean, backlog #0-415).
# `-am` builds what they depend on. Never add -DskipTests here: this is the gate.
# Moved from run-tests.sh with the rest of what is Maven's (the spring-boot profile, ADR-0070); the counts and
# coverage rules below are unchanged (backlog #0-160).
# ============================================================
set -uo pipefail
. "$(dirname "$0")/lib.sh"

mods=${1:?modules} log=${2:?log} tree=${3:?tree file} marker=${4:?marker} clean=${5:-}
case "$clean" in ''|clean) ;; *) echo '{"status":"stop","exitCode":-1,"summary":["build.sh: the fifth argument may only be clean"],"tests":{},"coverage":{}}'; exit 0 ;; esac

# Reports older than the marker are from an earlier build (verify does not clean) and are never counted.
rm -f "$marker"; touch "$marker"
sleep 1    # file times have a one-second resolution on some filesystems: a report written in the same second would not be newer
# shellcheck disable=SC2086 # $clean is empty or the one word clean: unquoted, an empty one is no argument
factory_mvn $clean verify -pl "$mods" -am > "$log" 2>&1
rc=$?

if [ "$rc" -eq 0 ]; then
    status=pass
elif grep -Eq "$MAVEN_ENV_ERRORS" "$log"; then
    status=stop
else
    status=fixable
fi

summary=$( { grep -E '^\[ERROR\]|Tests run:.*Fail|FAILURE|BUILD (SUCCESS|FAILURE)|Coverage checks have not been met' "$log" | grep -v 'Re-run Maven\|-> \[Help' | tail -60; } | jq -R . | jq -s .)

# Surefire's counts are read from the elements, not from the <testsuite> attributes: with JUnit 5 @Nested
# classes surefire writes a `tests=` lower than the <testcase> elements it lists (oncall-service, 2026-10-23:
# tests="30" over 37 test cases; Maven's own summary counted 139 where the attributes summed to 125).
# without_cdata <file> — the report without its CDATA sections (captured output may hold any text, a
# "<testcase" too)
without_cdata() {
    awk '{ line = $0; out = ""
           while (1) {
               if (incdata) { i = index(line, "]]>"); if (!i) break; line = substr(line, i + 3); incdata = 0 }
               else { i = index(line, "<![CDATA["); if (!i) { out = out line; break }
                      out = out substr(line, 1, i - 1); line = substr(line, i + 9); incdata = 1 }
           }
           print out }' "$1"
}
# count_elements <element> <xml> — how many <element> start tags the text holds
count_elements() { printf '%s\n' "$2" | grep -oE "<$1([[:space:]/>]|\$)" | wc -l | tr -d ' '; }

# collect — the per-module numbers, from the reports this run wrote; returns 1 with a reason on stdout
collect() {
    local tests='{}' coverage='{}' m f xml n fl e s csv header sums
    for m in $MODULES; do
        for f in $(find "$m/target/surefire-reports" -maxdepth 1 -name 'TEST-*.xml' -newer "$marker" 2>/dev/null | sort); do
            xml=$(without_cdata "$f")
            if [ "$(count_elements testsuite "$xml")" -lt 1 ]; then echo "cannot read the counts of $f: no <testsuite>"; return 1; fi
            n=$(count_elements testcase "$xml"); fl=$(count_elements failure "$xml")
            e=$(count_elements error "$xml"); s=$(count_elements skipped "$xml")
            tests=$(printf '%s' "$tests" | jq --arg m "$m" --argjson n "$n" --argjson f "$fl" --argjson e "$e" --argjson s "$s" \
                '.[$m] = ((.[$m] // {suites:0, tests:0, failures:0, errors:0, skipped:0})
                          | .suites += 1 | .tests += $n | .failures += $f | .errors += $e | .skipped += $s)')
        done
        csv="$m/target/site/jacoco/jacoco.csv"
        if [ -f "$csv" ] && [ "$csv" -nt "$marker" ]; then
            header=$(head -1 "$csv" | tr -d '\r' | cut -d, -f8,9)
            [ "$header" = "LINE_MISSED,LINE_COVERED" ] || { echo "unexpected columns in $csv: $header"; return 1; }
            sums=$(awk -F, 'NR > 1 { m += $8; c += $9 } END { print m + 0, c + 0 }' "$csv")
            coverage=$(printf '%s' "$coverage" | jq --arg m "$m" --argjson mi "${sums% *}" --argjson co "${sums#* }" \
                '.[$m] = {lineMissed:$mi, lineCovered:$co, ratio:(if ($mi + $co) == 0 then null else (($co * 1000 / ($mi + $co)) | floor) / 1000 end)}')
        fi
    done
    for m in $(printf '%s' "$mods" | tr ',' ' '); do
        # A module with tests whose build wrote no test report did not run them: never read that as "0 tests".
        # Its coverage the same way (every such module binds jacoco:report to verify, root pom.xml): a missing
        # entry would read as "unknown" next to a module that has one.
        [ -d "$m/src/test" ] || continue
        if [ "$(printf '%s' "$tests" | jq --arg m "$m" 'has($m)')" != true ]; then
            echo "no test report from this run for $m"; return 1
        fi
        if [ "$(printf '%s' "$coverage" | jq --arg m "$m" 'has($m)')" != true ]; then
            echo "no jacoco.csv from this run for $m"; return 1
        fi
    done
    printf '%s\n%s\n' "$(printf '%s' "$tests" | jq -c .)" "$(printf '%s' "$coverage" | jq -c .)"
}

tests='{}' coverage='{}'
if [ "$status" = pass ]; then
    if ! numbers=$(collect); then
        status=stop; summary=$(jq -n --arg r "the gate's artifact could not be written: $numbers" '[$r]')
    elif ! factory_mvn dependency:tree -pl "$mods" -am -DoutputFile="$PWD/$tree" -DappendOutput=true >> "$log" 2>&1 || [ ! -s "$tree" ]; then
        status=stop; summary=$(jq -n --arg l "$log" '["dependency:tree failed after a green verify (see " + $l + ")"]')
    else
        tests=$(sed -n 1p <<<"$numbers"); coverage=$(sed -n 2p <<<"$numbers")
    fi
fi
rm -f "$marker"
jq -n --arg s "$status" --argjson rc "$rc" --argjson sum "$summary" --argjson t "$tests" --argjson c "$coverage" \
    '{status:$s, exitCode:$rc, summary:$sum, tests:$t, coverage:$c}'
