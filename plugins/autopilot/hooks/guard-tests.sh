#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), the autopilot's session only (autopilot_only; the plugin's hooks.json since backlog #0-346, it was
# .claude/settings.autopilot.json): refuse the stack-neutral ways to skip verification, git's own: a commit or push
# that skips the hooks (`--no-verify`, `git commit -n`). The build's ways (its skip flags, a plugin that runs a program, its own
# settings) are the profile's (plugins/autopilot/profiles/<profile>/hooks/, run by profile-hook.sh; backlog
# #0-346 AC5, step 4a.2b moved them from here). An unattended agent under a failing test is tempted to make it pass by not
# running it; this hook removes the option (rule GEN-08, plugins/autopilot/rules/implementation.md).
#
# It returns in the owner's session, where the owner decides what to skip.
# Fails closed: without jq or python3 every Bash call is refused.
# ============================================================
set -uo pipefail
# Fails closed (backlog #0-162): Claude Code runs the call after any exit status but 2, so a crash (an unset
# variable under set -u, a missing command) and a helper that does not load refuse it here.
trap 'case $? in 0|2) ;; *) echo "BLOCKED by ${0##*/}: the guard failed (exit $?), so the call is refused" >&2; exit 2 ;; esac' EXIT
. "$(dirname "$0")/_lib.sh" || { echo "BLOCKED by ${0##*/}: cannot load _lib.sh" >&2; exit 2; }

input=$(cat)
# The autopilot's session only (backlog #0-346: wired in the plugin, loaded in every session; it was settings.autopilot.json).
autopilot_only "$input"
cmd=$(json_get "$input" '.tool_input.command'); rc=$?
json_checked "$rc" "the autopilot's hooks"
[ -n "$cmd" ] || exit 0

for pattern in '--no-verify' 'git[[:space:]]+commit[^|;&]*[[:space:]]-n([[:space:]]|$)'; do
    if finds "$cmd" "$pattern"; then
        block "the command skips or bypasses verification ($pattern). Fix the failing check instead; if a test is wrong because the requirement changed, change it and say why in handoff.md (rule GEN-08)."
    fi
done
exit 0
