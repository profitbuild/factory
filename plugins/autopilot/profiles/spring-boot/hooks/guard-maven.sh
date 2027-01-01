#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), the autopilot's session only (autopilot_only): an agent runs Maven in one closed form,
#     ./mvnw [-q -B -ntp -am -o -e] [-pl <modules>] [-Dtest=<tests>] <goal>...
# (MAVEN_FORM has it whole), and any other Maven command is refused. An unattended agent under a
# failing test is tempted to make it pass by not running it; this hook removes the option (rule GEN-08,
# plugins/autopilot/rules/implementation.md).
#
# Fixed (backlog #0-423): this was a list of what to refuse (`-DskipTests`, `exec:`, `-s`), matched on the command's text.
# Maven takes more spellings than a list holds, and bash more still, and each passed: a goal by its coordinates
# (`org.codehaus.mojo:exec-maven-plugin:exec`), in quotes (`"exec:exec"`), of a plugin the list did not name; a skip
# with a space or a quote in it (`-D skipTests`, `-D"skipTests"`); `-sevil.xml`, `-f <another POM>`. The words are now read
# as bash passes them (shell_words), and each is one of the few below or the command is refused.
#
# A program before `./mvnw` is refused, whatever it is: Claude Code takes some off before it matches an allow rule (`timeout`,
# `nice`, `nohup`, `stdbuf`, `command`, `builtin`: its permissions page), so `stdbuf ./mvnw ...` is `Bash(./mvnw *)` to it.
# Only the programs of the case below may name Maven. git and gh can run one too (`git bisect run ./mvnw ...`, an alias):
# that is let through here, and no allow rule of the session matches those forms.
# Not seen, and let through: a name bash puts together, by an expansion (`./mv${x}nw`) or, after the first word, by a glob
# (`timeout 60 ./mv?w`). The session's allow rule holds these: it asks for the text `./mvnw`, which they do not have. And the
# build's own code: a test an agent writes, or a plugin's execution it binds to a phase in a POM (backlog #0-116).
# And a run of no test: with `-Dsurefire.failIfNoSpecifiedTests=false`, which `-am` needs for the modules without the named
# test, a misspelt `-Dtest` matches none and succeeds; the test gate runs every test by its own command.
#
# Maven's name counts in any case (backlog #0-423): a disk that ignores case, macOS's by default, runs ./mvnw as `./MVNW` too,
# and only ./mvnw as written is the form above.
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

# The words without a value: the refusal's text and the check below both read these.
OPTIONS='-q -B -ntp -am -o -e'
GOALS='clean validate compile test-compile test package verify dependency:tree'
MAVEN_FORM="./mvnw [${OPTIONS// /] [}] [-pl <modules>] [-Dtest=<tests>] [-Dsurefire.failIfNoSpecifiedTests=<true|false>] <goal>..., a goal being one of ${GOALS// /, }"

# one_of <word> <list> - 0 when the word is one of the list's, whole: a word that holds a space is none of them.
one_of() {
    local x
    for x in $2; do [ "$1" = "$x" ] && return 0; done
    return 1
}

refuse() {
    block "$1. An agent runs Maven as one command of its own, in this form only: $MAVEN_FORM. To read one of Maven's files, use the Read tool. Fix a failing check instead of skipping it; if a test is wrong because the requirement changed, change it and say why in handoff.md (rule GEN-08)."
}

tab=$'\t'
# As bash joins it: a line continuation (an odd number of backslashes at a line's end), quotes and backslashes removed.
# Not by bash's own substitution: every Bash call comes here, whatever its length, and on macOS's bash 3.2 that took over
# a minute for 10 KB full of quotes.
plain=$(printf '%s\n' "$cmd" | LC_ALL=C awk 'match($0, /\\+$/) && RLENGTH % 2 { printf "%s", $0; next } { print }' \
    | LC_ALL=C tr -d "'\"\\\\") || block "the command could not be read, so it is refused"
first=${plain#"${plain%%[![:space:]]*}"}; first=${first%%[[:space:]]*}
case "${first##*/}" in
    *[*?[]*)  # A glob in the program's name: bash's own match says whether it may become Maven's (./mv?w, ./*).
        for name in mvnw mvn; do
            # shellcheck disable=SC2053 # the right side is a pattern on purpose
            [[ $name == ${first##*/} ]] && refuse "a glob where the program's name goes ($first)"
        done ;;
esac
# Without Maven's name, in any case, there is nothing to read. Only this search reads the folded text: a fold changes what a
# glob matches (`mv[!N]w` is mvnw to bash, `mv[!n]w` is not), and the words below are read as written.
folded=$(lower_ascii "$plain") || block "the command could not be read, so it is refused"
finds "$folded" '(^|[^[:alnum:]_-])mvnw?([^[:alnum:]_-]|$)' || exit 0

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
    [mM][vV][nN]|[mM][vV][nN][wW]|*/[mM][vV][nN]|*/[mM][vV][nN][wW]) refuse "${list[0]} is not the product's ./mvnw" ;;
    *=*) refuse "an assignment before Maven's name (${list[0]%%=*}) changes what it runs" ;;
    # Maven's name is a path or a text to these (`git add mvnw`, a commit's message), in every form the session allows.
    git|gh|ls|mkdir|jar|plugins/autopilot/scripts/*|./plugins/autopilot/scripts/*) exit 0 ;;
    *) refuse "Maven's name behind ${list[0]}, which may run it" ;;
esac

goals=0 modules=0
for w in "${list[@]:1}"; do
    if [ "$modules" = 1 ]; then
        finds "$w" '^[A-Za-z0-9_.:/!][A-Za-z0-9_.:/!,-]*$' || refuse "-pl takes a list of modules, not '${w#"$tab"}'"
        modules=0; continue
    fi
    case "$w" in
        -pl) modules=1 ;;
        # `!` leaves a test out (`-Dtest='!FailingTest'`, a regex's `(?!...)`), and the run then succeeds without it.
        -Dtest=*!*|"$tab-Dtest="*!*) refuse "a '!' in -Dtest leaves a test out: name the tests to run" ;;
        # A glob here (a tab before the word) expands only into words that begin the same way, each one of them.
        -Dtest=?*|"$tab-Dtest="*) ;;
        -Dsurefire.failIfNoSpecifiedTests=true|-Dsurefire.failIfNoSpecifiedTests=false) ;;
        *)
            if one_of "$w" "$GOALS"; then goals=1
            elif ! one_of "$w" "$OPTIONS"; then refuse "'${w#"$tab"}' is outside what an agent may pass to Maven"; fi ;;
    esac
done
[ "$modules" = 0 ] || refuse "-pl names no module"
[ "$goals" = 1 ] || refuse "no goal is named, so the POM's default would run"
exit 0
