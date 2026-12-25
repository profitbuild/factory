#!/usr/bin/env bash
# Shared helpers for plugins/autopilot/scripts/*.sh. Sourced, not run.
# Requires: bash (3.2 is enough), git, jq. Some scripts also need gh (authenticated) and docker.

# The directory this file was sourced from, resolved before the cd below: in the dispatcher's task container that is a
# fresh directory holding the base's blobs of trustedPaths (.factory/adapter.json, backlog #0-278), while the working
# directory is the agent's clone. A file the gate reads beside its scripts is read through it, so it is the base's copy;
# one read by a path relative to the clone would be the copy the agent's branch can change.
# shellcheck disable=SC2034 # read by the scripts that source this file (and _config.sh's profile_load)
FACTORY_SCRIPTS_DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd) || { echo '{"ok":false,"reasons":["cannot resolve the directory of plugins/autopilot/scripts"]}'; exit 1; }
FACTORY_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo '{"ok":false,"reasons":["not inside the repository"]}'; exit 1; }
cd "$FACTORY_ROOT" || exit 1
RUNS_DIR=".ai/runs"
STATE_FILE="$RUNS_DIR/state.json"
mkdir -p "$RUNS_DIR"

command -v jq >/dev/null 2>&1 || { echo '{"ok":false,"reasons":["jq is not installed"]}'; exit 1; }

# The branch a /autopilot:seed-bugs run plants its defect on: a name that says nothing of the run (backlog #0-177). The workflow
# derives it from the pattern and the run id (seed-bugs.js, seedBranchOf); seed-branch.sh, seed-check.sh and
# seed-fold.sh take it as given and accept nothing else.
# shellcheck disable=SC2034 # read by the seed-*.sh scripts that source this file, not here
SEED_BRANCH_RE='^review/[0-9a-f]{8}$'

# The branch of a backlog item, `<type>/0-<n>-<slug>`, with the item as the first group (backlog #0-216): start-item.sh
# compares the group with the item it starts, resume-item.sh reads the item from it. The workflow holds the same rule as
# ITEM_BRANCH (backlog-autopilot.js), since it cannot read this file; test-autopilot-workflow.mjs fails when the two
# differ. Fixed: the rule was written four times (twice in the workflow, once in each script) with nothing comparing
# them, so a drift showed up only as a stopped run whose reason named the one copy that refused.
# shellcheck disable=SC2034 # read by start-item.sh and resume-item.sh, which source this file, not here
ITEM_BRANCH_RE='^[a-z]+/(0-[0-9]+)-[A-Za-z0-9._-]+$'

# lock_field <n>: the n-th word of the lock's first line, `<run id> <base sha> [<branch>]` (preflight.sh writes the first
# two, state.sh branch the third), or nothing without a lock: the one reader of its format for every script that
# sources this file, state.sh among them (backlog #0-415, review rounds 1 and 2; plugins/autopilot/hooks/_lib.sh holds
# the hooks' own, which do not source it).
lock_field() { [ -f "$RUNS_DIR/LOCK" ] && awk -v n="$1" 'NR == 1 { print $n }' "$RUNS_DIR/LOCK" 2>/dev/null; }

# Same rule as plugins/autopilot/hooks/_lib.sh: during a run, the commit recorded in .ai/runs/LOCK.
base_ref() {
    local sha
    if [ -f "$RUNS_DIR/LOCK" ]; then
        sha=$(lock_field 2)
        case "$sha" in [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) echo "$sha"; return ;; esac
    fi
    if [ -n "${FACTORY_BASE_REF:-}" ]; then echo "$FACTORY_BASE_REF"; return; fi
    # The base branch's ref (backlog #0-344, review round 1): origin's default branch as git records it
    # (refs/remotes/origin/HEAD), else main. Never the working tree's .factory/autopilot.json, which an agent's branch
    # could change. The autopilot has no allow rule for `git remote` or `git symbolic-ref`, which move it, and during a
    # run the LOCK's sha above comes first; the preflight stops when this branch is not the configuration's baseBranch.
    # plugins/autopilot/scripts/_common.sh and plugins/autopilot/hooks/_lib.sh hold this same rule.
    local head
    head=$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)
    if [ -n "$head" ] && git rev-parse --verify --quiet "$head" >/dev/null; then echo "$head"; return; fi
    if git rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then echo refs/remotes/origin/main; else echo refs/heads/main; fi
}

state_init() {
    # A missing or unreadable state file is recreated with a breaker that has tripped, not reset to zero:
    # losing the state must not silently re-arm the autopilot.
    if [ ! -s "$STATE_FILE" ] || ! jq -e '(.consecutiveBlocked|type)=="number" and (.shippedSinceAudit|type)=="number"' "$STATE_FILE" >/dev/null 2>&1; then
        if [ -e "$STATE_FILE" ]; then
            echo '{"consecutiveBlocked":99,"shippedSinceAudit":0,"lastAudit":null,"history":[],"note":"state file was unreadable"}' > "$STATE_FILE"
        else
            echo '{"consecutiveBlocked":0,"shippedSinceAudit":0,"lastAudit":null,"history":[]}' > "$STATE_FILE"
        fi
    fi
}

# What is the build tool's (the modules of a path, whether a change needs them all, running the build) is the profile's
# since backlog #0-345: plugins/autopilot/profiles/<profile>/lib.sh, run through _config.sh's profile_load.

# plugin_hooks_live <seconds> — true when a hook of the plugin recorded, at most that long ago, that it saw the call of
# the script now running (.ai/runs/plugin-hooks-live: factory-ops-bash.sh for the preflight, plugin-probe.sh for
# plugin-live.sh; backlog #0-346). The record is read once and removed, so a later call needs its own.
# A time in the future is no record (review round 1 of #0-346, sec-5e1a): `now - t <= N` alone held for 9999999999,
# so one written by an item's test code would have read as live in every later session, one without hooks included.
plugin_hooks_live() {
    local t age
    t=$(cat "$RUNS_DIR/plugin-hooks-live" 2>/dev/null || echo 0)
    rm -f "$RUNS_DIR/plugin-hooks-live"
    case "$t" in ''|*[!0-9]*) return 1 ;; esac
    [ "${#t}" -le 12 ] || return 1
    age=$(( $(date +%s) - 10#$t ))
    [ "$age" -ge 0 ] && [ "$age" -le "$1" ]
}

# clean_main_at <base sha> — true when the tree is on main, clean (untracked files count) and at <base sha>, the
# commit the preflight recorded; otherwise prints the first reason and returns 1. The one copy of the precondition of
# start-item.sh and resume-item.sh (review round 1 of #0-215): the two moved a run's tree from the same state.
clean_main_at() {
    local dirty
    [ "$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" = main ] || { echo "not on main: a run's branch starts from main"; return 1; }
    dirty=$(git status --porcelain --untracked-files=all 2>/dev/null) || { echo "cannot read the working tree's status"; return 1; }
    [ -z "$dirty" ] || { echo "the working tree is not clean"; return 1; }
    [ "$(git rev-parse HEAD 2>/dev/null)" = "$1" ] || { echo "main is not at the base commit $1 the preflight recorded"; return 1; }
}

# is_int <value> — true for a non-negative integer
is_int() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# The runs directory, the lock and STOP are local state and must never be committed.
ensure_ignored() {
    for p in ".ai/runs/" ".ai/STOP"; do
        git check-ignore -q "$p" 2>/dev/null || echo "warning: $p is not gitignored" >&2
    done
}
