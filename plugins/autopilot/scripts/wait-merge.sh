#!/usr/bin/env bash
# ============================================================
# Waits for the owner's merge of an autopilot pull request, with no model turn (backlog #0-326, ADR-0066 point 2).
# Prints one JSON object when it ends:
#   {"state": "MERGED" | "CLOSED" | "TIMEOUT" | "ERROR", "pr": N}
#
#   plugins/autopilot/scripts/wait-merge.sh <pr number> [--last]
#
# The continuous session (/autopilot:autopilot-continuous) starts it in a background shell after a run ships a PR, and ends its
# turn; Claude Code wakes the session when this exits, so the hours of waiting cost no agent call and no model turn
# (ADR-0066 rejected the wait inside the workflow: every check there is a factory-ops call on the subscription).
# - MERGED: no push here, the next run (`/autopilot:backlog-autopilot after <pr>`) sends `merged …`; with --last (the session's
#   item limit reached, so no next run) it sends `stopped item-limit` first.
# - CLOSED without a merge: `stopped pr-closed`. Past FACTORY_WAIT_HOURS (default 12): `stopped wait-timeout`.
#   gh failing FAILS_IN_A_ROW times in a row (GitHub down, the token gone), or the wait killed: `stopped wait-error`.
#   Each with the PR's link when gh gave one.
# The session stops on anything but MERGED; the push has already told the owner why.
#
# Where it lives (backlog #0-347, step 4b.2; it was .claude/scripts/ until then): in the plugin, with the skill that
# starts it. guard-factory-scripts.sh refuses every command naming the plugin to anything but factory-ops (the gates
# are factory-ops' alone), with one exception for this script: its exact command (`wait-merge.sh <digits> [--last]`,
# nothing chained, no other spelling), from the main session only, with the plugin as on the base. It reads only (gh
# pr view) and pushes through plugins/autopilot/scripts/notify.sh, the factory's one channel (identifiers only,
# ADR-0066), which it runs as code, not as a command an agent composed. plugins/ is owner-only (CODEOWNERS,
# protected-paths.md).
# Allowed to the autopilot session by settings.autopilot.json (`Bash(plugins/autopilot/scripts/*)`) and to
# /autopilot:autopilot-continuous by its allowed-tools.
# Tested by plugins/autopilot/tests/test-wait-merge.sh.
# ============================================================
set -uo pipefail
root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo '{"state":"ERROR","reason":"not inside the repository"}'; exit 1; }
NOTIFY="$root/plugins/autopilot/scripts/notify.sh"
INTERVAL=${FACTORY_WAIT_SECONDS:-60}
HOURS=${FACTORY_WAIT_HOURS:-12}
FAILS_IN_A_ROW=10

usage() { echo '{"state":"ERROR","reason":"usage: wait-merge.sh <pr number> [--last]"}'; exit 2; }
[ $# -ge 1 ] && [ $# -le 2 ] || usage
pr=$1 last=false
[[ $pr =~ ^[0-9]{1,7}$ ]] || usage
if [ $# -eq 2 ]; then [ "$2" = --last ] || usage; last=true; fi
[[ $INTERVAL =~ ^[0-9]{1,5}$ ]] || INTERVAL=60
[[ $HOURS =~ ^[0-9]{1,3}$ ]] || HOURS=12

# end <state> [<notify category>]: the push (if any), with the PR's link when gh gave one, then the answer.
url=-
end() {
    [ -z "${2:-}" ] || "$NOTIFY" stopped "$2" - "$url" >/dev/null 2>&1 || true
    printf '{"state":"%s","pr":%s}\n' "$1" "$pr"
    exit 0
}

# Review round 1 of #0-326: a wait killed (the session closed, the shell's process ended) still tells the owner, so
# every stop of the continuous session reaches the phone.
sleeper=
on_kill() { [ -z "$sleeper" ] || kill "$sleeper" 2>/dev/null; end ERROR wait-error; }
trap on_kill TERM INT HUP

deadline=$(( $(date +%s) + HOURS * 3600 ))
fails=0
while :; do
    if view=$(gh pr view "$pr" --json state,url 2>/dev/null) && state=$(jq -r '.state // empty' <<<"$view" 2>/dev/null) && [ -n "$state" ]; then
        fails=0
        u=$(jq -r '.url // empty' <<<"$view" 2>/dev/null)
        [ -z "$u" ] || url=$u
        case "$state" in
            MERGED) if [ "$last" = true ]; then end MERGED item-limit; else end MERGED; fi ;;
            CLOSED) end CLOSED pr-closed ;;
        esac
    else
        fails=$((fails + 1))
        [ "$fails" -lt "$FAILS_IN_A_ROW" ] || end ERROR wait-error
    fi
    [ "$(date +%s)" -lt "$deadline" ] || end TIMEOUT wait-timeout
    # In the background and waited for, so a TERM ends the wait at once (the trap runs between commands, not during a
    # foreground sleep).
    sleep "$INTERVAL" & sleeper=$!
    wait "$sleeper"; sleeper=
done
