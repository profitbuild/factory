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
# Two places (backlog #0-236). RUNS_DIR holds what a run produces for people and agents to read (the gate's artifacts,
# the logs, the audit's data): gitignored output, which the branch's own build could write anyway. STATE_DIR holds what
# the workflow, the hooks and the preflight trust to decide (the lock, the breaker's state, the factory-ops marks, the
# seed record, the isolation records, the record that the hooks are live, the stop switch): inside git's own directory
# (`git rev-parse --git-path autopilot`, .git/autopilot in a plain clone, its own in a worktree), which git never
# tracks, stages or removes on a switch, so no git command an agent may run reaches it without naming it, and a path
# naming it is under .git/, an entry of the product's protected list (hooks/_lib.sh holds the same rule, state_dir).
# Fixed: the state lived in .ai/runs/ in the working tree, so an agent could reach it through git without naming it
# (#0-235's forms; and, after #0-372 refused those, an emptied .gitignore, `git add .`, a commit and `git switch main`
# removed the lock and the state from the tree, measured 2026-12-31).
RUNS_DIR=".ai/runs"
STATE_DIR=$(git rev-parse --path-format=absolute --git-path autopilot 2>/dev/null) && [ -n "$STATE_DIR" ] \
    || { echo '{"ok":false,"reasons":["cannot find git'"'"'s directory for the run'"'"'s state (git rev-parse --git-path autopilot)"]}'; exit 1; }
STATE_FILE="$STATE_DIR/state.json"
STOP_FILE="$STATE_DIR/STOP"
mkdir -p "$RUNS_DIR" "$STATE_DIR"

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
lock_field() { [ -f "$STATE_DIR/LOCK" ] && awk -v n="$1" 'NR == 1 { print $n }' "$STATE_DIR/LOCK" 2>/dev/null; }

# Same rule as plugins/autopilot/hooks/_lib.sh: during a run, the commit recorded in the lock ($STATE_DIR/LOCK).
base_ref() {
    local sha
    if [ -f "$STATE_DIR/LOCK" ]; then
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

# plugin_hooks_live <seconds> — true when a hook of the plugin recorded, at most that long ago and for this session, that
# it saw the call of the script now running ($STATE_DIR/plugin-hooks-live, written by hooks/_lib.sh's
# record_hooks_live: factory-ops-bash.sh for the preflight, plugin-probe.sh for plugin-live.sh; backlog #0-346). The
# record is read once and removed, so a later call needs its own.
# A time in the future is no record (review round 1 of #0-346, sec-5e1a): `now - t <= N` alone held for 9999999999,
# so one written by an item's test code would have read as live in every later session, one without hooks included.
# Fixed (backlog #0-353): the record held only a time, so one a hook wrote for a call another guard then refused read as
# live for any session that ran this within the window, one without the plugin's hooks included. It now names the
# session the hook saw (its input's session_id), and only the same session counts: Claude Code gives its Bash the same
# id as CLAUDE_CODE_SESSION_ID (measured on 2.1.358, in the main session and in a subagent). No id, no record.
plugin_hooks_live() {
    local t sid age
    read -r t sid _ 2>/dev/null < "$STATE_DIR/plugin-hooks-live" || [ -n "${t:-}" ] || t=0
    rm -f "$STATE_DIR/plugin-hooks-live"
    case "$t" in ''|*[!0-9]*) return 1 ;; esac
    [ "${#t}" -le 12 ] || return 1
    [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ "${sid:-}" = "$CLAUDE_CODE_SESSION_ID" ] || return 1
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

# claude_md_outside_blocks_differ <rev a> <rev b> — true when CLAUDE.md at the two revisions differs outside its
# agent-editable blocks (the text, or the block markers themselves): only the blocks are the implementer's (CLAUDE.md,
# "Commands"). A revision without CLAUDE.md reads as empty. The one reading of the blocks, for changed-paths.sh's
# claudeMdOutsideBlocks and resume-item.sh (backlog #0-398).
claude_md_outside_blocks_differ() {
    local a=$1 b=$2
    _cm_strip() { awk '/<!-- agent-editable:start/{skip=1} !skip{print} /<!-- agent-editable:end/{skip=0}'; }
    _cm_markers() { grep -n 'agent-editable:' | sed 's/^[0-9]*://'; }
    [ "$(git show "$a:CLAUDE.md" 2>/dev/null | _cm_strip)" != "$(git show "$b:CLAUDE.md" 2>/dev/null | _cm_strip)" ] \
        || [ "$(git show "$a:CLAUDE.md" 2>/dev/null | _cm_markers)" != "$(git show "$b:CLAUDE.md" 2>/dev/null | _cm_markers)" ]
}

# The pinned Claude Code (backlog #0-249, ADR-0065), read from .devcontainer/claude-code.pin, never sourced.
# 2.1.295 is the floor of the pin itself (the hooks' onFailure, backlog #0-162).
MIN_CLAUDE_CODE=2.1.295
PIN_FILE=.devcontainer/claude-code.pin
# version_at_least <x.y.z> <x.y.z> — the first is the second or newer, field by field as numbers.
version_at_least() {
    local IFS=.
    # shellcheck disable=SC2206
    local a=($1) b=($2) i
    for i in 0 1 2; do
        [ "${a[i]}" -gt "${b[i]}" ] && return 0
        [ "${a[i]}" -lt "${b[i]}" ] && return 1
    done
    return 0
}
# claude_version <binary> — the first line its --version prints, or nothing when it has not answered within
# FACTORY_CLAUDE_VERSION_WAIT tenths of a second (default 100): a binary that hangs must refuse, not hang the
# caller (review round 2 of #0-249). Bash only, as macOS has no timeout(1).
claude_version() {
    local out pid i
    out=$(mktemp) || return 1
    "$1" --version >"$out" 2>/dev/null &
    pid=$!
    for ((i = 0; i < ${FACTORY_CLAUDE_VERSION_WAIT:-100}; i++)); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$out"; return 1
    fi
    wait "$pid" 2>/dev/null
    head -1 "$out"; rm -f "$out"
}
# claude_code_on_pin <what to do on another version> [<ref>] — one reason per line, nothing when this session's Claude
# Code binary (CLAUDE_CODE_EXECPATH, else in the devcontainer claude on PATH) is the version the pin names and the pin is readable and no
# lower than MIN_CLAUDE_CODE. The preflight's check since #0-249, and plugin-live.sh's since backlog #0-365: what
# plugin-live.sh gates in the owner's sessions runs the plugin's hooks too, and a Claude Code that updated itself on the
# host changes what they receive before the autopilot's measurements (the hooks, the agents' tools) cover it.
# Known limit: the version is that of the file on disk, not of the running process. The devcontainer's binary is root's
# and does not change under a session; on a host an install or an update can replace it under one, which then reads as
# the new version until it is restarted (so plugin-live.sh's reason asks for a new session).
# With <ref> the pin file is that commit's, so an edit of the pin under review does not choose the version it is reviewed
# on. A ref that has no such file (the change that adds a product's first pin) leaves the checkout's; one that does not
# resolve refuses, as it says nothing of the base. Only the pin is the base's: these scripts are the checkout's, as for
# the hooks' check, so a change that edits them can still switch the check off (backlog #0-434). And in a clone without
# origin's branch the base is the local main, a pin committed there included.
# Without CLAUDE_CODE_EXECPATH, the claude on PATH counts only in the devcontainer, which holds one binary: on a host it
# is often another version than the one running, so there the check refuses.
claude_code_on_pin() {
    local fix=$1 ref=${2:-} pinned="" where=$PIN_FILE text bin out
    if [ -n "$ref" ] && ! git rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1; then
        # A run's lock names a commit this clone does not hold: the lock is what to look at, not origin/HEAD (the
        # challenge of factory#79).
        if [ "$ref" = "$(lock_field 2)" ]; then
            echo "cannot read the pinned Claude Code version: the base $ref, the commit a run's lock names, is not in this clone: run git fetch origin, or /autopilot:factory-unlock if that run stopped (backlog #0-365)"
            return
        fi
        echo "cannot read the pinned Claude Code version: the base $ref does not resolve to a commit, so which version it pins is unknown: run git fetch origin, and git remote set-head origin <the base branch> where origin/HEAD is missing (backlog #0-365)"
        return
    fi
    if [ -n "$ref" ] && git cat-file -e "$ref:$PIN_FILE" 2>/dev/null; then
        text=$(git show "$ref:$PIN_FILE" 2>/dev/null); where="$PIN_FILE at $ref"
    else
        text=$(cat "$PIN_FILE" 2>/dev/null)
    fi
    if [ "$(grep -c '^CLAUDE_CODE_VERSION=' <<<"$text")" = 1 ]; then
        # Without a trailing ` # comment`, which the pin's header allows: the way install-claude-code.sh's pin_value
        # reads it (the challenge of factory#79), so a pin the image builds from is one this check reads.
        pinned=$(sed -n 's/^CLAUDE_CODE_VERSION=//p' <<<"$text" | sed -E 's/[[:space:]]+#.*$//')
    fi
    if ! [[ "$pinned" =~ ^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$ ]]; then
        echo "cannot read the pinned Claude Code version: $where must have one CLAUDE_CODE_VERSION=x.y.z line (backlog #0-249)"
        pinned=""
    elif ! version_at_least "$pinned" "$MIN_CLAUDE_CODE"; then
        echo "the pinned Claude Code $pinned ($where) is older than $MIN_CLAUDE_CODE: it ignores the hooks' onFailure, so a hook that cannot start would let the call through (backlog #0-162)"
    fi
    bin=${CLAUDE_CODE_EXECPATH:-}
    if [ -z "$bin" ] && [ "${FACTORY_DEVCONTAINER:-}" = 1 ]; then bin=$(command -v claude 2>/dev/null); fi
    out=$([ -n "$bin" ] && claude_version "$bin")
    if [[ "$out" =~ ^([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})(\ |$) ]]; then
        if [ -n "$pinned" ] && [ "${BASH_REMATCH[1]}" != "$pinned" ]; then
            echo "Claude Code ${BASH_REMATCH[1]} is running, not the pinned $pinned ($where): $fix (backlog #0-249, #0-365)"
        fi
    else
        echo "cannot read the version of Claude Code (${bin:-no binary named by CLAUDE_CODE_EXECPATH, or on PATH in the devcontainer}): it must be the pinned ${pinned:-version}: $fix (backlog #0-249, #0-365)"
    fi
}

# is_int <value> — true for a non-negative integer
is_int() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# The runs directory is local output and must never be committed (the state is in git's directory, which git never
# tracks).
ensure_ignored() {
    git check-ignore -q ".ai/runs/" 2>/dev/null || echo "warning: .ai/runs/ is not gitignored" >&2
}
