#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), the autopilot's session only (autopilot_only): refuse Maven commands that skip or bypass
# verification, or that make Maven run code a POM did not declare (exec:, antrun:, groovy:, a different settings.xml,
# an extension class path). An unattended agent under a failing test is tempted to make it pass by not running it;
# this hook removes the option (rule GEN-08, plugins/autopilot/rules/implementation.md).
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

for pattern in \
    '-DskipTests' '-Dmaven\.test\.skip' '-DskipITs' '-Dsurefire\.skip' '-Dfailsafe\.skip' \
    '-Djacoco\.skip' '-Dcheckstyle\.skip' '-Denforcer\.skip' '-Dmaven\.test\.failure\.ignore' \
    '--fail-never' '(^|[[:space:]])-fn([[:space:]]|$)' \
    'mvnw[^|;&]*[[:space:]](exec|antrun|groovy):' '-Dexec\.' '-Dmaven\.ext\.class\.path' \
    'mvnw[^|;&]*[[:space:]](-s|--settings|-gs|--global-settings)[[:space:]=]'; do
    if finds "$cmd" "$pattern"; then
        block "the command skips or bypasses verification ($pattern). Fix the failing check instead; if a test is wrong because the requirement changed, change it and say why in handoff.md (rule GEN-08)."
    fi
done
exit 0
