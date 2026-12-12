#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash) for `factory-ops`, wired once in the plugin's hooks.json as `--agent autopilot:factory-ops` (backlog #0-346, the plugin's type since #0-347;
# it was the agent's frontmatter and a twin in each settings file): the only commands it may run are the factory's
# own scripts under plugins/autopilot/scripts/, and only while they are identical to the base branch. The workflow script cannot run a shell itself, so this agent is
# its hands for deterministic steps (preflight, tests, changed paths, state). Fails closed.
# ============================================================
set -uo pipefail
# Fails closed (backlog #0-162): Claude Code runs the call after any exit status but 2, so a crash (an unset
# variable under set -u, a missing command) and a helper that does not load refuse it here.
trap 'case $? in 0|2) ;; *) echo "BLOCKED by ${0##*/}: the guard failed (exit $?), so the call is refused" >&2; exit 2 ;; esac' EXIT
. "$(dirname "$0")/_lib.sh" || { echo "BLOCKED by ${0##*/}: cannot load _lib.sh" >&2; exit 2; }

# `--agent autopilot:factory-ops` (backlog #0-164, hooks.json since #0-346, the plugin's type since #0-347): any other caller passes.
only=""
if [ "${1:-}" = --agent ]; then
    [ "$#" -ge 2 ] && [ -n "$2" ] || block "factory-ops-bash.sh --agent needs agent names"
    only=$2
    shift 2
fi
[ "$#" -eq 0 ] || block "factory-ops-bash.sh takes no argument but --agent, not: $*"
input=$(cat)
if [ -n "$only" ] && ! applies_to_agent "$only" "$input"; then exit 0; fi
cmd=$(json_get "$input" '.tool_input.command'); rc=$?
json_checked "$rc" "factory-ops"

# Fixed (backlog #0-169): the hook let factory-ops run any factory script in each of its turns, so text a script
# printed (changed-paths.sh's file names, run-tests.sh's failures, local-review.sh's review: all the branch's) could
# steer it into `state.sh unlock`, `preflight.sh` and `state.sh branch <another>` in one task (the push guard reads
# that branch, #0-131), or `state.sh record shipped` (the breaker's count). Now one factory-ops run gets exactly one
# allowed call: its first one comes before it has read any script's output, from a prompt the workflow's code
# builds, so every call after it is refused, whatever it read. Keyed on `agent_id`, which Claude Code sets, not the
# model (spike of 2026-11-13, ADR-0053: a new id for every agent() call and Agent-tool spawn, the same id for every
# call of one run, two parallel calls in one message included). A refused call does not use it up (the spike's
# factory-ops sent an absolute path first, then the relative one). Until #0-346 this hook ran twice for each call, from the
# agent's frontmatter and as the session-level twin (#0-164), possibly at once ("matching hooks run in parallel",
# hooks.md); it now runs once, from hooks.json, and the mark stays `ln -s <tool_use_id> <agent_id>`: one atomic step
# that creates it with its content, so a second run of the same call (should Claude Code send one) finds its own
# tool_use_id there. No agent_id or tool_use_id refuses (fail closed).
one_call_per_agent() {
    local input=$1 agent tool rc root dir mark seen
    agent=$(json_get "$input" '.agent_id'); rc=$?
    json_checked "$rc" "factory-ops"
    tool=$(json_get "$input" '.tool_use_id'); rc=$?
    json_checked "$rc" "factory-ops"
    [[ $agent =~ ^[A-Za-z0-9_-]{1,64}$ ]] || block "no agent_id in the call, so it cannot be counted: factory-ops runs one command per task (backlog #0-169)"
    [[ $tool =~ ^[A-Za-z0-9_-]{1,128}$ ]] || block "no tool_use_id in the call, so it cannot be counted: factory-ops runs one command per task (backlog #0-169)"
    root=$(git rev-parse --show-toplevel 2>/dev/null) || block "cannot find the repository, so the call cannot be counted"
    dir="$root/.ai/runs/ops-calls"
    mkdir -p "$dir" || block "cannot create $dir, so the call cannot be counted"
    # Marks of factory-ops runs that ended: each mark is one agent's, used for its one call (seconds), so a day is far
    # longer than any mark is needed, however long the autopilot's run (its lock is refreshed since #0-251, so the run
    # itself can outlast FACTORY_LOCK_HOURS). A failed prune leaves old marks, which refuse nothing a new agent_id asks.
    find "$dir" -maxdepth 1 -type l -mmin +1440 -delete 2>/dev/null || true
    mark="$dir/$agent"
    # Review round 1: a mark that is a directory, or a link to one, must not be entered: plain `ln -s` creates the
    # link inside it, exits 0 and would pass every call of the run. `-n` stops it following a link to a directory,
    # not a real directory (BSD ln has no GNU `-T`), so anything at the mark's name that is not a symlink refuses
    # before `ln`, and after it the mark itself must be a symlink to this call's tool_use_id: `ln`'s exit status
    # alone is never trusted. `--`: a tool_use_id starting with `-` is not an option.
    if [ -e "$mark" ] && [ ! -L "$mark" ]; then
        block "this factory-ops run's mark ($mark) is not a symlink, so the call is refused"
    fi
    ln -sn -- "$tool" "$mark" 2>/dev/null || true
    [ -L "$mark" ] || block "this factory-ops run's mark ($mark) is not a symlink, so the call is refused"
    seen=$(readlink "$mark" 2>/dev/null) || block "cannot read this factory-ops run's mark ($mark), so the call is refused"
    [ "$seen" = "$tool" ] && return 0
    block "factory-ops runs one command per task and this run has already run its own (backlog #0-169): return the JSON it printed, or {\"error\": …} if it printed none"
}
# '$(' is the literal text of a substitution, matched, not run (backlog #0-149).
# shellcheck disable=SC2016
case "$cmd" in
    *'|'*|*';'*|*'&'*|*'>'*|*'<'*|*'$('*|*'`'*|*'#'*|*$'\n'*) block "one script per call, no chaining, redirects or comments" ;;
esac
set -f
# shellcheck disable=SC2086
set -- $cmd
case "$1" in
    plugins/autopilot/scripts/*.sh|./plugins/autopilot/scripts/*.sh)
        case "$1" in *..*) block "path with '..' refused";; esac
        root=$(git rev-parse --show-toplevel 2>/dev/null) || block "cannot find the repository, so the call is refused"
        # From the repository's root, as the resolved-path check below (review round 2 of #0-346): both look at one file.
        [ -f "$root/${1#./}" ] || block "no such factory script: $1"
        # The script itself, resolved, is a file directly in the plugin's scripts directory (backlog #0-346 AC2): a
        # symlink, or a subdirectory, could name code elsewhere under an allowed-looking path.
        dir=$(cd -P "$root/plugins/autopilot/scripts" 2>/dev/null && pwd) || block "cannot resolve the plugin's scripts directory"
        parent=$(cd -P "$(dirname "$root/${1#./}")" 2>/dev/null && pwd) || block "cannot resolve the directory of $1, so the call is refused"
        [ "$parent" = "$dir" ] && [ ! -L "$root/${1#./}" ] \
            || block "$1 does not resolve to a script of the plugin's scripts directory ($dir), so the call is refused"
        why=$(factory_scripts_intact) || block "factory scripts were changed on this branch ($why): the gates run only as they are on the base branch"
        one_call_per_agent "$input"
        # The plugin's hooks are live in this session (backlog #0-346): the session that installs the plugin may run without
        # them (spike 4a.2.0), so the preflight, the run's first script, reads the time this hook let it through and
        # refuses a run whose call no hook saw.
        # Only where FACTORY_SESSION reached this hook's own process (review round 2 of #0-346, FAC-S04): the preflight
        # checks it in its own process, and the guards of the autopilot's session (autopilot_only) read it in theirs;
        # a session whose hooks do not get it would pass the preflight while those guards returned at once.
        if [ "${1##*/}" = preflight.sh ]; then
            [ "${FACTORY_SESSION:-}" = autopilot ] \
                || block "FACTORY_SESSION is not autopilot in the plugin's hooks, so the guards of the autopilot's session would not run: start the session with --settings .claude/settings.autopilot.json"
            if ! { mkdir -p "$root/.ai/runs" && date +%s > "$root/.ai/runs/plugin-hooks-live"; }; then
                block "cannot record that the plugin's hooks are live (.ai/runs/plugin-hooks-live), so the call is refused"
            fi
        fi
        exit 0 ;;
esac
block "factory-ops may only run plugins/autopilot/scripts/*.sh, not: $1"
