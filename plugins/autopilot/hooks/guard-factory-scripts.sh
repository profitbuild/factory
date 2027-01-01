#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), autopilot sessions only: a command that runs anything under plugins/autopilot/scripts/ runs
# only while those scripts are identical to the base branch (any agent, not only factory-ops). An agent
# that could rewrite the test gate or the path gate on its branch, and then run it, would grade itself.
# And only the factory-ops agent runs them (backlog #0-131, review round 1): the workflow runs every factory
# script through it, while the session's allow rule `Bash(plugins/autopilot/scripts/*)` holds for every agent, so an
# implementer or shipper steered by the text it reads could `state.sh unlock`, `preflight.sh` and
# `state.sh branch <another>`, and move the one branch guard-git-push.sh lets it push. Keyed on agent_type (the
# session-level hook sees every agent's call, ADR-0041): no agent_type, the main session included, is refused
# too. Any command that names plugins/autopilot/scripts/ is refused to them, but two: a single read-only git command
# (`git grep|diff|log|show|ls-files|blame …`, no separator, substitution or redirect) that only names a path, and the
# main session's exact `plugins/autopilot/scripts/wait-merge.sh <pr> [--last]`, the continuous session's wait, which no
# agent runs (backlog #0-326, #0-347 step 4b.2; below).
# Not a match on how a script is run (review round 2: quoting or grouping the command word would need its own
# case each); what is not that one shape is refused. Code an agent runs through the build is not seen here (#0-116).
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
# The path spelled another way is the same path (review round 2 of #0-346, as guard-protected-bash.sh folds it): `//`
# is `/`, `/./` is `/`, so plugins//autopilot or plugins/./autopilot is matched below as plugins/autopilot. So is one with a
# quote, a backslash or a line's end inside it, which bash takes off (`plugins/auto""pilot`), and one in another case, which
# a disk that ignores case opens (backlog #0-423, its independent review: both passed here, and only the allow rule's text
# was left).
plain=$(printf '%s' "$cmd" | LC_ALL=C tr -d "'\"\\\\\n") || block "the command could not be read, so it is refused"
norm=$(lower_ascii "$plain") || block "the command could not be read, so it is refused"
while [[ $norm == *//* ]]; do norm=${norm//\/\//\/}; done
while [[ $norm == */./* ]]; do norm=${norm//\/.\//\/}; done
# A program's path of other characters may become this one without reading as it: a glob (`p*/a*/scripts/state.sh`), an
# expansion, a letter past ASCII that the disk folds. One comparison, not a list of them; no command an agent is told to run
# has one. Only the first word: what a program behind another runs is the allow rules' to hold.
first=${plain#"${plain%%[![:space:]]*}"}; first=${first%%[[:space:]]*}
case "$first" in
    */*)
        other=$(printf '%s' "$first" | LC_ALL=C tr -d 'A-Za-z0-9_./=-') || block "the command could not be read, so it is refused"
        [ -z "$other" ] || block "a program's path that is not written out plainly ($first): letters, digits, '_', '.', '-' and '/' only" ;;
esac
# bash's own match, not grep: a grep that fails would read as "no match" and let the call through.
# Backlog #0-326 (review round 1): the continuous session's wait (plugins/autopilot/scripts/wait-merge.sh) is the main
# session's alone, the reverse of the factory scripts below: its allow rule holds for the whole session, and an agent
# steered by text it reads (an implementer, the shipper) could send a misleading `stopped …` push or leave a poller
# running. The main session has no agent_type; any agent_type is refused.
# Backlog #0-347 (step 4b.2): the script moved here from .claude/scripts/, where it lived only because the rule below
# refuses every command naming the plugin to anything but factory-ops. The one exception is this exact command, from
# the main session, with the plugin as on the base (the same check as factory-ops' calls): no chain, no other
# argument, no `./` or other spelling, so the exception names one program and nothing an agent could append to it.
if [[ $norm == *plugins/autopilot/scripts/wait-merge.sh* ]]; then
    agent=$(json_get "$input" '.agent_type'); rc=$?
    json_checked "$rc" "the autopilot's hooks"
    [ -z "$agent" ] || block "only the main session runs plugins/autopilot/scripts/wait-merge.sh (the continuous session's wait, backlog #0-326); an agent never does"
    if finds "$cmd" '^plugins/autopilot/scripts/wait-merge\.sh [0-9]{1,7}( --last)?$'; then
        why=$(factory_scripts_intact) || block "factory scripts were changed on this branch ($why): the wait runs only as it is on the base branch"
        exit 0
    fi
fi
# The whole plugin (backlog #0-346): its scripts and its profiles' scripts are the gates.
# And the owner's scripts/factory-admin/, which the old trigger (*scripts/factory*) matched too (review round 1 of #0-346).
[[ $norm == *plugins/autopilot* || $norm == *scripts/factory-admin* ]] || exit 0
# The plugin's agent, autopilot:factory-ops (backlog #0-347: a plugin agent's agent_type carries the plugin's name).
if ! applies_to_agent autopilot:factory-ops "$input"; then
    case "$cmd" in
        *$'\n'*) block "only the factory-ops agent runs the plugin's scripts (plugins/autopilot/) in an autopilot session; the workflow runs every factory script through it (backlog #0-131)" ;;
    esac
    case "$cmd" in *--output*|*--ext-diff*|*--textconv*)
        block "git's writing options are not allowed next to plugins/autopilot/ (backlog #0-131)" ;;
    esac
    # The backtick and $ are the characters refused (a substitution), matched literally (backlog #0-149).
    # shellcheck disable=SC2016
    finds "$cmd" '^git[[:space:]]+(grep|diff|log|show|ls-files|blame)([[:space:]][^;&|<>`$(){}]*)?$' \
        || block "only the factory-ops agent runs the plugin's scripts (plugins/autopilot/) in an autopilot session; the workflow runs every factory script through it (backlog #0-131). Naming the path is fine in one read-only git command (git grep|diff|log|show|ls-files|blame), nothing else"
fi
why=$(factory_scripts_intact) || block "factory scripts were changed on this branch ($why): the gates run only as they are on the base branch"
exit 0
