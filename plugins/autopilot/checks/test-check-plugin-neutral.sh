#!/usr/bin/env bash
# ============================================================
# Tests check-plugin-neutral.rb (backlog #0-348): the plugin itself first, in the made-up product of tests/_product.sh
# (#0-393), then one temporary directory per case, holding a product's .factory/autopilot.json and a plugin whose agent,
# skill and workflow name nothing of it, which the case then breaks (or extends), and the checker run on it. Every failing case names the message it must give, so a case
# cannot pass on another rule's refusal.
#
# Run: plugins/autopilot/checks/test-check-plugin-neutral.sh   (checks/run.sh runs it in profitbuild/factory's CI)
# ============================================================
# The cases write Markdown and commands as literal text: backticks and `$` in single quotes are meant (backlog #0-348).
# shellcheck disable=SC2016
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../tests/_product.sh
. "$HERE/../tests/_product.sh"
CHECKER=$HERE/check-plugin-neutral.rb
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
n=0
dir=""

# put <file> <line...>: writes the lines into the case's file.
put() {
    local file=$1; shift
    mkdir -p "$(dirname "$dir/$file")"
    printf '%s\n' "$@" > "$dir/$file"
}
# add <file> <line...>: appends the lines to the case's file.
add() {
    local file=$1; shift
    printf '%s\n' "$@" >> "$dir/$file"
}

AGENT=plugins/autopilot/agents/implementer.md
SKILL=plugins/autopilot/skills/review/SKILL.md
FLOW=plugins/autopilot/workflows/run.js
RULE=plugins/autopilot/rules/review/_common.md
README=plugins/autopilot/README.md
MANIFEST=plugins/autopilot/.claude-plugin/plugin.json

# The case's layout: a product with a hyphenated module and a one-word one, and a neutral plugin.
layout() {
    put .factory/autopilot.json '{"profile": "spring-boot", "modules": ["shared", "billing-service"],' \
        '"verifierDomains": ["repo1.maven.org/maven2/", "spring.io/security/"]}'
    put "$AGENT" '---' 'name: implementer' '---' \
        'Run the tests as the product'"'"'s CLAUDE.md "Commands" says (backlog #0-222, ADR-0050, .ai/rules/x.md).' \
        'The shared chain of the product is its own; the verifier fetches repo1.maven.org/maven2/ and spring.io/security/.' \
        'A version exists when the registry lists it under `https://repo1.maven.org/maven2/`.' \
        '<!-- commands:start -->' \
        '- `./mvnw -q test -pl orders-service -am -Dtest=OrderTest`' \
        '- `ls orders-service/target/surefire-reports`' \
        '<!-- commands:end -->'
    put "$SKILL" 'Review the uncommitted changes: data isolation between customers, message throughput.'
    put "$FLOW" "const prompt = 'The test gate passed (the profile build of the affected modules).'"
    put "$README" '# The plugin' 'The profile is `spring-boot` today (incident-platform backlog #0-1).'
    put "$MANIFEST" '{"name": "autopilot", "description": "Guards and scripts (ADR-0070) — a plugin."}'
    put "$RULE" '# Common rules' 'A blocking finding names which customer, which request, which data.'
    # The stack's words are the profile's own (backlog #0-372 AC5): the case's plugin holds the real profile.json.
    mkdir -p "$dir/plugins/autopilot/profiles/spring-boot"
    cp "$HERE/../profiles/spring-boot/profile.json" "$dir/plugins/autopilot/profiles/spring-boot/"
}

# [MSG=<regex>] case_ <expect: pass|fail> <name> <setup command...>
case_() {
    local expect=$1 name=$2; shift 2
    dir="$WORK/case$((n += 1))"
    mkdir -p "$dir"
    layout
    "$@"
    local out rc
    set +e
    # LC_ALL=C: Ruby then reads US-ASCII unless told otherwise, as in a bare container, and the texts hold more.
    out=$(LC_ALL=C LANG=C ruby "$CHECKER" "$dir" 2>&1)
    rc=$?
    set -e
    if { [ "$expect" = pass ] && [ "$rc" -eq 0 ] && grep -qE "name no module, stack or domain" <<<"$out"; } \
       || { [ "$expect" = fail ] && [ "$rc" -eq 1 ] && grep -qE "backlog #0-348" <<<"$out" \
            && grep -qE "$MSG" <<<"$out"; }; then
        echo "  ok: $expect - $name"
    else
        echo "::error::expected $expect - $name (exit $rc): $out"
        failures=$((failures + 1))
    fi
}

as_is() { :; }
module_in_prose() { add "$AGENT" 'Commit as `fix(billing-service): …`.'; }
module_in_commands() {
    put "$AGENT" '<!-- commands:start -->' '- `./mvnw -q verify -pl billing-service -am`' '<!-- commands:end -->'
}
one_word_module_path() { add "$SKILL" 'Maven takes shared/ from the local repository.'; }
one_word_module_ticks() { add "$FLOW" '// the module `shared` changes all services'; }
stack_in_prose() { add "$SKILL" 'The gate is ./mvnw verify of the affected modules.'; }
stack_word_in_prose() { add "$FLOW" '// Flyway refuses an edited migration'; }
stack_after_commands() { add "$AGENT" 'Read the surefire report.'; }
domain_word() { add "$AGENT" 'Resolve the tenant per record.'; }
domain_product_name() { add "$SKILL" 'Accept the marketplace incident-platform.'; }
stack_lower_case() { add "$SKILL" 'the maven build of the modules'; }
stack_new_words() { add "$FLOW" '// read the dependency:tree file'; }
stack_pl_flag() { add "$SKILL" 'Run it with -pl orders-service.'; }
domain_in_commands() {
    put "$AGENT" '<!-- commands:start -->' '- `git grep -n -e tenant -- orders-service`' '<!-- commands:end -->'
}
history_with_a_module() { add "$SKILL" "Backlog #0-133's lost billing-service shows why (ADR-0001)."; }
history_reference() { add "$SKILL" 'Fixed in backlog #0-222 (ADR-0050, .ai/rules/implementation.md).'; }
list_in_a_skill() { add "$SKILL" '<!-- commands:start -->' 'The gate is ./mvnw verify.' '<!-- commands:end -->'; }
second_list() { add "$AGENT" '<!-- commands:start -->' '- `ls orders-service`' '<!-- commands:end -->'; }
unclosed_list() { put "$AGENT" '---' 'name: implementer' '---' '<!-- commands:start -->' '- `./mvnw -q verify -pl orders-service -am`'; }
text_beside_a_marker() { put "$AGENT" '<!-- commands:start --> run ./mvnw' '<!-- commands:end --> then Flyway'; }
module_in_a_rule() { add "$RULE" 'A change to billing-service needs the owner.'; }
domain_in_a_rule() { add "$RULE" 'Data isolation between tenants is owned by security.'; }
stack_in_a_rule() { add "$RULE" 'The reviewers have no Maven.'; }
camel_case_domain() { add "$RULE" 'For example `IncidentSoftDeleteTest` asserts it.'; }
jvm_flag() { add "$RULE" 'Never run a build with -DskipTests.'; }
maven_inside_a_word() { add "$RULE" 'Set MAVEN_OPTS for the gate.'; }
spring_package() { add "$RULE" 'A bean of org.springframework.boot runs it.'; }
entity_annotation() { add "$RULE" 'The entity keeps its @Version field.'; }
archunit_word() { add "$RULE" 'A frozen ArchUnit store needs the owner.'; }
snake_case_domain() { add "$RULE" 'The evidence holds no tenant_id.'; }
tenancy_word() { add "$RULE" 'Keep the multi-tenancy rules.'; }
camel_case_lower() { add "$RULE" 'Read the incidentId from the event.'; }
topic_name() { add "$RULE" 'A consumer of alerts.raw resolves the owner per record.'; }
migration_path() { add "$RULE" 'A file under db/migration needs the owner.'; }
migration_name() { add "$RULE" 'Never edit V12__add_index.sql once merged.'; }
config_file() { add "$RULE" 'A key in application-local.yml stays out of git.'; }
other_profile() { put .factory/autopilot.json '{"profile": "react", "modules": ["web"]}'; }
no_modules() { put .factory/autopilot.json '{"profile": "spring-boot", "modules": []}'; }
no_config() { rm "$dir/.factory/autopilot.json"; }
no_plugin() { rm -r "$dir/plugins"; }

stack_in_a_hook() { put plugins/autopilot/hooks/guard-x.sh '#!/usr/bin/env bash' '# Refuses Maven'"'"'s skip flags.'; }
stack_in_a_script() { put plugins/autopilot/scripts/run-x.sh '#!/usr/bin/env bash' 'echo "run ./mvnw first"'; }
stack_in_test_hooks() { put plugins/autopilot/hooks/test-hooks.sh '#!/usr/bin/env bash' "expect 0 \"verify\" \"\$G\" -- ./mvnw -B verify"; }
stack_after_a_host() { add "$AGENT" 'See `https://repo1.maven.org/maven2/x/y/maven-metadata.xml`.'; }
backlog_done_name() { put plugins/autopilot/scripts/x.sh '#!/usr/bin/env bash' "grep -E '^BACKLOG(-DONE)?\\.md\$' f"; }
bad_stack_pattern() { jq '.stackWords += ["(unclosed"]' "$dir/plugins/autopilot/profiles/spring-boot/profile.json" > "$dir/p.json" && mv "$dir/p.json" "$dir/plugins/autopilot/profiles/spring-boot/profile.json"; }
hidden_hook_file() { put plugins/autopilot/hooks/.lib/env.sh 'X="./mvnw"'; }
capital_flag() { put plugins/autopilot/scripts/x.sh '#!/usr/bin/env bash' 'echo "-DSkipTests is the build'"'"'s"'; }
broken_profile() { printf '{"stackWords": ["a",]}' > "$dir/plugins/autopilot/profiles/spring-boot/profile.json"; }
profile_without_words() { jq 'del(.stackWords)' "$dir/plugins/autopilot/profiles/spring-boot/profile.json" > "$dir/p.json" && mv "$dir/p.json" "$dir/plugins/autopilot/profiles/spring-boot/profile.json"; }

echo "check-plugin-neutral.rb"
# The plugin as it is: what the cases below are for. On the product whose modules and domain it once named.
make_product "$WORK/product"
if out=$(LC_ALL=C LANG=C ruby "$CHECKER" "$WORK/product" 2>&1); then echo "  ok: the plugin names no product ($out)"
else echo "::error::the plugin names a product:"; printf '%s\n' "$out"; failures=$((failures + 1)); fi

case_ pass "a neutral plugin: history, a one-word module as a word, the verifier's hosts, the stack in a command list" as_is
MSG='module "billing-service"' case_ fail "a module named in an agent's prose" module_in_prose
MSG='module "billing-service"' case_ fail "a module named inside a command list (made-up ones only)" module_in_commands
MSG='module "shared/"' case_ fail "a one-word module as a path" one_word_module_path
MSG='module "`shared`"' case_ fail "a one-word module in backticks" one_word_module_ticks
MSG='stack \("\./mvnw"\)' case_ fail "the stack's command in a skill's prose" stack_in_prose
MSG='stack \("Flyway"\)' case_ fail "a stack word in a workflow" stack_word_in_prose
MSG='stack \("surefire"\)' case_ fail "a stack word after the command list closed" stack_after_commands
MSG='domain \("tenant"\)' case_ fail "a domain word" domain_word
MSG='domain \("incident-platform"\)' case_ fail "the product's name" domain_product_name
MSG='stack \("maven"\)' case_ fail "a stack word in lower case" stack_lower_case
MSG='stack \("dependency:tree"\)' case_ fail "a stack word added after the independent review" stack_new_words
MSG='stack \("-pl "\)' case_ fail "the build's module flag in prose" stack_pl_flag
MSG='domain \("tenant"\)' case_ fail "a domain word inside a command list (only the stack is allowed there)" domain_in_commands
MSG='module "billing-service"' case_ fail "a sentence of history that names a module (D3 keeps references, not names)" history_with_a_module
case_ pass "a history reference: backlog #, ADR- and a .ai/ path" history_reference
MSG='holds a command list: only an agent' case_ fail "a command list in a skill hides nothing" list_in_a_skill
MSG='holds a second command list' case_ fail "a second command list in an agent" second_list
MSG='never closes' case_ fail "a command list that is never closed" unclosed_list
MSG='stack \("Flyway"\)' case_ fail "the text beside a closing marker is read" text_beside_a_marker
# Backlog #0-348 step 4c.2: the core rules moved into the plugin are read too (review round 1, gen-4c2a).
MSG='module "billing-service"' case_ fail "a module named in a core rule" module_in_a_rule
MSG='domain \("tenants"\)' case_ fail "a domain word in a core rule" domain_in_a_rule
MSG='stack \("Maven"\)' case_ fail "a stack word in a core rule" stack_in_a_rule
MSG='domain \("IncidentSoftDeleteTest"\)' case_ fail "a domain name inside a CamelCase class name" camel_case_domain
# The independent review of 4c.2 got past these: each is refused now.
MSG='stack \("-DskipTests"\)' case_ fail "a JVM flag" jvm_flag
MSG='stack \("MAVEN_OPTS"\)' case_ fail "a stack name inside a word" maven_inside_a_word
MSG='stack \("springframework"\)' case_ fail "a stack package" spring_package
MSG='stack \("@Version"\)' case_ fail "an entity annotation" entity_annotation
MSG='stack \("ArchUnit"\)' case_ fail "the architecture-test library" archunit_word
MSG='domain \("tenant_id"\)' case_ fail "a domain word in snake_case" snake_case_domain
MSG='domain \("tenancy"\)' case_ fail "a domain word's other form" tenancy_word
MSG='domain \("incidentId"\)' case_ fail "a domain word in lower camelCase" camel_case_lower
MSG='domain \("alerts.raw"\)' case_ fail "a topic of the product" topic_name
# The second independent review of 4c.2: the stack's migration and configuration paths.
MSG='stack \("db/migration"\)' case_ fail "the stack's migration directory" migration_path
MSG='stack \("V12__add_index"\)' case_ fail "a migration's file name" migration_name
MSG='stack \("application-local.yml"\)' case_ fail "the stack's configuration file" config_file
MSG='cannot read .*profiles/react/profile.json' case_ fail "a profile the check has no stack for" other_profile
MSG='names no modules' case_ fail "a configuration without modules" no_modules
MSG='cannot read' case_ fail "no configuration" no_config
# Backlog #0-372 part b: the plugin's code too (AC3), its fixtures excepted, the words from the profile (AC5), and a
# verifier host taken out without the rest of its URL.
MSG='stack \("Maven"\)' case_ fail "a stack word in a hook's comment" stack_in_a_hook
MSG='stack \("mvnw"\)' case_ fail "a stack word in a script's message" stack_in_a_script
case_ pass "the hook tests' fixtures are the named exception" stack_in_test_hooks
MSG='stack \("maven"\)' case_ fail "a stack word after a verifier host, in the same URL" stack_after_a_host
case_ pass "a BACKLOG-DONE file name is no build flag" backlog_done_name
MSG='no stack words for "spring-boot"' case_ fail "a profile without stackWords" profile_without_words
MSG='stackWords has a pattern Ruby cannot read' case_ fail "a stack word that is no pattern, named as such" bad_stack_pattern
MSG='stack \("mvnw"\)' case_ fail "a hidden file a hook could source" hidden_hook_file
MSG='stack \("-DSkipTests"\)' case_ fail "a build flag that starts with a capital" capital_flag
MSG='cannot read .*profile.json' case_ fail "a profile.json that is no JSON, named as such" broken_profile
MSG='no file under' case_ fail "no plugin (not run from the root)" no_plugin
# Backlog #0-393 AC3: the README and the manifest too, where only a reference to the backlog and a profile's name pass.
readme_domain() { add "$README" 'Moved here from incident-platform.'; }
manifest_domain() { put "$MANIFEST" '{"name": "autopilot", "description": "Made in incident-platform."}'; }
readme_reference_elsewhere() { add "$README" 'See incident-platform backlog #0-12 and its incident rows.'; }
readme_loose_reference() { add "$README" 'As incident-platform #0-12 says.'; }
readme_odd_reference() { add "$README" 'As incident-platform backlog #0-12x says.'; }
readme_stack() { add "$README" 'Run it with Maven.'; }
readme_profile_inside_a_word() { add "$README" 'The my-spring-boot-app starts.'; }
readme_unknown_profile() { mkdir "$dir/plugins/autopilot/profiles/other"; add "$README" 'The profile `other`, or quarkus on Maven.'; }
reference_in_a_skill() { add "$SKILL" 'Fixed (incident-platform backlog #0-12).'; }
profile_in_a_skill() { add "$SKILL" 'The profile is spring-boot.'; }
readme_list() { add "$README" '<!-- commands:start -->' '- `./mvnw verify`' '<!-- commands:end -->'; }
no_readme() { rm "$dir/$README"; }
no_manifest() { rm "$dir/$MANIFEST"; }
MSG='README.md,line=3::names the product.s domain \("incident-platform"\)' case_ fail "the README naming the product" readme_domain
MSG='plugin.json,line=1::names the product.s domain' case_ fail "the manifest naming the product" manifest_domain
MSG='domain \("incident"\)' case_ fail "a reference in the README hides nothing else of its line" readme_reference_elsewhere
MSG='domain \("incident-platform"\)' case_ fail "a reference without the word backlog" readme_loose_reference
MSG='domain \("incident-platform"\)' case_ fail "a reference whose number goes on" readme_odd_reference
MSG='stack \("Maven"\)' case_ fail "a stack word in the README" readme_stack
MSG='stack \("spring' case_ fail "a profile's name inside a longer name" readme_profile_inside_a_word
MSG='stack \("Maven"\)' case_ fail "another profile's name, and the stack beside it" readme_unknown_profile
MSG='domain \("incident-platform"\)' case_ fail "the reference form is the README's and the manifest's alone" reference_in_a_skill
MSG='stack \("spring' case_ fail "a profile's name is the README's and the manifest's alone" profile_in_a_skill
MSG='holds a command list: only an agent' case_ fail "a command list in the README hides nothing" readme_list
MSG='no plugins/autopilot/README.md' case_ fail "no README" no_readme
MSG='no plugins/autopilot/.claude-plugin/plugin.json' case_ fail "no manifest" no_manifest

if [ "$failures" -ne 0 ]; then
    echo "$failures case(s) failed"
    exit 1
fi
echo "All check-plugin-neutral cases passed."
