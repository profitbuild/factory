#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), autopilot sessions only: the one push an agent may make is
#     git push -u origin <type>/<name>
# of the branch the workflow recorded for this run's item. No refspec (`a:main`, `HEAD:refs/heads/main`), no `+`,
# no force flag, no other remote, never main. Since backlog #0-113 the ruleset of main refuses a direct push from
# any account (ADR-0034), so this hook is the second line there, and the only one that keeps the push to the
# run's own branch: a ruleset on a personal repository cannot say "this account, its own branches only".
# Fixed (backlog #0-131): any feature branch was allowed, the owner's open PR included, so a commit the bot
# pushed there was in the owner's PR (and an escape marker in it counted as the owner's, #0-129). The branch is
# the third field of the run's lock (_lib.sh's state_dir, backlog #0-236), written by plugins/autopilot/scripts/state.sh when the workflow has validated the
# picker's answer (run_branch in _lib.sh); no lock, or no branch in it, refuses every push. Fails closed.
# The base branch is the configuration's baseBranch as the base records it (base_config, backlog #0-346 step 4a.2b; it
# was `main` here): read only for a command that fetches or pushes, and a configuration that cannot be read refuses it.
# Backlog #0-156 (ADR-0075): the push this allows is scanned first, with the configuration's secretScan.command on
# <the run's base commit>..refs/heads/<branch>, the commits CI's Secret Scan will read once they are pushed. Both ends
# are exact (review round 1 of #0-156, sec-5c1e): the start is base_ref's, the commit the LOCK records, never the name
# origin/<base>, which a local branch called `origin/main` (made with git switch -c, which the session allowed until #0-391) would shadow, `refs/heads/` resolving
# before `refs/remotes/`, and an empty range would pass anything. A finding (exit 1) or a scan that
# cannot run (any other exit) refuses the push: this repository is public, so a secret pushed is published, and the
# answer is rotating it, not deleting it. The test gate scans the same commits before the panel (run-tests.sh), where the
# implementer can still fix them; this is the last line, for a commit made after the gate (the shipper's) or a gate that
# did not run. The command runs from the clone's working tree, as the gate's does: .github/ is a path no agent writes.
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
fetches=0
finds "$cmd" '(^|[[:space:];&|(])git[[:space:]]+fetch([[:space:]]|$)' && fetches=1
[ "$fetches" = 1 ] || finds "$cmd" '(^|[[:space:];&|(])git[[:space:]]+push([[:space:]]|$)' || exit 0
base_config 2>/dev/null || block "cannot read the base branch from .factory/autopilot.json on the base, so the fetch or push is refused"
base=$(config_get .baseBranch) && [ -n "$base" ] || block "no baseBranch in .factory/autopilot.json, so the fetch or push is refused"
# config_load holds baseBranch to letters, digits and . _ / -: only `.` means something in a regex, so it is escaped.
base_re=${base//./\\.}
# scan_before_push <branch> — exits 0 when the secret scan finds nothing in <base commit>..refs/heads/<branch>, else blocks.
scan_before_push() {
    local cmd root out rc from
    cmd=$(config_get '.secretScan.command // empty') && [ -n "$cmd" ] \
        || block "no secretScan.command in .factory/autopilot.json on the base, so the push is not scanned and is refused (backlog #0-156)"
    root=$(git rev-parse --show-toplevel 2>/dev/null) || block "cannot find the repository, so the push is not scanned and is refused"
    from=$(base_ref)
    [[ $from =~ ^[0-9a-f]{40}$ ]] || block "the run's base is not a recorded commit ($from), so the push is not scanned and is refused (backlog #0-156)"
    out=$(cd "$root" && bash "$cmd" "$from" "refs/heads/$1" 2>&1); rc=$?
    [ "$rc" = 0 ] && return 0
    # The scan's ::error lines (commit, file, line, rule: never the value), at most five; else its first line.
    local line errors="" n=0 first=""
    while IFS= read -r line; do
        [ -n "$first" ] || first=$line
        case "$line" in '::error'*) [ "$n" -lt 5 ] && errors="$errors $line"; n=$((n+1)) ;; esac
    done <<<"$out"
    [ "$rc" = 1 ] && block "the secret scan found, in the commits this push would publish (${from:0:12}..$1), what CI's Secret Scan reports: nothing is pushed (backlog #0-156).$errors"
    block "the secret scan could not run (exit $rc), so nothing is pushed (backlog #0-156): ${errors:-${first:0:300}}"
}

# A fetch may only update origin/<base> from origin, with no refspec: `git fetch . HEAD:refs/remotes/origin/main`
# would move the base the gates compare against.
if [ "$fetches" = 1 ]; then
    finds "$cmd" "^git fetch( --quiet| -q)? origin( $base_re)?\$" && exit 0
    block "the only fetch allowed is 'git fetch origin $base' (no refspec, no other remote)"
fi

if finds "$cmd" '^git push -u origin [a-z]+/[A-Za-z0-9._-]+$'; then
    branch=${cmd##* }
    case "$branch" in
        "$base"|*/"$base"|HEAD|*:*|+*) ;;
        *)
            recorded=$(run_branch) || block "cannot read the run's lock, so the push is refused"
            [ -n "$recorded" ] || block "no branch is recorded in this run's lock: the autopilot pushes only the branch the workflow recorded for its item (backlog #0-131)"
            [ "$branch" = "$recorded" ] && { scan_before_push "$branch"; exit 0; }
            block "the autopilot pushes only its own item's branch ($recorded), not $branch (backlog #0-131)" ;;
    esac
fi
block "the only push allowed is 'git push -u origin <type>/<branch>' of the run's own branch (no refspec, no force, never $base)"
