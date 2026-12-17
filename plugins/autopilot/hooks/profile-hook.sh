#!/usr/bin/env bash
# ============================================================
# PreToolUse, every session: runs the configured profile's hooks for one kind of call (backlog #0-346 AC5, step
# 4a.2b). The stack's guards (the build's skip flags, the applied database migrations) are the profile's, not the core's, and
# hooks.json, the plugin's one wiring place, cannot name a profile: it runs this hook, which reads the profile.
#
#   profile-hook.sh Bash   on the Bash matcher
#   profile-hook.sh Edit   on the Edit|Write|MultiEdit|NotebookEdit matcher
#
# The profile is the configuration's `profile` as the base records it (base_config in _lib.sh: never the working
# tree's file, read at every call; the owner's decision of 2026-12-04). Its profile.json names the hooks of each kind
# (`hooks: {"Bash": [...], "Edit": [...]}`, files in its hooks/ directory); each gets the same call on stdin, in
# order, and the first that ends in 2 refuses it, with its own message. A profile hook decides itself whether it
# guards the owner's session too (autopilot_only), as the core's hooks do.
#
# Fails closed (FAC-S04): a configuration, a profile or a hook list that cannot be read, a hook named that is not
# there, a hook that ends in anything but 0 or 2. Two exceptions, in the owner's session only (the owner's decisions
# of 2026-12-04, ADR-0070's amendment): no jq (config_load is jq's), and a configuration on the base that cannot be
# read (a base that does not exist, a clone without main or origin; a file missing, malformed or refused by the
# working tree's validator, which a branch changing _config.sh could otherwise turn against the session that writes
# it): the call goes through with a warning, as an interactive session must not lock itself out; the autopilot's
# session refuses both (its devcontainer has jq, and its preflight records the base).
#
# Whose session is decided first, before anything needs jq (security review round 1 of step 4a.2b): autopilot_only's
# rule, either FACTORY_SESSION=autopilot or a call in dontAsk mode, through json_get's python3 fallback; with neither
# parser, a raw match of the call's permission_mode. A session that lost its marker is still the autopilot's, so the
# no-jq exception never reaches it.
# ============================================================
set -uo pipefail
# Fails closed (backlog #0-162): Claude Code runs the call after any exit status but 2, so a crash (an unset
# variable under set -u, a missing command) and a helper that does not load refuse it here.
trap 'case $? in 0|2) ;; *) echo "BLOCKED by ${0##*/}: the guard failed (exit $?), so the call is refused" >&2; exit 2 ;; esac' EXIT
. "$(dirname "$0")/_lib.sh" || { echo "BLOCKED by ${0##*/}: cannot load _lib.sh" >&2; exit 2; }

kind=${1:-}
case "$kind" in Bash|Edit) ;; *) block "profile-hook.sh takes Bash or Edit, not '$kind'" ;; esac
[ "$#" -eq 1 ] || block "profile-hook.sh takes one argument, not: $*"
input=$(cat)

if command -v jq >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1; then
    # 0: the owner's session (autopilot_only returned), 1: the autopilot's, 2: a call it could not read (refused there).
    ( autopilot_only "$input"; exit 1 ); session=$?
    case "$session" in 0) autopilot=0 ;; 1) autopilot=1 ;; *) exit 2 ;; esac
elif [ "${FACTORY_SESSION:-}" = autopilot ] || finds "$input" '"permission_mode"[[:space:]]*:[[:space:]]*"dontAsk"'; then
    autopilot=1
else
    autopilot=0
fi
if ! command -v jq >/dev/null 2>&1; then
    [ "$autopilot" = 1 ] && block "jq is required for the profile's hooks"
    echo "profile-hook: jq not found, the profile's hooks not applied" >&2
    exit 0
fi

# In this shell (a $(...) would lose the configuration it loads), its reasons through a file.
errf=$(mktemp) || block "cannot make a temporary file, so the call is refused"
base_config 2>"$errf" >/dev/null; rc=$?
why=$(tr '\n' ' ' <"$errf"); rm -f "$errf"
if [ "$rc" -ne 0 ] && [ "$autopilot" = 0 ]; then
    echo "profile-hook: cannot read .factory/autopilot.json on the base (${why% }), the profile's hooks not applied" >&2
    exit 0
fi
[ "$rc" -eq 0 ] || block "cannot read the profile from .factory/autopilot.json on the base (${why% }), so the call is refused"
profile=$(config_get .profile) && [ -n "$profile" ] || block "no profile in .factory/autopilot.json, so the call is refused"
dir=$(cd -P "$(dirname "$0")/../profiles/$profile" 2>/dev/null && pwd) || block "no profile $profile in the plugin, so the call is refused"
[ -f "$dir/profile.json" ] || block "no profile.json in the profile $profile, so the call is refused"
hooks=$(jq -r --arg k "$kind" '(.hooks // {})[$k] // [] | .[]' "$dir/profile.json" 2>/dev/null) \
    || block "cannot read the hooks of the profile $profile (profile.json), so the call is refused"

while IFS= read -r hook; do
    [ -n "$hook" ] || continue
    case "$hook" in
        *[!a-z0-9.-]*|.*|*..*) block "the profile $profile names a hook that is not a file name: $hook" ;;
    esac
    [ -f "$dir/hooks/$hook" ] || block "the profile $profile names $hook, which is not in its hooks/ directory"
    # Not `printf | bash`: under pipefail a hook that ends without reading the call breaks the pipe, and its 0 becomes
    # printf's 141, a refusal at random (backlog #0-390).
    bash "$dir/hooks/$hook" <<<"$input"; rc=$?
    case "$rc" in
        0) ;;
        2) exit 2 ;;
        *) block "the profile's $hook failed (exit $rc), so the call is refused" ;;
    esac
# A here-string bash could not write would run no hook, read as "allowed" (backlog #0-400). Not reached today: on bash 5
# the list goes over a pipe, and on bash 3.2 an earlier here-string of this hook fails first; kept as _lib.sh's loops are.
done <<<"$hooks" || block "the profile's list of hooks could not be read (bash could not write its here-string), so the call is refused"
exit 0
