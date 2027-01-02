#!/usr/bin/env bash
# ============================================================
# Are the plugin's hooks live in this session? (backlog #0-346, review round 1.) Prints {"live": true}, or
# {"live": false, "reason"} and exits 1. plugins/autopilot/hooks/plugin-probe.sh, a hook of every session, records the
# time and the session of this script's call (plugin-hooks-live in the run's state directory, backlog #0-353); a session without the plugin's hooks (the one that
# installs the plugin may be one, in `claude -p`; one where its marketplace was declined) has no such record, and every guard of the agents is off
# there. Run first by /autopilot:review and by the workflows that start agents without the preflight (/autopilot:audit, /autopilot:docs-audit,
# /autopilot:seed-bugs), which stop on false; the preflight reads the same record, written by factory-ops-bash.sh.
# Since backlog #0-365 live also means the session's Claude Code binary is the version .devcontainer/claude-code.pin
# names on the base (_common.sh's claude_code_on_pin, the preflight's check, and its known limit): on a host whose Claude
# Code updated itself the hooks run on input no measurement covers. Only what runs this script is held to the pin: the
# skills review, accept, ready, plan-backlog and direction and the three workflows above, not /autopilot:research,
# /autopilot:challenge or a session that runs none of them. The base is base_ref's, a run's lock first: a lock a stopped
# run left holds the session to that run's pin, and the reason says so.
#   plugin-live.sh            (no arguments)
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
if plugin_hooks_live 60; then
    # The pinned Claude Code too (backlog #0-365): the hooks are live, but a version the pin does not name gives them
    # input the autopilot's measurements do not cover. In the devcontainer the image holds the binary, so it is rebuilt;
    # on a host the owner starts the pinned one (the product's docs say how: the plugin's README, "Starting a new
    # product", step 10).
    if [ "${FACTORY_DEVCONTAINER:-}" = 1 ]; then
        fix="rebuild the devcontainer from the base branch and start a new session in it"
    else
        fix="quit this session and start a new one with the pinned Claude Code, as the product's docs say (a running one keeps its version)"
    fi
    # The pin is the base's (base_ref): a run's lock names it first, else origin's branch as last fetched. A lock a
    # stopped run left, or an origin not fetched since a bump, holds the session to an older pin, so the reason says
    # which (the challenge of factory#79), in few words: the workflows keep a reason's first 400 characters.
    # Whether the lock named it is base_ref's answer, not the lock's own: base_ref skips a lock whose commit is no sha
    # (review round 4 of factory#79).
    ref=$(base_ref)
    if [ -n "$(lock_field 2)" ] && [ "$ref" = "$(lock_field 2)" ]; then
        fix="$fix (a run's lock names the base: /autopilot:factory-unlock if that run stopped)"
    else
        fix="$fix (the pin is the base's: git fetch origin if it moved)"
    fi
    why=$(claude_code_on_pin "$fix" "$ref")
    if [ -n "$why" ]; then jq -n --arg r "$why" '{live: false, reason: $r}'; exit 1; fi
    jq -n '{live: true}'; exit 0
fi
# The probe records only a Bash call that is exactly this script's path (review round 2 of #0-346: a call joined to
# another command with && read as "not live" in a session whose hooks were live), so the reason names that first.
jq -n '{live: false, reason: "the plugin'"'"'s hooks are not live in this session, or no hook saw this call: run plugins/autopilot/scripts/plugin-live.sh alone, as its own Bash call (not joined to another command, not by an absolute path); if it still says so, this session runs without the plugin'"'"'s hooks (the session that installs the plugin may be one, or one whose marketplace was declined): start a new session in this repository, and accept the marketplace named in plugins/.claude-plugin/marketplace.json if Claude Code asks"}'
exit 1
