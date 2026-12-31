#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), the autopilot's session only (autopilot_only): an agent commits in one closed form,
#     git commit -m "<subject>" [-m "<body>"]... [--trailer "<key>: <value>"]...
# and any other command in which commit_unsafe (_lib.sh) sees a `git commit` is refused. What it does not see, listed there,
# matches no allow rule of the session, which is what holds it; check-agent-commands.rb's rules 4 and 5 keep it so
# (backlog #0-396 AC13).
# The commit runs the repository's pre-commit hook, the secret scan; an agent under a failing check is tempted to skip
# it, and this removes the option (rule GEN-08, plugins/autopilot/rules/implementation.md).
#
# Fixed (backlog #0-396, from #0-363): this was guard-tests.sh, a list of what to refuse (`--no-verify`, a `-n` of its own).
# Git takes more spellings than a list holds (`-anm x`, `--no-veri`), and each passed. The old list did refuse the text
# `--no-verify` in any command, a hidden commit's too, which this does not. The skipped scan was not the last:
# guard-git-push.sh scans the commits before the one push an agent may make, and refuses `git push --no-verify`,
# which guard-tests.sh also did. The build's ways to skip verification are the profile's
# (plugins/autopilot/profiles/<profile>/hooks/, run by profile-hook.sh; backlog #0-346 AC5).
#
# The message of a commit in that form is then held to plugins/autopilot/rules/commit-format.md (backlog #0-396 AC2):
# put together as git does (each -m a paragraph, an empty line between them; the trailers by `git interpret-trailers`,
# which `git commit --trailer` runs), it goes to bin/check-commit-message with --require-backlog, which reads the staged
# paths itself (a technical commit is known by them). Found after the commit, a bad message needs history rewritten.
#
# It returns in the owner's session, where the owner decides what to skip.
# Fails closed: without jq or python3 every Bash call is refused, and so is a command the check cannot read.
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
[ -n "$cmd" ] || exit 0

why=$(commit_unsafe "$cmd") || block "the commit check failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why. If the pre-commit hook refuses the commit, fix what it found; never skip it (rule GEN-08)."

# No answer: no commit, or the one form, which is the only command beginning so that commit_unsafe lets through.
case "$cmd" in 'git commit '*) ;; *) exit 0 ;; esac
rest=${cmd#git commit}
msg=
trailers=()
pp=$'\n\n'
while [ -n "$rest" ]; do
    case "$rest" in
        ' -m "'*) rest=${rest#' -m "'}; part=${rest%%\"*}; rest=${rest#*\"}; msg=${msg:+$msg$pp}$part ;;
        ' --trailer "'*) rest=${rest#' --trailer "'}; trailers+=(--trailer "${rest%%\"*}"); rest=${rest#*\"} ;;
        *) block "the commit's message cannot be read from the command, so it is refused: $COMMIT_FORM" ;;
    esac
done
if [ "${#trailers[@]}" -gt 0 ]; then
    msg=$(printf '%s\n' "$msg" | git interpret-trailers "${trailers[@]}") || block "git cannot add the commit's trailers, so it is refused"
fi
why=$(printf '%s\n' "$msg" | "$(dirname "$0")/../bin/check-commit-message" --require-backlog 2>/dev/null); rc=$?
case "$rc" in
    0) exit 0 ;;
    1) block "the message does not keep the format of plugins/autopilot/rules/commit-format.md: $(printf '%s' "$why" | tr '\n' ';' | sed 's/;/; /g'). Write it as that file shows, in the same form" ;;
    *) block "the commit's message could not be checked (exit $rc), so it is refused" ;;
esac
