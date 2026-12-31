#!/usr/bin/env bash
# ============================================================
# Are the plugin's hooks live in this session? (backlog #0-346, review round 1.) Prints {"live": true}, or
# {"live": false, "reason"} and exits 1. plugins/autopilot/hooks/plugin-probe.sh, a hook of every session, records the
# time and the session of this script's call (plugin-hooks-live in the run's state directory, backlog #0-353); a session without the plugin's hooks (the one that
# installs the plugin may be one, in `claude -p`; one where its marketplace was declined) has no such record, and every guard of the agents is off
# there. Run first by /autopilot:review and by the workflows that start agents without the preflight (/autopilot:audit, /autopilot:docs-audit,
# /autopilot:seed-bugs), which stop on false; the preflight reads the same record, written by factory-ops-bash.sh.
# Since backlog #0-365 live also means the session's Claude Code is the version .devcontainer/claude-code.pin names
# (_common.sh's claude_code_on_pin, the preflight's check): the owner's sessions on a host whose Claude Code updated
# itself run the hooks on input no measurement covers, and are told to start the pinned one instead.
#   plugin-live.sh            (no arguments)
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
if plugin_hooks_live 60; then
    # The pinned Claude Code too (backlog #0-365): the hooks are live, but a version the pin does not name gives them
    # input the autopilot's measurements do not cover, and a spike run on it decides a design for a version the
    # autopilot does not run. The owner starts the session with the pinned binary (the product's docs say where).
    why=$(claude_code_on_pin "start this session with the pinned Claude Code, as the product's docs say")
    if [ -n "$why" ]; then jq -n --arg r "$why" '{live: false, reason: $r}'; exit 1; fi
    jq -n '{live: true}'; exit 0
fi
# The probe records only a Bash call that is exactly this script's path (review round 2 of #0-346: a call joined to
# another command with && read as "not live" in a session whose hooks were live), so the reason names that first.
jq -n '{live: false, reason: "the plugin'"'"'s hooks are not live in this session, or no hook saw this call: run plugins/autopilot/scripts/plugin-live.sh alone, as its own Bash call (not joined to another command, not by an absolute path); if it still says so, this session runs without the plugin'"'"'s hooks (the session that installs the plugin may be one, or one whose marketplace was declined): start a new session in this repository, and accept the marketplace named in plugins/.claude-plugin/marketplace.json if Claude Code asks"}'
exit 1
