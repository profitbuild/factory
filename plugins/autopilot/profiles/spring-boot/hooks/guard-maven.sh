#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), the autopilot's session only (autopilot_only): an agent runs Maven in one closed form,
#     ./mvnw [-q -B -ntp -am -o -e] [-pl <modules>] [-Dtest=<tests>] <phase>...
# (MAVEN_FORM and the loop below have it whole), and any other Maven command is refused. An unattended agent under a
# failing test is tempted to make it pass by not running it; this hook removes the option (rule GEN-08,
# plugins/autopilot/rules/implementation.md).
#
# Fixed (backlog #0-423): this was a list of what to refuse (`-DskipTests`, `exec:`, `-s`), matched on the command's text.
# Maven takes more spellings than a list holds, and bash more still, and each passed: a goal by its coordinates
# (`org.codehaus.mojo:exec-maven-plugin:exec`), in quotes (`"exec:exec"`), of a plugin the list did not name; a skip
# with a space or a quote in it (`-D skipTests`, `-D"skipTests"`); `-sevil.xml`, `-f <another POM>`. The words are now read
# as bash passes them (shell_words), and each is one of the few below or the command is refused.
#
# Not seen, and let through: Maven's name put together by an expansion (`./mv${x}nw`), or run by a program that is no wrapper of
# _lib.sh's (`stdbuf ./mvnw`): no allow rule of the session matches one (check-agent-commands.rb's rules 4 and 5). And the
# build's own code: a test an agent writes, or a plugin's execution it binds to a phase in a POM (backlog #0-116).
#
# The spring-boot profile's half of what was the core's guard-tests.sh (backlog #0-346 AC5, step 4a.2b: Maven and Surefire are
# the stack's), run by plugins/autopilot/hooks/profile-hook.sh Bash, as profile.json's `hooks` names it. The core keeps
# the stack-neutral half, git's own hooks (guard-commit.sh, backlog #0-396). It returns in the owner's session: CLAUDE.md's own
# full-build command uses -DskipTests, which is fine when the owner runs it and verification follows.
# Fails closed: without jq or python3 every Bash call is refused.
# ============================================================
set -uo pipefail
# Fails closed (backlog #0-162): Claude Code runs the call after any exit status but 2, so a crash (an unset
# variable under set -u, a missing command) and a helper that does not load refuse it here.
trap 'case $? in 0|2) ;; *) echo "BLOCKED by ${0##*/}: the guard failed (exit $?), so the call is refused" >&2; exit 2 ;; esac' EXIT
# The core's helpers, beside the profiles: plugins/autopilot/hooks/_lib.sh.
. "$(dirname "$0")/../../../hooks/_lib.sh" || { echo "BLOCKED by ${0##*/}: cannot load the plugin's hooks/_lib.sh" >&2; exit 2; }

input=$(cat)
autopilot_only "$input"
cmd=$(json_get "$input" '.tool_input.command'); rc=$?
json_checked "$rc" "the autopilot's hooks"
[ -n "$cmd" ] || exit 0

MAVEN_FORM='./mvnw [-q] [-B] [-ntp] [-am] [-o] [-e] [-pl <modules>] [-Dtest=<tests>] [-Dsurefire.failIfNoSpecifiedTests=<true|false>] <goal>..., a goal being clean, validate, compile, test-compile, test, package, verify or dependency:tree'

refuse() {
    block "$1. An agent runs Maven as one command of its own, in this form only: $MAVEN_FORM. Fix a failing check instead of skipping it; if a test is wrong because the requirement changed, change it and say why in handoff.md (rule GEN-08)."
}

nl=$'\n'; tab=$'\t'
# As bash joins it: a line continuation, quotes and backslashes removed. Without Maven's name there is nothing to read.
plain=${cmd//\\$nl/}; plain=${plain//[\"\'\\]/}
first=${plain#"${plain%%[![:space:]]*}"}; first=${first%%[[:space:]]*}
case "${first##*/}" in
    *[*?[]*)  # A glob in the program's name: bash's own match says whether it may become Maven's (./mv?w, ./*).
        for name in mvnw mvn; do
            # shellcheck disable=SC2053 # the right side is a pattern on purpose
            [[ $name == ${first##*/} ]] && refuse "a glob where the program's name goes ($first)"
        done ;;
esac
finds "$plain" '(^|[^[:alnum:]_-])mvnw?([^[:alnum:]_-]|$)' || exit 0

words=$(shell_words "$cmd"); rc=$?
case "$rc" in
    0) ;;
    3) refuse "Maven's name in a command no check can read ($words)" ;;
    *) block "the command's words could not be read (exit $rc), so it is refused" ;;
esac
list=()
while IFS= read -r w; do list+=("$w"); done <<<"$words" || block "the command's words could not be read, so it is refused"

case "${list[0]}" in
    ./mvnw) ;;
    mvn|mvnw|*/mvn|*/mvnw) refuse "${list[0]} is not the product's ./mvnw" ;;
    *=*) refuse "an assignment before Maven's name (${list[0]%%=*}) changes what it runs" ;;
    *)  # Another program: Maven's name is a path or a text to it (`git add mvnw`, a commit's message), unless it runs it.
        first=${list[0]##*/}
        is_wrapper "$first" && refuse "Maven run by $first"
        exit 0 ;;
esac

goals=0 modules=0
for w in "${list[@]:1}"; do
    if [ "$modules" = 1 ]; then
        finds "$w" '^[A-Za-z0-9_.:/!][A-Za-z0-9_.:/!,-]*$' || refuse "-pl takes a list of modules, not '${w#"$tab"}'"
        modules=0; continue
    fi
    case "$w" in
        -q|-B|-ntp|-am|-o|-e) ;;
        -pl) modules=1 ;;
        # A glob here (a tab before the word) expands only into words that begin the same way, each one of them.
        -Dtest=?*|"$tab-Dtest="*) ;;
        -Dsurefire.failIfNoSpecifiedTests=true|-Dsurefire.failIfNoSpecifiedTests=false) ;;
        clean|validate|compile|test-compile|test|package|verify|dependency:tree) goals=1 ;;
        *) refuse "'${w#"$tab"}' is outside what an agent may pass to Maven" ;;
    esac
done
[ "$modules" = 0 ] || refuse "-pl names no module"
[ "$goals" = 1 ] || refuse "no goal is named, so the POM's default would run"
exit 0
