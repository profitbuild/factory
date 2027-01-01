#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/run-tests.sh — the autopilot's test gate and its artifact (backlog #0-160):
# what the reviewers read instead of "the gate passed". In a temporary repository with two modules and a
# stub ./mvnw that writes surefire and JaCoCo reports (or stale, broken or no reports) as $MVN_MODE says.
# The point of most cases: a report the gate cannot read, or one from an earlier build, stops the gate —
# an artifact with missing numbers would tell a reviewer "0 tests".
# Every answer a case makes is also held to the dispatcher's own check of it (incident-platform backlog #0-280):
# FACTORY_CHECKOUT names a checkout of `factory`, and check-gate-answers.mjs runs its checkGateAnswer on each answer, the
# real output of each path. `factory`'s CI names its own tree; a product that runs the dispatcher at another version names
# a checkout of that one (incident-platform's Lint Workflows, at its adapter's factoryVersion). Unset, that part is
# skipped with a line saying so; the checker's own cases run either way, against a fake adapter.mjs.
# Run: plugins/autopilot/tests/test-run-tests.sh   (profitbuild/factory's CI runs it through run.sh)
#      FACTORY_CHECKOUT=<a checkout of factory> plugins/autopilot/tests/test-run-tests.sh   (with the contract)
# ============================================================
set -uo pipefail

# shellcheck source=_product.sh
. "$(dirname "$0")/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# The made-up product whose files the cases copy; the plugin in it is this one.
SRC=$WORK/test-product
make_product "$SRC" || exit 1
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }
ANSWERS="$WORK/answers"; mkdir -p "$ANSWERS"; answered=0
# keep <json>: one answer of the gate, for the contract check at the end (#0-280)
keep() { answered=$((answered+1)); printf '%s' "$1" > "$ANSWERS/$(printf '%03d' "$answered").json"; }

mkdir -p "$WORK/repo/plugins/autopilot/scripts" "$WORK/repo/.ai/rules"
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/_protected.sh "$SRC"/plugins/autopilot/scripts/_config.sh \
   "$SRC"/plugins/autopilot/scripts/changed-paths.sh "$SRC"/plugins/autopilot/scripts/run-tests.sh "$WORK/repo/plugins/autopilot/scripts/"
# The product's configuration and its profile (backlog #0-345): the scripts read them from the base commit.
mkdir -p "$WORK/repo/plugins/autopilot/profiles" "$WORK/repo/.factory"
cp -R "$SRC/plugins/autopilot/profiles/spring-boot" "$WORK/repo/plugins/autopilot/profiles/"
cp "$SRC/.factory/autopilot.json" "$WORK/repo/.factory/"
cp "$SRC/.ai/rules/protected-paths.md" "$WORK/repo/.ai/rules/"

# The stub Maven: `verify` writes one surefire report and a jacoco.csv per module of -pl (MVN_MODE changes
# what it writes); `dependency:tree` writes -DoutputFile.
cat > "$WORK/repo/mvnw" <<'STUB'
#!/usr/bin/env bash
[ -n "${MVN_CALLS:-}" ] && echo "$*" >> "$MVN_CALLS"
goal="" mods="" out=""
for a in "$@"; do
    case "$a" in
        verify|dependency:tree) goal=$a ;;
        -DoutputFile=*) out=${a#-DoutputFile=} ;;
    esac
done
while [ $# -gt 0 ]; do [ "$1" = -pl ] && mods=$2; shift; done
mode=${MVN_MODE:-ok}
if [ "$goal" = dependency:tree ]; then
    [ "$mode" = treefail ] && { echo "[ERROR] tree"; exit 1; }
    for m in $(echo "$mods" | tr ',' ' '); do echo "com.example:$m:jar:1.0" >> "$out"; done
    exit 0
fi
echo "[INFO] stub verify $mods"
# The gate's Maven call is the spring-boot profile's factory_mvn (lib.sh; backlog #0-181, #0-345): the environment's options never reach Maven.
[ -n "${MAVEN_OPTS:-}${JAVA_TOOL_OPTIONS:-}" ] && { echo "[ERROR] the environment's options reached Maven"; exit 1; }
[ "$mode" = nodocker ] && { echo "[ERROR] Could not find a valid Docker environment"; echo "BUILD FAILURE"; exit 1; }
[ "$mode" = fail ] && { echo "[ERROR] Tests run: 3, Failures: 1"; echo "BUILD FAILURE"; exit 1; }
[ "$mode" = stale ] && exit 0
[ "$mode" = touch ] && echo changed >> README.md
[ "$mode" = untracked ] && echo new > generated.txt
for m in $(echo "$mods" | tr ',' ' '); do
    mkdir -p "$m/target/surefire-reports" "$m/target/site/jacoco"
    if [ "$mode" = nosuite ]; then
        printf '<?xml version="1.0"?>\n<testrun name="A">\n</testrun>\n' > "$m/target/surefire-reports/TEST-A.xml"
    else
        # As surefire writes a class with @Nested tests: its tests="4" undercounts the five <testcase>
        # elements (seen on oncall-service: tests="30" over 37). The captured output holds tags as text.
        cat > "$m/target/surefire-reports/TEST-A.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<testsuite xmlns:xsi="x" name="A" time="1" tests="4" errors="0" skipped="1" failures="0">
  <properties><property name="p" value="v"/></properties>
  <testcase name="t1" classname="A" time="0"/>
  <testcase name="t2" classname="A" time="0">
    <system-out><![CDATA[log line <testcase name="fake"> <failure message="not real"/>
second line ]]></system-out>
  </testcase>
  <testcase name="t3" classname="A" time="0"><skipped/></testcase>
  <testcase name="n1" classname="A$Nested" time="0"/>
  <testcase name="n2" classname="A$Nested" time="0"/>
</testsuite>
XML
        if [ "$mode" = ignored ]; then
            printf '<?xml version="1.0"?>\n<testsuite name="B" tests="2" errors="1" skipped="0" failures="1">\n<testcase name="b1"><failure message="x" type="AssertionError">trace</failure></testcase>\n<testcase name="b2"><error message="y"/></testcase>\n</testsuite>\n' > "$m/target/surefire-reports/TEST-B.xml"
        else
            printf '<?xml version="1.0"?>\n<testsuite name="B" tests="2" errors="0" skipped="0" failures="0">\n<testcase name="b1"/>\n<testcase name="b2"/>\n</testsuite>\n' > "$m/target/surefire-reports/TEST-B.xml"
        fi
    fi
    if [ "$mode" = nocsv ]; then
        :
    elif [ "$mode" = badcsv ]; then
        printf 'GROUP,PACKAGE,CLASS,INSTRUCTION_MISSED,INSTRUCTION_COVERED,BRANCH_MISSED,BRANCH_COVERED,COMPLEXITY_MISSED,COMPLEXITY_COVERED\n' > "$m/target/site/jacoco/jacoco.csv"
    else
        printf 'GROUP,PACKAGE,CLASS,INSTRUCTION_MISSED,INSTRUCTION_COVERED,BRANCH_MISSED,BRANCH_COVERED,LINE_MISSED,LINE_COVERED,COMPLEXITY_MISSED,COMPLEXITY_COVERED\ng,p,A,1,9,0,0,10,30,0,0\ng,p,B,0,5,0,0,0,10,0,0\n' > "$m/target/site/jacoco/jacoco.csv"
    fi
done
echo "BUILD SUCCESS"
STUB
chmod +x "$WORK/repo/mvnw"

# The stub secret scan at the configuration's secretScan.command (backlog #0-156): SCAN_MODE says what it answers, and
# SCAN_ARGS, if set, gets the range it was given. Committed in the base, as the product's own script is.
mkdir -p "$WORK/repo/.github/scripts"
cat > "$WORK/repo/.github/scripts/secret-scan-local.sh" <<'STUB'
#!/usr/bin/env bash
[ -n "${SCAN_ARGS:-}" ] && echo "$1 $2" > "$SCAN_ARGS"
case "${SCAN_MODE:-clean}" in
    clean) echo "No secret in the 1 commit(s)."; exit 0 ;;
    found)
        echo "::warning file=b.txt::commit 0123456789ab adds or removes an allow comment in b.txt"
        echo "::error file=a.txt,line=3::generic-api-key in commit 0123456789ab: a secret, or what looks like one"
        echo "1 finding(s) in the 1 commit(s)."
        exit 1 ;;
    silent) exit 1 ;;
    broken) echo "::error::no betterleaks to scan with"; exit 2 ;;
esac
exit 3
STUB
chmod +x "$WORK/repo/.github/scripts/secret-scan-local.sh"

cd "$WORK/repo" || exit 1
git init -q -b main
printf '.ai/runs/\ntarget/\n' > .gitignore
for m in notification-service oncall-service; do
    mkdir -p "$m/src/main/java/x" "$m/src/test/java/x"
    echo 'class A {}' > "$m/src/main/java/x/A.java"; echo 'class ATest {}' > "$m/src/test/java/x/ATest.java"
done
echo '# readme' > README.md
git add -A && git -c user.email=t@t -c user.name=t commit -q -m base

# branch <path> ... — a fresh branch from main with one line appended to each path, committed
branch() {
    git checkout -q -f main; git clean -qfdx -e .ai/runs >/dev/null
    git checkout -q -B feat/0-1-t main
    for p in "$@"; do echo "// change" >> "$p"; done
    git add -A && git -c user.email=t@t -c user.name=t commit -q -m t
}

# expect <name> <jq expression on the gate's JSON> <mode> [run-tests args...] — the gate's output must satisfy it
expect() {
    local name=$1 expr=$2 mode=$3; shift 3
    local out; out=$(MVN_MODE=$mode FACTORY_BASE_REF=main plugins/autopilot/scripts/run-tests.sh "$@")
    keep "$out"
    if printf '%s' "$out" | jq -e "$expr" >/dev/null 2>&1; then ok "$name"
    else fail "$name: '$expr' is false for: $(printf '%s' "$out" | head -c 600)"; fi
    LAST=$out
}
# artifact <name> <jq expression on the artifact file of the last run>
artifact() {
    local path; path=$(printf '%s' "$LAST" | jq -r '.artifact // empty')
    if [ -n "$path" ] && jq -e "$2" "$path" >/dev/null 2>&1; then ok "$1"
    else fail "$1: '$2' is false for the artifact '$path': $( [ -n "$path" ] && head -c 600 "$path")"; fi
}

echo "run-tests.sh: the gate's artifact"
branch notification-service/src/main/java/x/A.java
expect "a green build passes and names its artifact" '.status == "pass" and (.artifact | endswith("gate-r1-0.json"))' ok 0-1 1-0
artifact "the artifact holds the tested HEAD, clean" ".head == \"$(git rev-parse HEAD)\" and .dirty == false and .modules == \"notification-service\""
artifact "tests are the <testcase> elements, not surefire's tests= (undercounts @Nested), outside CDATA" '.tests["notification-service"] == {suites:2, tests:7, failures:0, errors:0, skipped:1}'
artifact "totals are the sum of the modules" '.totals == {tests:7, failures:0, errors:0, skipped:1}'
artifact "line coverage per module from jacoco.csv" '.coverage["notification-service"] == {lineMissed:10, lineCovered:40, ratio:0.8}'
artifact "a module outside the build is not reported" '.tests | has("oncall-service") | not'
artifact "built lists the modules the numbers come from" '.built == ["notification-service"]'
artifact "the dependency tree was written and is named" '.dependencyTree != null'
tree=$(jq -r '.dependencyTree' "$(printf '%s' "$LAST" | jq -r .artifact)")
if grep -q 'notification-service' "$tree"; then ok "the dependency tree file holds the modules"; else fail "dependency tree file '$tree' is empty or wrong"; fi

LAST_OPTS=$(MAVEN_OPTS=-DskipTests JAVA_TOOL_OPTIONS=-Dx MVN_MODE=ok FACTORY_BASE_REF=main plugins/autopilot/scripts/run-tests.sh 0-1 1-10)
keep "$LAST_OPTS"
if jq -e '.status == "pass"' <<<"$LAST_OPTS" >/dev/null; then ok "MAVEN_OPTS and JAVA_TOOL_OPTIONS do not reach Maven (factory_mvn, #0-181)"
else fail "the environment reached Maven: $LAST_OPTS"; fi
# --clean (backlog #0-415): the profile's build starts with clean; without it, it does not.
: > "$WORK/mvn-calls"
LAST=$(MVN_CALLS=$WORK/mvn-calls MVN_MODE=ok FACTORY_BASE_REF=main plugins/autopilot/scripts/run-tests.sh --clean 0-1 1-12); keep "$LAST"
all_mods=$(jq -r '.modules | join(",")' .factory/autopilot.json)
if jq -e '.status == "pass"' <<<"$LAST" >/dev/null && grep -q " clean verify -pl $all_mods " "$WORK/mvn-calls"; then
    ok "--clean: Maven runs clean verify over every configured module, not only the branch's"
else fail "--clean: expected a pass with clean verify -pl $all_mods, got $LAST and calls: $(cat "$WORK/mvn-calls")"; fi
: > "$WORK/mvn-calls"
LAST=$(MVN_CALLS=$WORK/mvn-calls MVN_MODE=ok FACTORY_BASE_REF=main plugins/autopilot/scripts/run-tests.sh 0-1 1-13); keep "$LAST"
if jq -e '.status == "pass"' <<<"$LAST" >/dev/null && grep -q ' verify ' "$WORK/mvn-calls" && ! grep -q ' clean '  "$WORK/mvn-calls"; then ok "without --clean: verify alone"
else fail "without --clean: expected verify alone, got calls: $(cat "$WORK/mvn-calls")"; fi
expect "--clean before --working-tree" '.status == "pass"' ok --clean --working-tree manual 3
expect "--clean after --working-tree" '.status == "pass"' ok --working-tree --clean manual 4
# The profile's build refuses a fifth word other than clean (stop), so a caller's typo never builds without cleaning.
out=$(AUTOPILOT_CONFIG=$(cat .factory/autopilot.json) bash plugins/autopilot/profiles/spring-boot/build.sh notification-service "$WORK/b.log" "$WORK/b.tree" "$WORK/b.marker" clear)
if jq -e '.status == "stop" and (.summary[0] | test("fifth argument may only be clean"))' <<<"$out" >/dev/null; then
    ok "build.sh: a fifth argument other than clean stops"
else fail "build.sh with a fifth argument 'clear': expected stop, got $out"; fi
expect "no Docker: stop for a human, not fixable (the profile's MAVEN_ENV_ERRORS, lib.sh)" '.status == "stop" and .artifact == null' nodocker 0-1 1-11
expect "a green build whose reports hold failures (testFailureIgnore) passes" '.status == "pass"' ignored 0-1 1-9
artifact "the artifact reports the failures from the reports, not the exit code" '.totals == {tests:7, failures:1, errors:1, skipped:1}'

echo "run-tests.sh: what stops the gate"
expect "reports from an earlier build only: stop, never 0 tests" \
    '.status == "stop" and .artifact == null and (.summary[0] | test("no test report from this run for notification-service"))' stale 0-1 1-1
if [ ! -e .ai/runs/0-1/gate-r1-1.json ]; then ok "no artifact file is left after a stop"; else fail "a stopped gate left an artifact"; fi
expect "a report without a <testsuite>: stop" '.status == "stop" and (.summary[0] | test("cannot read the counts"))' nosuite 0-1 1-2
expect "no fresh jacoco.csv for a module with tests: stop" '.status == "stop" and (.summary[0] | test("no jacoco.csv from this run for notification-service"))' nocsv 0-1 1-7
expect "jacoco.csv with other columns: stop" '.status == "stop" and (.summary[0] | test("unexpected columns"))' badcsv 0-1 1-3
expect "dependency:tree failing after a green verify: stop" '.status == "stop" and (.summary[0] | test("dependency:tree failed"))' treefail 0-1 1-4
expect "a round that is not letters, digits and dashes: stop" '.status == "stop" and (.summary[0] | test("invalid round"))' ok 0-1 '../x'
expect "a red build is fixable, with no artifact" '.status == "fixable" and .artifact == null and .exitCode == 1' fail 0-1 1-5
expect "a build that changes a tracked file: stop" '.status == "stop" and (.summary[0] | test("changed the working tree"))' touch 0-1 1-6

echo "run-tests.sh: the clean tree and --working-tree"
branch notification-service/src/main/java/x/A.java
echo "// uncommitted" >> notification-service/src/main/java/x/A.java
expect "a dirty tree without --working-tree: stop" '.status == "stop" and (.summary[0] | test("not clean"))' ok 0-1 2-0
expect "--working-tree tests the dirty tree" '.status == "pass"' ok --working-tree manual 1
artifact "--working-tree records dirty: true" '.dirty == true and .totals.tests == 7'
expect "--working-tree: a build that adds an untracked file: stop" '.status == "stop" and (.summary[0] | test("changed the working tree"))' untracked --working-tree manual 2
rm -f generated.txt
echo "review/aaaaaaaa $(git rev-parse HEAD) $(git rev-parse HEAD)" > .git/autopilot/SEED
expect "--working-tree during a /seed-bugs run: stop" '.status == "stop" and (.summary[0] | test("a /autopilot:seed-bugs run is recorded")) and (.summary[0] | startswith("--working-tree"))' ok --working-tree manual 8
rm -f .git/autopilot/SEED
: > .git/autopilot/LOCK
expect "--working-tree while an autopilot run holds the lock: stop" '.status == "stop" and (.summary[0] | test("/autopilot:review and /autopilot:ship only")) and (.summary[0] | startswith("--working-tree"))' ok --working-tree manual 3
rm -f .git/autopilot/LOCK
echo "// uncommitted" >> oncall-service/src/main/java/x/A.java
expect "--working-tree builds the modules of uncommitted changes too" '.status == "pass" and .modules == "notification-service,oncall-service"' ok --working-tree manual 4
branch README.md
echo "// uncommitted" >> oncall-service/src/main/java/x/A.java
expect "--working-tree: a module changed only in the working tree is built" '.status == "pass" and .modules == "oncall-service"' ok --working-tree manual 5
echo "<project/>" > pom.xml
expect "--working-tree: an uncommitted root POM builds every module" '.modules | startswith("shared,service-parent,")' stale --working-tree manual 6
rm -f pom.xml

echo "run-tests.sh: nothing to build"
branch README.md
expect "no module changed: pass with an artifact" '.status == "pass" and .artifact != null' ok 0-1 3-0
artifact "the artifact says nothing was built" '.modules == "" and .built == [] and .totals.tests == 0 and (.note | test("nothing to build"))'

echo "run-tests.sh: the secret scan of the branch's commits (backlog #0-156)"
branch notification-service/src/main/java/x/A.java
export SCAN_ARGS="$WORK/scan-args"
expect "a clean scan and a green build pass" '.status == "pass" and .artifact != null' ok 0-1 6-0
if [ "$(cat "$SCAN_ARGS")" = "main HEAD" ]; then ok "the scan reads <base>..HEAD"; else fail "the scan read '$(cat "$SCAN_ARGS")', not 'main HEAD'"; fi
unset SCAN_ARGS
export SCAN_MODE=found
expect "a finding: stop for the owner (a commit's message, or a file the pre-commit hook did not scan), no artifact" \
    '.status == "stop" and .artifact == null and (.summary[0] | test("in a commit.s message or in a file the pre-commit hook did not scan"))' ok 0-1 6-1
if [ ! -e .ai/runs/0-1/gate-r6-1.json ]; then ok "a finding leaves no artifact file"; else fail "a finding left an artifact"; fi
expect "the stop names the scan's error lines, not its warnings" \
    '(.summary[0] | test("::error file=a.txt,line=3::generic-api-key in commit 0123456789ab")) and (.summary[0] | test("::warning") | not)' ok 0-1 6-2
expect "a finding stops before the build: no red build is reported as fixable" '.status == "stop"' fail 0-1 6-4
export SCAN_MODE=silent
expect "a scan that finds something and says nothing: stop, said so" '.status == "stop" and (.summary[0] | test("no line of its own"))' ok 0-1 6-6
export SCAN_MODE=broken
expect "a scan that cannot run: stop, never a pass" '.status == "stop" and (.summary[0] | test("the secret scan could not run \\(exit 2\\): ::error::no betterleaks"))' ok 0-1 6-7
expect "--working-tree: a scan that cannot run is a line of the summary" \
    '.status == "pass" and any(.summary[]; test("the secret scan did not run \\(exit 2\\)"))' ok --working-tree manual 9
# /autopilot:ship's order (backlog #0-397): the commit, then --working-tree on the clean tree, then the push.
export SCAN_MODE=found
expect "--working-tree on a clean tree: a secret in a commit of the branch stops" \
    '.status == "stop" and .artifact == null and (.summary[0] | test("generic-api-key"))' ok --working-tree ship 1
branch README.md
export SCAN_MODE=found
expect "nothing to build, but a finding: stop" '.status == "stop" and .artifact == null and (.summary[0] | test("generic-api-key"))' ok 0-1 6-8
export SCAN_MODE=broken
expect "nothing to build, a scan that cannot run: stop" '.status == "stop"' ok 0-1 6-9
unset SCAN_MODE

echo "run-tests.sh: the configured profile builds (backlog #0-345)"
branch notification-service/src/main/java/x/A.java
cp -R plugins/autopilot/profiles/spring-boot "$WORK/spring-boot.saved"
printf '#!/usr/bin/env bash\necho not json\n' > plugins/autopilot/profiles/spring-boot/build.sh
git -c user.email=t@t -c user.name=t commit -qam "a build that answers nothing" 
expect "a profile build with no answer of its own: stop" '.status == "stop" and (.summary[0] | test("the profile.s build gave no answer"))' ok 0-1 4-0
git reset -q --hard HEAD~1
printf '#!/usr/bin/env bash\necho '"'"'{"status":"pass","exitCode":1,"summary":[],"tests":{},"coverage":{}}'"'"'\n' > plugins/autopilot/profiles/spring-boot/build.sh
git -c user.email=t@t -c user.name=t commit -qam "a build that passes a red exit"
expect "a profile build that says pass with a non-zero exit: stop" '.status == "stop" and (.summary[0] | test("the profile.s build gave no answer"))' ok 0-1 4-1
git reset -q --hard HEAD~1
mkdir -p billing-service/src && echo '<project/>' > billing-service/pom.xml && echo 'class B {}' > billing-service/src/B.java
expect "--working-tree: a module the configuration does not name stops" '.status == "stop" and (.summary[0] | test("does not name would not be built: billing-service"))' ok --working-tree manual 7
rm -rf billing-service
git checkout -q main
jq '.profile = "quarkus"' .factory/autopilot.json > "$WORK/cfg" && mv "$WORK/cfg" .factory/autopilot.json
git -c user.email=t@t -c user.name=t commit -qam "a profile the plugin does not hold"
branch notification-service/src/main/java/x/A.java
expect "a profile the plugin does not hold, on the base: stop" '.status == "stop" and (.summary[0] | test("no profile quarkus"))' ok 0-1 5-0
git checkout -q main && git reset -q --hard HEAD~1
rm -rf "$WORK/spring-boot.saved"

echo "check-gate-answers.mjs: a refusal is told from a check that did not happen (#0-280)"
CHECKER="$SRC/plugins/autopilot/tests/check-gate-answers.mjs"
# fake_factory <dir> <body of checkGateAnswer(v)>: a checkout with an adapter.mjs of its own
fake_factory() {
    mkdir -p "$1/dispatcher/src"
    printf 'export class AdapterError extends Error {}\nexport function checkGateAnswer(v) { %s }\n' "$2" > "$1/dispatcher/src/adapter.mjs"
}
# shellcheck disable=SC2016 # ${x} is a JavaScript template in the fake checker's text, not the shell's
CLOSED='const k = ["status","exitCode","modules","log","head","artifact","summary"]; for (const x of Object.keys(v)) if (!k.includes(x)) throw new AdapterError(`/${x}: unknown field`); for (const x of k) if (!(x in v)) throw new AdapterError(`/${x}: missing`); return v;'
fake_factory "$WORK/fake-closed" "$CLOSED"
fake_factory "$WORK/fake-open" 'return v;'
fake_factory "$WORK/fake-throws" 'throw new TypeError("boom");'
# refuses the canary with an error of its own, not the module's AdapterError: no refusal, so no check
fake_factory "$WORK/fake-wrong-refusal" 'if ("notAGateField" in v) throw new TypeError("not mine"); return v;'
# refuses the canary for a reason of its own (its summary) but takes any field otherwise: a contract that does not close
# its fields, which the canary alone would not show
fake_factory "$WORK/fake-lax" 'if (v.summary && v.summary[0] === "canary") throw new AdapterError("/summary: x"); return v;'
# a real checker that breaks on one answer: that answer is a check not made, never a refusal
fake_factory "$WORK/fake-crash" "if (v.summary && v.summary[0] === 'crash') throw new TypeError('boom'); $CLOSED"
mkdir -p "$WORK/fake-none/dispatcher/src"; printf 'export const x = 1\n' > "$WORK/fake-none/dispatcher/src/adapter.mjs"
printf '%s' '{"status":"stop","exitCode":-1,"modules":"","log":"","head":"","artifact":null,"summary":["x"]}' > "$WORK/good.json"
jq -c '. + {durationMs: 1}' "$WORK/good.json" > "$WORK/extra.json"
jq -c 'del(.log)' "$WORK/good.json" > "$WORK/missing.json"
jq -c '.summary = ["crash"]' "$WORK/good.json" > "$WORK/crash.json"
printf 'not json' > "$WORK/text.json"
# exit_of <expected> <name> <args...>: the checker's exit code for these arguments
exit_of() {
    local want=$1 name=$2; shift 2
    node "$CHECKER" "$@" >/dev/null 2>&1; local code=$?
    if [ "$code" = "$want" ]; then ok "$name (exit $want)"; else fail "$name: exit $code, not $want"; fi
}
exit_of 0 "an answer the contract takes" "$WORK/fake-closed" "$WORK/good.json"
exit_of 1 "an answer with a field the contract does not have" "$WORK/fake-closed" "$WORK/good.json" "$WORK/extra.json"
exit_of 1 "an answer missing a field" "$WORK/fake-closed" "$WORK/missing.json"
exit_of 3 "a checker that takes the canary checks nothing" "$WORK/fake-open" "$WORK/good.json"
exit_of 3 "a checker that throws another error is a check not made" "$WORK/fake-throws" "$WORK/good.json"
exit_of 3 "a canary refused with another error than AdapterError is no refusal" "$WORK/fake-wrong-refusal" "$WORK/good.json"
exit_of 3 "an answer the checker breaks on is a check not made, not a refusal" "$WORK/fake-crash" "$WORK/good.json" "$WORK/crash.json"
exit_of 3 "a contract that takes a taken answer with one field more closes no field" "$WORK/fake-lax" "$WORK/good.json"
exit_of 3 "a checkout whose adapter.mjs exports no checkGateAnswer" "$WORK/fake-none" "$WORK/good.json"
exit_of 3 "no checkout at that path" "$WORK/none" "$WORK/good.json"
exit_of 3 "an answer that is not JSON" "$WORK/fake-closed" "$WORK/text.json"
exit_of 3 "an answer file that does not exist" "$WORK/fake-closed" "$WORK/none.json"
exit_of 2 "no answer named" "$WORK/fake-closed"
why=$(node "$CHECKER" "$WORK/fake-closed" "$WORK/extra.json" 2>&1)
if printf '%s' "$why" | grep -q 'extra.json breaks factory.s contract: /durationMs: unknown field'; then
    ok "a refusal names the answer and factory's reason"
else fail "a refusal does not name its answer and reason: $why"; fi

echo "run-tests.sh: every answer against factory's gate contract (#0-280)"
if [ -z "${FACTORY_CHECKOUT:-}" ]; then
    echo "  skipped: FACTORY_CHECKOUT is unset (CI sets it)"
else
    if out=$(node "$CHECKER" "$FACTORY_CHECKOUT" "$ANSWERS"/*.json); then ok "all $answered answers of the cases keep factory's contract"
    else fail "an answer of run-tests.sh breaks factory's gate contract: $out"; fi
    # AC1 end to end: run-tests.sh itself given one more field in stop(), its answer read from a real run of that
    # path (the copy is untracked, so the tree is not clean and the gate stops through stop()), is refused.
    branch notification-service/src/main/java/x/A.java
    # shellcheck disable=SC2016 # $r is jq's variable, in the text of the copied script, not the shell's
    sed 's/summary:\[\$r\]}/summary:[$r], durationMs:0}/' plugins/autopilot/scripts/run-tests.sh > plugins/autopilot/scripts/run-tests-plus.sh
    chmod +x plugins/autopilot/scripts/run-tests-plus.sh
    if [ "$(grep -c 'durationMs:0' plugins/autopilot/scripts/run-tests-plus.sh)" != 1 ]; then fail "stop() of run-tests.sh was not found to change"
    else
        printf '%s' "$(MVN_MODE=ok FACTORY_BASE_REF=main plugins/autopilot/scripts/run-tests-plus.sh 0-1 9-0)" > "$WORK/plus.json"
        if ! jq -e '.status == "stop" and .durationMs == 0' "$WORK/plus.json" >/dev/null; then
            fail "the changed run-tests.sh did not answer through stop(): $(head -c 300 "$WORK/plus.json")"
        else
            node "$CHECKER" "$FACTORY_CHECKOUT" "$WORK/plus.json" >/dev/null; code=$?
            if [ "$code" = 1 ]; then ok "a field added to run-tests.sh's answer fails factory's contract (AC1)"
            else fail "a field added to run-tests.sh's stop answer gave $code, not 1 (refused)"; fi
        fi
    fi
    rm -f plugins/autopilot/scripts/run-tests-plus.sh
    # ... and given one field fewer in stop() (no `log`), is refused too.
    branch notification-service/src/main/java/x/A.java
    # shellcheck disable=SC2016 # $log, $h and $r are jq's variables, in the text of the copied script, not the shell's
    sed 's/ log:\$log, head:\$h, artifact:null, summary:\[\$r\]}/ head:$h, artifact:null, summary:[$r]}/' plugins/autopilot/scripts/run-tests.sh \
        > plugins/autopilot/scripts/run-tests-minus.sh
    chmod +x plugins/autopilot/scripts/run-tests-minus.sh
    # shellcheck disable=SC2016 # the same jq text, matched as written
    if [ "$(grep -c 'head:$h, artifact:null, summary:\[$r\]}' plugins/autopilot/scripts/run-tests-minus.sh)" != 1 ] \
        || grep -q 'log:$log, head:$h, artifact:null, summary:\[$r\]}' plugins/autopilot/scripts/run-tests-minus.sh; then
        fail "stop() of run-tests.sh was not found to lose its log"
    else
        printf '%s' "$(MVN_MODE=ok FACTORY_BASE_REF=main plugins/autopilot/scripts/run-tests-minus.sh 0-1 9-1)" > "$WORK/minus.json"
        if ! jq -e '.status == "stop" and (has("log") | not)' "$WORK/minus.json" >/dev/null; then
            fail "the changed run-tests.sh did not answer through stop() without log: $(head -c 300 "$WORK/minus.json")"
        else
            node "$CHECKER" "$FACTORY_CHECKOUT" "$WORK/minus.json" >/dev/null; code=$?
            if [ "$code" = 1 ]; then ok "a field removed from run-tests.sh's answer fails factory's contract (AC1)"
            else fail "a field removed from run-tests.sh's stop answer gave $code, not 1 (refused)"; fi
        fi
    fi
    rm -f plugins/autopilot/scripts/run-tests-minus.sh
fi

if [ "$failures" -gt 0 ]; then echo "$failures case(s) failed"; exit 1; fi
echo "All run-tests.sh cases passed"
