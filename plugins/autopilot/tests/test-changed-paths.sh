#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/changed-paths.sh — the path gate of the autopilot, the areas a diff reaches
# (compared with Touches and the architect's plan) and the rule files it calls for (the implementer's
# self-check). Each case starts a branch from main in a temporary repository, commits files, and checks
# the JSON. Run: plugins/autopilot/tests/test-changed-paths.sh   (profitbuild/factory's CI runs it through run.sh)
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
# A wrong path would read as "flagged" in every case that expects it.
[ -z "${GUARDS_CHECK:-}" ] || [ -f "$GUARDS_CHECK" ] || { echo "::error::GUARDS_CHECK names no file: $GUARDS_CHECK"; exit 1; }

mkdir -p "$WORK/repo/plugins/autopilot/scripts" "$WORK/repo/.ai/rules"
cp "$SRC/plugins/autopilot/scripts/_common.sh" "$SRC/plugins/autopilot/scripts/_protected.sh" "$SRC/plugins/autopilot/scripts/_config.sh" \
   "$SRC/plugins/autopilot/scripts/changed-paths.sh" "$WORK/repo/plugins/autopilot/scripts/"
# The product's configuration and its profile (backlog #0-345): the scripts read them from the base commit.
mkdir -p "$WORK/repo/plugins/autopilot/profiles" "$WORK/repo/.factory"
cp -R "$SRC/plugins/autopilot/profiles/spring-boot" "$WORK/repo/plugins/autopilot/profiles/"
cp "$SRC/.factory/autopilot.json" "$WORK/repo/.factory/"
cp "$SRC/.ai/rules/protected-paths.md" "$WORK/repo/.ai/rules/"
cd "$WORK/repo" || exit 1
git init -q -b main
printf '.ai/runs/\n' > .gitignore
mkdir -p notification-service/src/main/java/n notification-service/src/main/resources/db/migration
echo 'class A {}' > notification-service/src/main/java/n/A.java
echo 'create table a();' > notification-service/src/main/resources/db/migration/V1__a.sql
echo '# readme' > README.md
git add -A && git -c user.email=t@t -c user.name=t commit -q -m base

# case <name> <jq expression> -- <path=content> ...   (a branch from main with those files committed)
case_() {
    local name=$1 expr=$2; shift 3
    git checkout -q -B feat/0-1-t main
    for spec in "$@"; do
        local path=${spec%%=*} content=${spec#*=}
        mkdir -p "$(dirname "$path")"; printf '%s\n' "$content" > "$path"
    done
    git add -A && git -c user.email=t@t -c user.name=t commit -q -m t
    local out; out=$(plugins/autopilot/scripts/changed-paths.sh main)
    # `input` under -n: `jq -e` alone exits 0 on an empty answer (incident-platform backlog #0-408).
    if printf '%s' "$out" | jq -n -e "input | ($expr)" >/dev/null 2>&1; then echo "  ok: $name"
    else echo "::error::$name: '$expr' is false for: $(printf '%s' "$out" | jq -c '{areas, ruleFiles, needsHuman, protectedTouched}')"; failures=$((failures+1)); fi
}
core='["architecture","general","security"]'

echo "changed-paths: areas and rule files"
case_ "plain Java change"          ".areas == [\"notification-service\"] and (.ruleFiles | sort) == $core" -- \
      'notification-service/src/main/java/n/A.java=class A { int x; }'
case_ "Kafka listener → performance" '.ruleFiles | index("performance")' -- \
      'notification-service/src/main/java/n/B.java=class B { @KafkaListener(topics = "t") void on() {} }'
case_ "repository → performance"   '.ruleFiles | index("performance")' -- \
      'notification-service/src/main/java/n/R.java=interface R extends JpaRepository<A, Long> {}'
case_ "new migration → migration"  '(.ruleFiles | index("migration")) and (.dimensions | index("migration")) and (.needsHuman | not)' -- \
      'notification-service/src/main/resources/db/migration/V2__b.sql=create table b();'
case_ "entity → migration"         '.ruleFiles | index("migration")' -- \
      'notification-service/src/main/java/n/E.java=@Entity class E { @Version Long v; }'
case_ "k8s manifest → k8s"         '(.ruleFiles | index("k8s")) and .areas == ["k8s"]' -- \
      'k8s/base/a.yaml=kind: Deployment'
case_ ".dockerignore → k8s, root"  '(.ruleFiles | index("k8s")) and .areas == ["root"]' -- \
      '.dockerignore=*'
case_ "a nested .dockerignore → no k8s" '(.ruleFiles | index("k8s")) | not' -- \
      'docs/.dockerignore=*'
case_ "Dockerfile.dockerignore → k8s" '.ruleFiles | index("k8s")' -- \
      'auth-service/Dockerfile.dockerignore=*'
case_ "README → docs, root"        '(.ruleFiles | index("docs")) and .areas == ["root"]' -- \
      'README.md=# readme, changed'
big=$(printf 'class K { @KafkaListener(topics = "t") void on() {}\n'; seq 1 40000 | sed 's/.*/  \/\/ filler line &/'; printf '}')
case_ "Kafka listener in a very large diff → performance" '.ruleFiles | index("performance")' -- \
      "notification-service/src/main/java/n/K.java=$big"
case_ "endpoint → docs"            '.ruleFiles | index("docs")' -- \
      'notification-service/src/main/java/n/C.java=@RestController class C { @GetMapping("/x") String x() { return ""; } }'
case_ "process files only"         ".areas == [] and (.ruleFiles | sort) == $core" -- \
      '.ai/work/0-1/progress.md=- [picker] picked' 'BACKLOG.md=# Backlog' '.ai/decisions/0099-x.md=# ADR'
case_ ".ai/context is root"        '.areas == ["root"]' -- \
      '.ai/context/security.md=# security'
case_ "docs/ and docker/"          '.areas == ["docker","docs"]' -- \
      'docs/x.md=x' 'docker/compose.yml=services: {}'

# Incident-platform backlog #0-384: a change to what is stored calls the migration reviewer, whatever its lines say.
echo "changed-paths: what is stored calls the migration reviewer"
J=notification-service/src/main/java/n
git checkout -q main
cat > "$J/Stored.java" <<'EOJ'
package n;

@Entity
@Table(name = "stored")
public class Stored {

    @Id
    private UUID id;

    @Column(name = "owner")
    private String owner;

    @Column(
        name = "note",
        nullable = false
    )
    private String note;

    void touch() { }

    public enum Type {
        FIRST
    }
}
EOJ
printf 'package n;\n\npublic enum Level {\n    LOW,\n    HIGH\n}\n' > "$J/Level.java"
printf 'package n;\n\n@jakarta.persistence.Converter(autoApply = true)\nclass Conv {\n    int a;\n}\n' > "$J/Conv.java"
printf 'package n;\n\n@Embeddable\nclass Key {\n    int a;\n}\n' > "$J/Key.java"
printf 'package n;\n\n@MappedSuperclass\nclass Base {\n    int a;\n}\n' > "$J/Base.java"
printf 'package n;\n\n/**\n * Reads an @Entity and the enum Level of it.\n */\n// @Entity, or enum Level\n@EntityScan("n")\nclass Plain {\n    int enumerated;\n}\n' > "$J/Plain.java"
git add -A && git -c user.email=t@t -c user.name=t commit -qm stored
# stored_case <name> <file> <true | false: is the reviewer called> <sed expression, or "delete">
stored_case() {
    local name=$1 file=$2 want=$3 edit=$4 out got
    git checkout -q -B feat/0-1-t main
    if [ "$edit" = delete ]; then git rm -q "$file"
    else sed "$edit" "$file" > "$WORK/edited" && cp "$WORK/edited" "$file"; fi
    # An edit that matches nothing would read as "not called".
    if git diff --quiet HEAD; then echo "::error::$name: the case changes nothing"; failures=$((failures+1)); return; fi
    git -c user.email=t@t -c user.name=t commit -qam t
    out=$(plugins/autopilot/scripts/changed-paths.sh main)
    got=$(jq -n -r --arg f "$file" 'input | if (.dimensions | type) != "array" then "no answer"
        else [(.dimensions | index("migration") != null), (.ruleFiles | index("migration") != null), (.details.entities == [$f])] | unique | join(",") end' <<<"$out")
    if [ "$got" = "$want" ]; then echo "  ok: $name"; else echo "::error::$name: called=$got, expected $want"; failures=$((failures+1)); fi
}
stored_case "a field's type, its annotation unchanged"   "$J/Stored.java" true 's/private String owner/private UUID owner/'
stored_case "a field's name, its annotation unchanged"   "$J/Stored.java" true 's/private UUID id;/private UUID key;/'
stored_case "nullable inside a multi-line @Column"       "$J/Stored.java" true 's/nullable = false/nullable = true/'
stored_case "a mapped field removed"                     "$J/Stored.java" true '/"owner"/d;/String owner/d'
stored_case "a relation added"                           "$J/Stored.java" true 's/^    void touch.*/    @ManyToOne Stored parent;/'
stored_case "a value added to an entity's own enum"      "$J/Stored.java" true 's/^        FIRST/        FIRST, SECOND/'
stored_case "an entity that becomes a plain class"       "$J/Stored.java" true '/^@Entity/d;/^@Table/d;/enum Type/,/^    }/d'
stored_case "an entity deleted"                          "$J/Stored.java" true delete
stored_case "a value added to an enum of its own file"   "$J/Level.java"  true 's/HIGH/HIGH, TOP/'
stored_case "a converter, its annotation qualified"      "$J/Conv.java"   true 's/int a/int b/'
stored_case "an embeddable"                              "$J/Key.java"    true 's/int a/int b/'
stored_case "a mapped superclass"                        "$J/Base.java"   true 's/int a/int b/'
stored_case "a plain class, the words only in its comments" "$J/Plain.java" false 's/int enumerated/long enumerated/'
case_ "an entity in the tests only → no migration" '.dimensions == [] and .details.entities == []' -- \
      'notification-service/src/test/java/n/T.java=@Entity class T { }'

echo "changed-paths: gate"
case_ "queue is human-owned"       '.needsHuman and (.protectedTouched | index(".ai/plan/queue.md"))' -- \
      '.ai/plan/queue.md=x'
case_ "workflow file is ci and human-owned" '.needsHuman and .areas == ["ci"]' -- \
      '.github/workflows/x.yml=on: push'
git checkout -q -B feat/0-1-t main
echo 'create table a(x int);' > notification-service/src/main/resources/db/migration/V1__a.sql
git -c user.email=t@t -c user.name=t commit -qam edit
out=$(plugins/autopilot/scripts/changed-paths.sh main)
if printf '%s' "$out" | jq -e '.needsHuman and (.details.editedAppliedMigrations | length == 1) and (.humanReasons | any(startswith("applied migrations edited: notification-service/")))' >/dev/null; then echo "  ok: edited applied migration"
else echo "::error::edited applied migration not flagged"; failures=$((failures+1)); fi

# The coverage check: main gets a POM with a JaCoCo rule, each case changes it on a branch.
git checkout -q main
jacoco_pom() { printf '<project><properties>\n<jacoco.version>%s</jacoco.version>\n</properties><build><plugins><plugin>\n<executions><execution><phase>%s</phase><goals>\n<goal>check</goal>\n</goals><configuration><rules><rule><limits><limit>\n<counter>LINE</counter>\n<value>COVEREDRATIO</value>\n<minimum>%s</minimum>\n</limit></limits></rule></rules></configuration></execution></executions></plugin></plugins></build></project>\n' "$1" "$2" "$3"; }
jacoco_pom 0.8.12 verify 0.60 > pom.xml
git add pom.xml && git -c user.email=t@t -c user.name=t commit -qm pom
coverage_case() {
    local name=$1 want=$2 content=$3
    git checkout -q -B feat/0-1-t main
    printf '%s' "$content" > pom.xml
    git -c user.email=t@t -c user.name=t commit -qam t
    local got; got=$(plugins/autopilot/scripts/changed-paths.sh main | jq -r '.needsHuman')
    if [ "$got" = "$want" ]; then echo "  ok: $name"; else echo "::error::$name: needsHuman=$got, expected $want"; failures=$((failures+1)); fi
    # A product whose CI holds the same rule in a script of its own (incident-platform's check-factory-guards.sh, rule 6)
    # names it in GUARDS_CHECK: the pattern is then written twice, and only this keeps the two equal.
    [ -n "${GUARDS_CHECK:-}" ] || return 0
    local ci=false
    bash "$GUARDS_CHECK" main HEAD >/dev/null 2>&1 || ci=true
    if [ "$ci" = "$want" ]; then echo "  ok: $name (factory guards agree)"; else echo "::error::$name: check-factory-guards flagged=$ci, expected $want"; failures=$((failures+1)); fi
}
coverage_case "coverage minimum lowered" true  "$(jacoco_pom 0.8.12 verify 0.10)"
coverage_case "coverage check moved to another phase" true "$(jacoco_pom 0.8.12 deploy 0.60)"
coverage_case "coverage check goal removed" true "$(jacoco_pom 0.8.12 verify 0.60 | grep -v '<goal>check')"
coverage_case "coverage narrowed by an include" true "$(jacoco_pom 0.8.12 verify 0.60 | sed 's#</configuration>#\n<includes>\n<include>**/Easy*</include>\n</includes>\n</configuration>#')"
coverage_case "inherited rule wiped by combine.self" true "$(jacoco_pom 0.8.12 verify 0.60 | sed 's#</configuration>#\n<rules combine.self="override"/>\n</configuration>#')"
coverage_case "jacoco version bump only" false "$(jacoco_pom 0.8.13 verify 0.60)"

echo "changed-paths: the modules the test gate builds (the spring-boot profile's modules_of / needs_all_modules)"
case_ "a service change builds that module only" '.modules == ["notification-service"] and .allModules == false' -- \
      'notification-service/src/main/java/n/B.java=class B {}'
case_ "a change to shared builds every module" '(.modules | index("shared")) and .allModules == true' -- 'shared/src/main/java/s/S.java=class S {}'
case_ "a change to service-parent builds every module" '.allModules == true' -- 'service-parent/pom.xml=<project/>'
case_ "a change to the root POM builds every module" '.modules == [] and .allModules == true' -- 'pom.xml=<project/>'
case_ "a nested pom.xml is not the root POM" '.allModules == false' -- 'docs/pom.xml=<project/>'

echo "changed-paths: the profile's answer, by neutral names (backlog #0-345)"
case_ "a Kubernetes manifest calls the k8s dimension" '(.dimensions == ["k8s"]) and (.ruleFiles | index("k8s")) and (.needsHuman | not)' -- \
      'k8s/base/a.yaml=kind: ConfigMap'
case_ "a Maven module the configuration does not name is the owner's" \
      '.needsHuman and (.humanReasons | index("a Maven module the configuration does not name: billing-service")) and .modules == []' -- \
      'billing-service/pom.xml=<project/>' 'billing-service/src/main/java/b/B.java=class B {}'
case_ "the factory's plugin is the ci area (#0-346)" '.areas == ["ci"]' -- 'plugins/autopilot/scripts/x.sh=echo'
case_ "an area is a configured module, not a directory named like one" '.areas == ["root"] and .modules == []' -- \
      'reports-service/notes.txt=x'
case_ "an @Disabled added is the profile's reason" \
      '.needsHuman and (.humanReasons | index("1 @Disabled added")) and (.details.disabledTestsAdded == 1)' -- \
      'notification-service/src/test/java/n/ATest.java=@Disabled class ATest {}'
# A git that fails in the profile's reasons is an error, not "no reason" (review round 3): a merge base that is no commit.
out=$(echo 'a.java' | AUTOPILOT_CONFIG="$(cat .factory/autopilot.json)" bash plugins/autopilot/profiles/spring-boot/paths.sh diff main 0000000000000000000000000000000000000000)
if printf '%s' "$out" | jq -e '.error | test("cannot list the deleted files")' >/dev/null 2>&1; then echo "  ok: a git that fails in the profile is an error, not no reason"
else echo "::error::a failing git in paths.sh: expected an error, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
# A dimension the profile's paths script names that its profile.json does not declare: the answer is refused.
git checkout -q main
jq '.dimensions = ["migration"]' plugins/autopilot/profiles/spring-boot/profile.json > pj.tmp && mv pj.tmp plugins/autopilot/profiles/spring-boot/profile.json
git -c user.email=t@t -c user.name=t commit -qam "k8s undeclared"
git checkout -q -B feat/0-1-t main && mkdir -p k8s && echo 'kind: x' > k8s/a.yaml && git add -A && git -c user.email=t@t -c user.name=t commit -q -m t
out=$(plugins/autopilot/scripts/changed-paths.sh main)
if printf '%s' "$out" | jq -e '.error | test("does not declare: k8s")' >/dev/null 2>&1; then echo "  ok: a dimension profile.json does not declare is refused"
else echo "::error::an undeclared dimension: expected an error, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
git checkout -q main && git -c user.email=t@t -c user.name=t revert --no-edit HEAD >/dev/null
# No configuration, or a profile the plugin does not hold, on the base: fail closed, with the reason.
git checkout -q main
jq '.profile = "quarkus"' .factory/autopilot.json > cfg.tmp && mv cfg.tmp .factory/autopilot.json
git -c user.email=t@t -c user.name=t commit -qam "unknown profile"
git checkout -q -B feat/0-1-t main && echo x > notes.txt && git add notes.txt && git -c user.email=t@t -c user.name=t commit -q -m t
out=$(plugins/autopilot/scripts/changed-paths.sh main)
if printf '%s' "$out" | jq -e '.error | test("no profile quarkus")' >/dev/null 2>&1; then echo "  ok: an unknown profile on the base: fail closed"
else echo "::error::an unknown profile on the base: expected an error, got $out"; failures=$((failures+1)); fi
out=$(plugins/autopilot/scripts/changed-paths.sh --working-tree main)
if printf '%s' "$out" | jq -e '.error | test("no profile quarkus")' >/dev/null 2>&1; then echo "  ok: --working-tree reads the working tree's configuration"
else echo "::error::--working-tree: expected the working tree's (unknown) profile, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
git checkout -q main && git -c user.email=t@t -c user.name=t revert --no-edit HEAD >/dev/null
mkdir -p .git/autopilot && echo "run $(git rev-parse HEAD)" > .git/autopilot/LOCK
out=$(plugins/autopilot/scripts/changed-paths.sh --working-tree main)
if printf '%s' "$out" | jq -e '.error | test("/autopilot:review and /autopilot:ship only")' >/dev/null 2>&1; then echo "  ok: --working-tree is refused while a run holds the lock"
else echo "::error::--working-tree under a lock: expected a refusal, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
rm -f .git/autopilot/LOCK
echo "review/aaaaaaaa $(git rev-parse HEAD) $(git rev-parse HEAD)" > .git/autopilot/SEED
out=$(plugins/autopilot/scripts/changed-paths.sh --working-tree main)
if printf '%s' "$out" | jq -e '.error | test("a /autopilot:seed-bugs run is recorded")' >/dev/null 2>&1; then echo "  ok: --working-tree is refused during a /seed-bugs run"
else echo "::error::--working-tree during a seed run: expected a refusal, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
rm -f .git/autopilot/SEED
git rm -q .factory/autopilot.json && git -c user.email=t@t -c user.name=t commit -qm "no configuration"
git checkout -q -B feat/0-1-t main && echo y > notes2.txt && git add notes2.txt && git -c user.email=t@t -c user.name=t commit -q -m t
out=$(plugins/autopilot/scripts/changed-paths.sh main)
if printf '%s' "$out" | jq -e '.error | test("autopilot.json is missing")' >/dev/null 2>&1; then echo "  ok: no configuration on the base: fail closed"
else echo "::error::no configuration on the base: expected an error, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
git checkout -q main && git -c user.email=t@t -c user.name=t revert --no-edit HEAD >/dev/null

echo "changed-paths: the delta's files that are not a new test (incident-platform backlog #0-415)"
# outside <name> <want: a JSON list, sorted> <spec>...: a branch with a first commit, then a second one, the delta;
# changed-paths.sh asked with the first as the previous commit. A spec is path=content (written in the delta),
# pre:path=content (written in the first commit), rm:path (deleted in the delta), ln:path=target (a symlink added) or
# gl:path (a gitlink, a nested repository's commit, added).
outside() {
    local name=$1 want=$2 since out got spec; shift 2
    git checkout -q -B feat/0-1-t main
    echo first > first.txt
    for spec in "$@"; do case "$spec" in pre:*) spec=${spec#pre:}; mkdir -p "$(dirname "${spec%%=*}")"; printf '%s\n' "${spec#*=}" > "${spec%%=*}" ;; esac; done
    git add -A && git -c user.email=t@t -c user.name=t commit -q -m first
    since=$(git rev-parse HEAD)
    for spec in "$@"; do
        case "$spec" in
            pre:*) ;;
            rm:*) git rm -q "${spec#rm:}" ;;
            ln:*) spec=${spec#ln:}; mkdir -p "$(dirname "${spec%%=*}")"; ln -s "${spec#*=}" "${spec%%=*}" ;;
            gl:*) ;;
            *) mkdir -p "$(dirname "${spec%%=*}")"; printf '%s\n' "${spec#*=}" > "${spec%%=*}" ;;
        esac
    done
    git add -A
    # A gitlink goes in after `git add -A`, which would drop it: it has no directory on disk.
    for spec in "$@"; do case "$spec" in gl:*) git update-index --add --cacheinfo "160000,$since,${spec#gl:}" ;; esac; done
    git -c user.email=t@t -c user.name=t commit -q -m delta
    out=$(plugins/autopilot/scripts/changed-paths.sh main "$since")
    got=$(printf '%s' "$out" | jq -c '.deltaOutsideTests | sort' 2>/dev/null)
    if [ "$got" = "$want" ]; then echo "  ok: $name"
    else echo "::error::$name: deltaOutsideTests $got, expected $want (answer: $(printf '%s' "$out" | head -c 200))"; failures=$((failures+1)); fi
}
T=notification-service/src/test/java/n
outside "new tests only" '[]' "$T/ATest.java=class ATest {}" "src/test/java/r/RootTest.java=class RootTest {}"
outside "a new test and a main file: the main file" '["notification-service/src/main/java/n/B.java"]' \
    "$T/BTest.java=class BTest {}" 'notification-service/src/main/java/n/B.java=class B {}'
outside "an existing test changed" "[\"$T/OldTest.java\"]" "pre:$T/OldTest.java=class OldTest {}" "$T/OldTest.java=class OldTest { int x; }"
outside "an existing test deleted" "[\"$T/GoneTest.java\"]" "pre:$T/GoneTest.java=class GoneTest {}" "rm:$T/GoneTest.java"
# A move is a deletion and an addition (--no-renames): the deletion counts, so a moved test is never "only new tests".
outside "a test moved: its old path counts" "[\"$T/MovedTest.java\"]" \
    "pre:$T/MovedTest.java=class MovedTest { int a; int b; int c; }" "rm:$T/MovedTest.java" "$T/sub/MovedTest.java=class MovedTest { int a; int b; int c; }"
outside "a symlink under testPaths is not a new test (it compiles what it points to)" "[\"$T/LinkTest.java\"]" \
    "$T/RealTest.java=class RealTest {}" "ln:$T/LinkTest.java=../../../../../main/java/n/A.java"
outside "a gitlink under testPaths is not a new test (its files are in no diff)" "[\"$T/nested\"]" \
    "$T/RealTest.java=class RealTest {}" "gl:$T/nested"
outside "a new test resource is not test code" '["notification-service/src/test/resources/junit-platform.properties"]' \
    'notification-service/src/test/resources/junit-platform.properties=junit.jupiter.conditions.deactivate=*'
outside "a test path's name elsewhere is not a test" '["docs/src/test/java-notes.md"]' 'docs/src/test/java-notes.md=x'
# The pattern is anchored at a module's root (review round 1, sec-5a1e): src/test/java under a module's main sources is
# compiled into the production jar.
outside "src/test/java under main sources is production code" '["notification-service/src/main/java/src/test/java/n/Gate.java"]' \
    'notification-service/src/main/java/src/test/java/n/Gate.java=class Gate {}'
out=$(git checkout -q -B feat/0-1-t main && echo z > z.txt && git add z.txt && git -c user.email=t@t -c user.name=t commit -q -m z \
      && plugins/autopilot/scripts/changed-paths.sh main)
if [ "$(printf '%s' "$out" | jq -c '.deltaOutsideTests')" = 'null' ]; then echo "  ok: no previous commit: null, not an empty list"
else echo "::error::no previous commit: deltaOutsideTests $(printf '%s' "$out" | jq -c '.deltaOutsideTests'), expected null"; failures=$((failures+1)); fi
out=$(plugins/autopilot/scripts/changed-paths.sh main "$(printf 'e%.0s' $(seq 40))")
if printf '%s' "$out" | jq -e '.error | test("cannot diff since")' >/dev/null 2>&1; then echo "  ok: a delta git cannot diff is an error, not an empty delta"
else echo "::error::an undiffable delta: expected an error, got $(printf '%s' "$out" | head -c 200)"; failures=$((failures+1)); fi
# An empty delta (since = HEAD) is an empty list in both fields, not one nameless file (review round 3: the delta's
# one diff gave [""] through a here-string of nothing).
out=$(plugins/autopilot/scripts/changed-paths.sh main "$(git rev-parse HEAD)")
if [ "$(printf '%s' "$out" | jq -c '[.delta, .deltaOutsideTests]')" = '[[],[]]' ]; then echo "  ok: an empty delta: [] in both fields"
else echo "::error::an empty delta: got $(printf '%s' "$out" | jq -c '[.delta, .deltaOutsideTests]'), expected [[],[]]"; failures=$((failures+1)); fi
# The plugin's own profile decides, and fails closed without a pattern or with one grep cannot read.
P=plugins/autopilot/profiles/spring-boot/profile.json
for broken in 'del(.testPaths)' '.testPaths = "("'; do
    git checkout -q main && jq "$broken" "$P" > "$P.new" && mv "$P.new" "$P" && git -c user.email=t@t -c user.name=t commit -qam "profile: $broken"
    outside "a profile with $broken: every file of the delta counts as outside" "[\"$T/CTest.java\"]" "$T/CTest.java=class CTest {}"
    git checkout -q main && git -c user.email=t@t -c user.name=t revert --no-edit HEAD >/dev/null
done
git checkout -q -B feat/0-1-t main
jq '.testPaths = "."' "$P" > "$P.new" && mv "$P.new" "$P" && git -c user.email=t@t -c user.name=t commit -qam "branch widens testPaths"
since=$(git rev-parse HEAD)
mkdir -p notification-service/src/main/java/n && echo 'class D {}' > notification-service/src/main/java/n/D.java
git add -A && git -c user.email=t@t -c user.name=t commit -q -m d
# A branch that widens the pattern changed the plugin, a protected path: the path gate stops it before any build, so the
# widened pattern never decides a round (the profile is read beside the scripts, as every profile file is, #0-278).
out=$(plugins/autopilot/scripts/changed-paths.sh main "$since")
if printf '%s' "$out" | jq -e --arg p "$P" '.needsHuman and (.protectedTouched | index($p))' >/dev/null 2>&1; then
    echo "  ok: a branch that changes testPaths needs the owner"
else echo "::error::a branch that changes testPaths: expected needsHuman with $P protected, got $(printf '%s' "$out" | jq -c '{needsHuman, protectedTouched}')"; failures=$((failures+1)); fi
git checkout -q main

echo "changed-paths: a deleted test, anywhere in the test tree (review round 1 of incident-platform #0-415)"
git checkout -q main && mkdir -p src/test/java/r notification-service/src/test/resources \
  && echo 'class RTest {}' > src/test/java/r/RTest.java && echo 'k=v' > notification-service/src/test/resources/t.properties \
  && git add -A && git -c user.email=t@t -c user.name=t commit -qm "tests at the root and a test resource"
git checkout -q -B feat/0-1-t main && git rm -q src/test/java/r/RTest.java notification-service/src/test/resources/t.properties \
  && git -c user.email=t@t -c user.name=t commit -qm "delete them"
out=$(plugins/autopilot/scripts/changed-paths.sh main)
if printf '%s' "$out" | jq -e '.needsHuman and (.humanReasons | any(test("tests deleted: .*src/test/java/r/RTest.java")))
       and (.humanReasons | any(test("notification-service/src/test/resources/t.properties")))' >/dev/null 2>&1; then
    echo "  ok: a root module's test and a test resource, deleted, both need the owner"
else echo "::error::deleted root test or resource not flagged: $(printf '%s' "$out" | jq -c '.humanReasons')"; failures=$((failures+1)); fi
git checkout -q main && git -c user.email=t@t -c user.name=t revert --no-edit HEAD >/dev/null

echo "changed-paths: the protected-path list (.ai/rules/protected-paths.md)"
case_ "audit decisions are human-owned" '.needsHuman and (.protectedTouched | index(".ai/audit/decisions.md"))' -- \
      '.ai/audit/decisions.md=decided'
case_ "the wrapper is build configuration" '.needsHuman and (.buildConfigChanged | index("mvnw"))' -- 'mvnw=#!/bin/sh'
git checkout -q main && git rm -q .ai/rules/protected-paths.md && git -c user.email=t@t -c user.name=t commit -q -m "no list"
git checkout -q -B feat/0-1-t main && echo x > notes.txt && git add notes.txt && git -c user.email=t@t -c user.name=t commit -q -m t
out=$(plugins/autopilot/scripts/changed-paths.sh main)   # exits 1 here; under pipefail a pipe into jq would read as false
if printf '%s' "$out" | jq -e '.error | test("protected-paths.md")' >/dev/null 2>&1; then echo "  ok: no list on the base: fail closed"
else echo "::error::no list on the base: expected an error"; failures=$((failures+1)); fi

if [ "$failures" -gt 0 ]; then echo "$failures changed-paths test(s) failed"; exit 1; fi
echo "All changed-paths tests passed."
