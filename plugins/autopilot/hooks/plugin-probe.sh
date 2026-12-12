#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), every session: records that the plugin's hooks are live in this session (backlog #0-346, review
# round 1). The plugin's hooks may load only from the session after the one that installs the plugin (spike 4a.2.0, in `claude -p`; an interactive devcontainer session had them from the first, the live test of 4a.2a), and not
# at all where its marketplace was declined; a session without them runs every agent unguarded, and nothing said so.
# plugins/autopilot/scripts/plugin-live.sh, run first by /autopilot:review and by the workflows that start agents without the
# autopilot's preflight (/autopilot:audit, /autopilot:docs-audit, /autopilot:seed-bugs), answers live only when this hook saw its call: it records the
# time in .ai/runs/plugin-hooks-live. Every other command goes through untouched. Fails closed, like every hook here.
# ============================================================
set -uo pipefail
trap 'case $? in 0|2) ;; *) echo "BLOCKED by ${0##*/}: the guard failed (exit $?), so the call is refused" >&2; exit 2 ;; esac' EXIT
. "$(dirname "$0")/_lib.sh" || { echo "BLOCKED by ${0##*/}: cannot load _lib.sh" >&2; exit 2; }

input=$(cat)
cmd=$(json_get "$input" '.tool_input.command'); rc=$?
json_checked "$rc" "the plugin's probe"
case "$cmd" in
    plugins/autopilot/scripts/plugin-live.sh|./plugins/autopilot/scripts/plugin-live.sh)
        root=$(git rev-parse --show-toplevel 2>/dev/null) || block "cannot find the repository, so the probe is refused"
        if ! { mkdir -p "$root/.ai/runs" && date +%s > "$root/.ai/runs/plugin-hooks-live"; }; then
            block "cannot record that the plugin's hooks are live (.ai/runs/plugin-hooks-live), so the probe is refused"
        fi ;;
esac
exit 0
