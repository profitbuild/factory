#!/usr/bin/env bash
# ============================================================
# What a change means for the spring-boot profile (backlog #0-345): plugins/autopilot/scripts/changed-paths.sh gives the files
# and the stack-neutral answer, this adds what only a Maven / Spring Boot / Flyway product means. One JSON object:
#   paths.sh modules              the files on stdin (one per line) -> {"modules": [...], "allModules": bool,
#                                 "unknownModules": [...]} (directories with a pom.xml the configuration does not name)
#   paths.sh diff <base> <mb>     the branch's files on stdin, its diff read from <mb>...HEAD ->
#     {"modules", "allModules",
#      "dimensions": the review dimensions beyond the core's (migration, k8s),
#      "ruleFiles":  the rule files beyond the core's three (migration, k8s, performance, docs),
#      "docs":       files that document the product besides the Markdown the core finds (application*.yml),
#      "humanReasons": why the owner must decide (each one a sentence), empty when nothing of this profile's says so,
#      "details": {migrations, editedAppliedMigrations, entities, k8s, pomSupplyChainLines, deletedTests,
#                  disabledTestsAdded, buildConfig}: what the reasons and dimensions rest on, for the record
#                  (entities: the changed main source files that map or declare an enum)}
# Moved from changed-paths.sh (the patterns, their reasons and their history unchanged at the move; the migration
# reviewer's trigger changed since, backlog #0-384), so that the core names no stack; the workflow reads `dimensions` and `humanReasons`, not this profile's field names (ADR-0070).
# ============================================================
set -uo pipefail
. "$(dirname "$0")/lib.sh"

files=$(cat)
json_list() { printf '%s\n' "$1" | sed '/^$/d' | jq -R . | jq -s .; }
modules_json() {
    local all=false
    needs_all_modules "$1" && all=true
    jq -n --argjson m "$(json_list "$(modules_of "$1")")" --argjson a "$all" --argjson u "$(json_list "$(unknown_modules_of "$1")")" \
        '{modules:$m, allModules:$a, unknownModules:$u}'
}

case "${1:-}" in
    modules) modules_json "$files"; exit 0 ;;
    diff) base=${2:?base} mb=${3:?merge base} ;;
    *) echo '{"error":"usage: paths.sh modules | paths.sh diff <base> <merge base>"}'; exit 1 ;;
esac

match() { printf '%s\n' "$files" | grep -E "$1" || true; }
# A git that fails is an error, never "no reason found" (review round 3 of #0-345: the reasons below read git's output,
# and a failed read let a change through with none). The diffs are read once, each checked.
die() { jq -n --arg r "$1" '{error: $r}'; exit 1; }
deleted=$(git diff --no-renames --name-only --diff-filter=D "$mb"...HEAD) || die "cannot list the deleted files of $mb...HEAD"
java_diff=$(git diff "$mb"...HEAD -- '*.java') || die "cannot read the Java diff of $mb...HEAD"
pom_diff=$(git diff --no-renames "$mb"...HEAD -- '*pom.xml') || die "cannot read the POM diff of $mb...HEAD"
# on_base <path> — true when the base holds it; git failing is an error (ls-tree prints the path, nothing, or fails)
on_base() {
    local got
    got=$(git --literal-pathspecs ls-tree --name-only "$base" -- "$1") || die "cannot list $base"
    [ "$got" = "$1" ]
}
reasons=""
reason() { reasons="$reasons$1"$'\n'; }

# Flyway: an applied migration (one on the base) edited or deleted fails validation wherever it ran (rule MIG-02).
migrations=$(match '/src/main/resources/db/migration/.*\.(sql|java)$')
edited_applied=""
for f in $migrations; do
    on_base "$f" || continue
    git diff --quiet "$mb" HEAD -- "$f"; rc=$?
    case $rc in 0) ;; 1) edited_applied="$edited_applied$f"$'\n' ;; *) die "cannot compare $f with $mb" ;; esac
done
# a deleted applied migration
for f in $(grep -E '/src/main/resources/db/migration/' <<<"$deleted" || true); do
    on_base "$f" && edited_applied="$edited_applied$f (deleted)"$'\n'
done
[ -n "$edited_applied" ] && reason "applied migrations edited: $(printf '%s' "$edited_applied" | sed '/^$/d' | paste -sd, - | sed 's/,/, /g')"
# What is stored: a changed main source file that maps (an entity, an embeddable, a mapped superclass, a converter) or
# declares an enum, at the merge base or now, whatever its changed lines say (rule MIG-03). Fixed (backlog #0-384): this
# matched added lines with four annotations, but a field's annotation stands on the line above it, so a changed type or
# name, an attribute of a multi-line @Column, a relation and a removed field called no reviewer. An enum counts wherever
# it stands: its column's CHECK lists its values, the validation at the start does not compare them, and a value
# without a migration failed every INSERT of it at runtime. A line with a `*` or `/` before the word is a comment's.
mapped_re='^([^*/]*[[:space:]])?(@([A-Za-z_]+\.)*(Entity|Embeddable|MappedSuperclass|Converter)|enum[[:space:]]+[A-Za-z_][A-Za-z0-9_]*)([^A-Za-z0-9_]|$)'
mapped=""
for ref in "$mb" HEAD; do
    found=$(git grep --no-color -lE "$mapped_re" "$ref" -- '*.java'); rc=$?
    # 1 is "no such file"; anything above is git failing.
    [ "$rc" -le 1 ] || die "cannot search the Java files of $ref"
    mapped="$mapped$(cut -d: -f2- <<<"$found")"$'\n'
done
entities=$(match '(^|/)src/main/.*\.java$' | grep -Fx -f <(sed '/^$/d' <<<"$mapped") || true)
# .dockerignore decides what reaches every image's build context (since backlog #0-141 an allowlist of
# the service jars), so it is the k8s reviewer's, like the Dockerfiles that read it. So is a
# <service>/Dockerfile.dockerignore: BuildKit uses it instead of the root file for that Dockerfile's build.
k8s=$(match '(^k8s/|(^|/)Dockerfile(\.dockerignore)?$|(^|/)pom\.xml$|^\.dockerignore$)')
pom_supply=$(printf '%s\n' "$pom_diff" | grep -E '^\+.*<(plugin|repository|pluginRepository|dependency)>' | head -5 || true)
[ -n "$pom_supply" ] && reason "POM adds a plugin, repository or dependency"
skip_props=$(printf '%s\n' "$pom_diff" | grep -E '^\+' | grep -vE '^\+\+\+' | grep -E 'skipTests|maven\.test\.skip|testFailureIgnore|<skip>[[:space:]]*true|haltOnFailure|jacoco\.skip|<excludes>|<exclude>' | head -3 || true)
build_config=""
[ -n "$skip_props" ] && build_config="pom.xml: skip/exclude property added"$'\n'
# The coverage check itself: a lowered <minimum>, a removed <rule> or `check` goal, a moved <phase>, an
# <include> that narrows what is counted (as an <exclude> does; the same element in another plugin, e.g.
# Surefire's test includes, narrows what runs and is flagged too). An element with attributes counts too:
# `<rules combine.self="override"/>` in a module POM wipes the inherited rule (review round 3). Added
# or removed lines both count (a deletion weakens it as much as an edit). Not the plugin's version, so a
# dependency bump of jacoco-maven-plugin is not flagged. Same patterns as check-factory-guards.sh, rule 6.
coverage_cfg=$(printf '%s\n' "$pom_diff" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)' \
    | grep -E '<(minimum|maximum|counter|value|element|limits?|rules?|phase|includes?)([[:space:]/>])|<goal>[[:space:]]*check[[:space:]]*</goal>' | head -3 || true)
[ -n "$coverage_cfg" ] && build_config="${build_config}pom.xml: coverage check configuration changed"$'\n'
[ -n "$build_config" ] && reason "build configuration changed: $(printf '%s' "$build_config" | sed '/^$/d' | paste -sd, - | sed 's/,/, /g')"
# The whole test tree, resources included, at the repository's root too: wider than profile.json's testPaths (the test
# code a claim-settling round may add, backlog #0-415) on purpose, since a deleted resource weakens the tests as much
# (review round 1 of #0-415: '/src/test/' missed a root module's src/test/).
deleted_tests=$(grep -E '(^|/)src/test/' <<<"$deleted" || true)
[ -n "$deleted_tests" ] && reason "tests deleted: $(printf '%s' "$deleted_tests" | paste -sd, - | sed 's/,/, /g')"
disabled_added=$(printf '%s\n' "$java_diff" | grep -cE '^\+.*@Disabled' || true)
[ "${disabled_added:-0}" -gt 0 ] && reason "$disabled_added @Disabled added"
# A module the configuration does not name is never built (backlog #0-345): the owner adds it to the configuration.
unknown=$(unknown_modules_of "$files")
[ -n "$unknown" ] && reason "a Maven module the configuration does not name: $(printf '%s' "$unknown" | paste -sd, - | sed 's/,/, /g')"
docs=$(match '/src/main/resources/application[^/]*\.ya?ml$')

dimensions=""
{ [ -n "$migrations" ] || [ -n "$entities" ]; } && dimensions="migration"$'\n'
[ -n "$k8s" ] && dimensions="${dimensions}k8s"$'\n'
# Rule files the diff calls for, beyond the core three. Triggers are deliberately broad: a false trigger
# costs one self-check by the implementer, a missed one costs a review round.
added_java=$(printf '%s\n' "$java_diff" | grep -E '^\+' | grep -vE '^\+\+\+' || true)
rule_files="$dimensions"
# Here-strings, not `printf | grep -q`: under pipefail an early match would SIGPIPE the printf and the
# pipeline would count as false on a large diff.
grep -qE '@(KafkaListener|Scheduled|Query|Modifying|Async|Cacheable)\b|extends (Jpa|Crud|PagingAndSorting|ListCrud)Repository|findAll\(|Executor|KafkaTemplate|RestClient|WebClient|@Transactional' <<<"$added_java" \
    && rule_files="${rule_files}performance"$'\n'
{ [ -n "$docs" ] || grep -qE '@(RestController|Controller|(Get|Post|Put|Patch|Delete|Request)Mapping)\b' <<<"$added_java"; } \
    && rule_files="${rule_files}docs"$'\n'

all=false; needs_all_modules "$files" && all=true
jq -n --argjson modules "$(json_list "$(modules_of "$files")")" --argjson all "$all" \
      --argjson dimensions "$(json_list "$dimensions")" --argjson ruleFiles "$(json_list "$rule_files")" \
      --argjson docs "$(json_list "$docs")" --argjson reasons "$(json_list "$reasons")" \
      --argjson migrations "$(json_list "$migrations")" --argjson editedApplied "$(json_list "$edited_applied")" \
      --argjson entities "$(json_list "$entities")" --argjson k8s "$(json_list "$k8s")" --arg pomSupply "$pom_supply" \
      --argjson deletedTests "$(json_list "$deleted_tests")" --argjson disabledAdded "${disabled_added:-0}" \
      --argjson buildConfig "$(json_list "$build_config")" '
{ modules:$modules, allModules:$all, dimensions:$dimensions, ruleFiles:$ruleFiles, docs:$docs, humanReasons:$reasons,
  details:{ migrations:$migrations, editedAppliedMigrations:$editedApplied, entities:$entities, k8s:$k8s,
            pomSupplyChainLines:$pomSupply, deletedTests:$deletedTests, disabledTestsAdded:$disabledAdded,
            buildConfig:$buildConfig } }'
