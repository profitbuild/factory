#!/usr/bin/env bash
# ============================================================
# PreToolUse (Bash), autopilot sessions only: refuse shell commands that could write to a human-owned
# path. The Edit deny rules in settings.autopilot.json cover the file tools (Write too, backlog #0-210); a shell command
# (`sed -i`, `cp`, a redirect) goes around them. This is a heuristic second line: the real gates are
# CODEOWNERS on the PR and the autopilot's changed-paths check before review.
#
# Protected: the paths of the product's .ai/rules/protected-paths.md (their one list), its runtime-state list among
#            them, as two patterns the session's settings carry: env.FACTORY_PROTECTED_RE and
#            env.FACTORY_PROTECTED_RUN_RE, which plugins/autopilot/bin/autopilot-settings writes from the three lists
#            (backlog #0-372 AC1, ADR-0070 amended). They are still a static copy, so the last line does not depend on
#            parsing that file; the generator's --check (Factory guards) holds them equal to the lists, and
#            .github/scripts/check-protected-paths.sh runs this hook on every entry. Until #0-372 the copy was a literal
#            regex here, this repository's own paths, so another product's (its build wrapper, its own entries) went
#            unguarded and this one's were guarded where they did not exist. A session without the first pattern
#            refuses every shell command (fail closed: it was not started with the generated settings).
#            Fixed (backlog #0-122): .ai/audit/decisions.md was denied to Edit/Write but not covered here.
#            Fixed (backlog #0-233): .ai/runs/ops-calls/, the marks that give a factory-ops run its one call
#            (#0-169, ADR-0053), was not protected, so another agent's Bash could delete a mark and give a running
#            factory-ops a second call. A directory is matched as itself too (#0-372: its name followed by any
#            character that ends a shell word, or the end), so `rm -rf .ai/runs/ops-calls`, `.ai/runs/ops-calls*`,
#            `{.ai/runs/ops-calls,x}` and `.ai/runs/ops-calls>x` count. The marks themselves are made by factory-ops-bash.sh, a hook, which this guard does not see.
#            Backlog #0-252: .ai/runs/isolation/, the record of which agent type sent a run's isolation probe
#            (isolation-probe.sh, a hook, makes it), the same way: an agent's Bash must not make or replace one.
#            Review round 1 of #0-346 (sec-5e1a): .ai/runs/plugin-hooks-live, the record the preflight and
#            plugin-live.sh trust as proof that the plugin's hooks are loaded (factory-ops-bash.sh and plugin-probe.sh,
#            hooks, write it), the same way.
#            (Since backlog #0-236 these records are in git's directory, .git/autopilot, under the entry .git/.)
# A command that only reads (git diff/log/show, cat, grep, ls, head, tail, wc) passes.
# Also refused, whatever the verb (backlog #0-167, #0-211): a command that is not one plain command, one
# whose git options or paths write a file or read outside the repository's history, `gh auth`, `git credential`
# (command_unsafe), and one that names a secret file, however it is quoted or globbed (secret_unsafe): the files the
# session's Read denies name, as one pattern, env.FACTORY_SECRET_RE, which autopilot-settings writes from them.
# `git grep` options that run a program or read files git does not track (the secrets) are refused too, and so are the
# git forms that remove or move the gitignored runtime state without naming it: `git add -f`, `git mv .ai`
# (backlog #0-235). Backlog #0-372 AC9 (which took in #0-354): a path write is read as words first (git_path_unsafe:
# `git add|rm|mv|checkout|restore` and `mkdir`, each path resolved and compared with the protected entries the settings
# carry, env.FACTORY_PROTECTED_ENTRIES, and for a write that changes the tree with what holds one), and every output
# redirection to a file and git's `--output` are refused (redirect_unsafe); the text patterns below stay as the
# second line.
# A label an agent may not set on a PR (`human:*`, the owner's; anything off the shipper's list) is refused on
# `gh pr|issue create|new|edit` in the forms gh accepts (gh_label_unsafe, backlog #0-126), and the title and body it would
# publish through the secret scan (backlog #0-436).
# Fails closed without jq or python3, when the git grep or gh label check itself fails (backlog #0-130), and when a
# pattern check cannot match (finds in _lib.sh: bash's own regex, no grep, backlog #0-132).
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

# A line continuation (backslash-newline) is joined by bash before it runs the command, so a pattern
# split across it (`git gr\<newline>ep`, `doc\<newline>ker/.env`) is seen by bash and not by these checks.
# No command an agent needs is written that way (review round 2, sec-b7d2).
case "$cmd" in *\\$'\n'*) block "a line continuation (backslash-newline) is not allowed: write the command on one line" ;; esac
shell_words_once "$cmd"   # for every check below
# A command over more than one line (backlog #0-372, review round 2 of b2, sec-6c1e): only as one command whose newlines
# are all inside quotes (a commit message of several lines), as shell_words reads it. A comment (`#` to the end of its
# line) and a heredoc's body are text bash does not read as words, so a lone quote in either turned the word checks'
# reading of every line after it (`git log -1 #'` then `git log -1 > <hook>` on the next line passed); shell_words
# refuses both, and an unquoted newline, as more than one command. A carriage return is refused outright.
case "$cmd" in *$'\r'*) block "a carriage return in the command: write one command on one line" ;; esac
case "$cmd" in
    *$'\n'*)
        why=$(shell_words "$cmd"); rc=$?
        [ "$rc" -eq 0 ] || block "a command over more than one line that is not one command with its newlines inside quotes${why:+ ($why)}: write one command on one line; a commit message of several lines goes inside the double quotes of git commit -m \"<message>\"" ;;
esac
# A check that fails (exit status not 0) refuses: its empty output does not mean "may run" (backlog #0-130).
why=$(git_grep_unsafe "$cmd") || block "the git grep check failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why"
why=$(gh_label_unsafe "$cmd") || block "the gh label check failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why"
why=$(redirect_unsafe "$cmd") || block "the redirection check failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why"
# Before the path check, which then reads one plain command (backlog #0-167).
why=$(command_unsafe "$cmd") || block "the check of the command's words failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why"
why=$(secret_unsafe "$cmd") || block "the secret-file check failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why"
# Backlog #0-235 (sec-4a1d): git's own way to the ignored runtime state, without naming it (`git add -f .ai/runs`, then
# `git rm -r -f .ai/runs`; `git mv .ai x`); backlog #0-372 AC9: a path write read as words against the protected
# entries (`git mv x plugins` after `git mv plugins old`, #0-354). The pattern check below only sees a command that
# names a protected path, as text. Since backlog #0-236 the runtime state is in git's own directory (.git/autopilot),
# which git never stages or removes, so the first of these reaches nothing; the paths into it are under .git/.
why=$(git_path_unsafe "$cmd") || block "the path-write check failed, so the command is refused${why:+: $why}"
[ -z "$why" ] || block "$why"
protected=${FACTORY_PROTECTED_RE:-}
[ -n "$protected" ] || block "the session's settings carry no protected-path pattern (env.FACTORY_PROTECTED_RE): start the autopilot with claude --settings .claude/settings.autopilot.json, written by plugins/autopilot/bin/autopilot-settings"
# The entries the session runs (the build's wrapper): refused only as the target of a write, since running them is the
# verification itself. Empty when the session runs none.
run=${FACTORY_PROTECTED_RUN_RE:-}
if [ -n "$run" ] && finds "$cmd" "(>|[[:space:]]tee[[:space:]]|sed[[:space:]]+(-[a-zA-Z]*i|--in-place)|(^|[[:space:];&|])(cp|mv|rm|chmod|ln)[[:space:]])[^;&|]*[[:space:]](\./)?$run([[:space:]]|\$)"; then
    block "the command may write to the build's wrapper, which every verification runs ($run, .ai/rules/protected-paths.md)"
fi

# A directory entry is matched as itself or what is under it: its name followed by `/` or any character that ends a
# shell word (a space, `;&|()<>`, a quote, a backquote, `$`, a backslash, a glob or brace character) or the end
# (#0-372's review, security, rounds 1 and 2: `.factory*`, `.claude</dev/null`; the independent review: `.githooks\/x`), and not right after `<` or `</`: the bare word refused
# every shell write that named a build file's <plugins> or </plugins> (review round 1 of #0-346), while `rm -rf plugins`
# is refused too, which the old `plugins/` left to changed-paths.sh and CODEOWNERS. No anchor before it, so a product's
# `src/plugins/` is still refused (review round 2). A file entry is matched anywhere, as before.
# The paths are matched as text, after the spellings a path resolves through without changing (review round 3 of
# #0-235): `//` is `/`, `/./` is `/`. Without it `git log --output=.ai/runs//LOCK`, an allowed read, overwrote the lock
# with a branch and a base the agent chose, and `mkdir -p .ai/runs//ops-calls/<id>` blocked a factory-ops run. `..`
# is not resolved here: Claude Code refuses a path through `..` whatever a rule says, and git_path_unsafe resolves
# git's own path arguments.
norm=$cmd
while [[ $norm == *//* ]]; do norm=${norm//\/\//\/}; done
while [[ $norm == */./* ]]; do norm=${norm//\/.\//\/}; done
finds "$norm" "$protected" || exit 0

# git's own writing options count as writes (backlog #0-131, review round 3): `--output=<file>` writes the file, and
# `--ext-diff`/`--textconv` run a program; an allow-listed read (`git log`, `git diff`, `git show`) could otherwise
# write the lock the push guard trusts. Their plain form only: command_unsafe reads them as words, above.
writes='(>|[[:space:]]tee[[:space:]]|sed[[:space:]]+(-[a-zA-Z]*i|--in-place)|perl[[:space:]]+-[a-zA-Z]*i|(^|[[:space:];&|])(cp|mv|rm|rmdir|ln|chmod|chown|truncate|install|touch|mkdir)[[:space:]]|git[[:space:]]+(checkout|restore|rm|mv|apply|am|stash|reset)|(python3?|ruby|node|perl)[[:space:]]|--output|--ext-diff|--textconv)'
if finds "$cmd" "$writes"; then
    block "the command may write to a human-owned path (.ai/rules/protected-paths.md lists them; also .git/ and the run state). Agents never change these; if the item needs it, stop and report NEEDS_HUMAN."
fi
exit 0
