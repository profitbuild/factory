#!/usr/bin/env bash
# Shared helpers for the PreToolUse hooks in this directory. Sourced, not run.
#
# A hook gets the tool call as JSON on stdin (tool_name, tool_input.command / file_path, cwd). Exit 0 lets
# the call go through the normal permission flow, exit 2 blocks it and shows stderr to the agent.
#
# Since backlog #0-346 (step 4a.2 of .ai/context/migration/plugin.md) these are the autopilot plugin's hooks: wired once,
# in ../hooks/hooks.json, loaded in every session of the repository through the directory marketplace of
# .claude/settings.json. Two rules follow, both below: the plugin must be this repository's own (plugin_root_checked),
# and a guard of the autopilot's own session lets the owner's session through (autopilot_only).

# json_get <json> <jq path> — prints the value, or nothing when the field is absent (exit 0). Uses jq, falls back
# to python3. Exit 3: neither is installed; exit 4: the parser failed or the input is empty. Callers check with json_checked: before
# backlog #0-162 a parser that failed printed nothing with a status no hook looked at, and the Bash hooks read
# that empty command as "nothing to check" and let the call through.
json_get() {
    local json=$1 path=$2
    # jq reads empty input as no input at all and prints nothing with exit 0, which would read as "no such
    # field"; python3 refuses it. A tool call is never empty, so both refuse it (security review of #0-162).
    [ -n "$json" ] || return 4
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$json" | jq -r "$path // empty" 2>/dev/null || return 4
    elif command -v python3 >/dev/null 2>&1; then
        printf '%s' "$json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
for key in sys.argv[1].lstrip(".").split("."):
    d = d.get(key) if isinstance(d, dict) else None
print("" if d is None else d)' "$path" 2>/dev/null || return 4
    else
        return 3
    fi
}

# json_checked <json_get's exit status> <what reads the call> — refuses unless json_get read the tool call.
json_checked() {
    case "$1" in
        0) return 0 ;;
        3) block "jq or python3 is required for $2" ;;
        *) block "$2 could not read the tool call (the JSON parser failed, exit $1), so the call is refused" ;;
    esac
}

# plugin_root_checked — refuses unless the plugin Claude Code loaded is this repository's plugins/autopilot. A marketplace's
# name is the user's, not the project's: with two clones registering one name, each session ran the other clone's hooks
# (spike 4a.0 of #0-346), so a branch's hooks could guard main's session. Outside Claude Code (the tests, a script run
# by hand) neither variable is set and there is nothing to compare.
plugin_root_checked() {
    [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] || return 0
    local want got
    want=$(cd -P "${CLAUDE_PROJECT_DIR:-.}/plugins/autopilot" 2>/dev/null && pwd) \
        || block "this session's project has no plugins/autopilot, so the plugin's hooks (${CLAUDE_PLUGIN_ROOT}) are not its own"
    got=$(cd -P "$CLAUDE_PLUGIN_ROOT" 2>/dev/null && pwd) || block "cannot resolve the plugin's directory ${CLAUDE_PLUGIN_ROOT}"
    [ "$got" = "$want" ] || block "the loaded plugin ($got) is not this repository's ($want): another clone registered the marketplace; run /plugin marketplace update <the marketplace this project's plugins/.claude-plugin/marketplace.json names> in this clone, or remove the other registration"
}

# autopilot_only <json> — returns (exit 0 from the hook) unless this is an autopilot session: settings.autopilot.json's
# env (FACTORY_SESSION=autopilot), or a call in dontAsk mode, the autopilot's (permission_mode in the hook's input).
# Either is enough, so a session that lost one of them is still guarded; the owner's session (default mode, no marker)
# is not, as before #0-346, when these guards were wired in settings.autopilot.json only. The preflight refuses an
# autopilot session without the marker (its FACTORY_* env).
autopilot_only() {
    [ "${FACTORY_SESSION:-}" = autopilot ] && return 0
    local mode rc
    mode=$(json_get "$1" '.permission_mode'); rc=$?
    # A call this cannot read is refused, not taken for the owner's (review round 1 of #0-346, FAC-S04).
    json_checked "$rc" "the autopilot's session check"
    [ "$mode" = dontAsk ] && return 0
    exit 0
}

block() {
    echo "BLOCKED by $(basename "$0"): $*" >&2
    exit 2
}

# applies_to_agent <names> <input> — for a guard keyed on agents, `<hook> --agent <name>[,<name>]...` in the plugin's
# hooks.json (backlog #0-164, ADR-0041; it was the settings files' session-level twin until #0-346): 0 when the call's `agent_type` is one of the names, 1 when it is
# another agent's or the main session's (which has no agent_type). Frontmatter hooks are documented for agents of
# the Agent tool, not for the agents a Workflow spawns; session-level hooks get every subagent's call with its
# agent_type (spikes of 2026-10-23 and 2026-10-25). A list that is not lowercase names separated by single
# commas, and an input that does not parse, refuse: a guard that cannot tell whom it guards fails closed. What it
# cannot see: a Claude Code that stops sending agent_type, which reads as the main session, so the guard passes;
# the frontmatter hook, which needed no agent_type, covered that until #0-346 removed it (ADR-0041 amended: the
# preflight pins Claude Code's version, ADR-0065, so such a change arrives only through the owner's bump).
applies_to_agent() {
    local names=$1 input=$2 agent rc
    # A name is `<agent>` (a product's own) or `<plugin>:<agent>`, as Claude Code gives a plugin agent's agent_type
    # (backlog #0-347, spike 4b.0): at most one `:`, a name on each side of it. Matched in the C locale (finds): a
    # `case` range such as [a-z] took `Autopilot:x` as lowercase in the owner's macOS locale (found writing 4b.1).
    finds "$names" '^([a-z0-9-]+:)?[a-z0-9-]+(,([a-z0-9-]+:)?[a-z0-9-]+)*$' \
        || block "--agent needs agent names (<agent> or <plugin>:<agent>) separated by commas, not '$names'"
    agent=$(json_get "$input" '.agent_type'); rc=$?
    json_checked "$rc" "the session-level guard"
    [ -n "$agent" ] || return 1
    case ",$names," in *",$agent,"*) return 0 ;; esac
    return 1
}

# repo_rel <path> — the path relative to the repository root, or the absolute path when it is outside.
# Symlinks are resolved on both sides first: on macOS /var is /private/var, and a project can sit under a
# symlinked directory; git reports the resolved root, a tool may pass the unresolved path. Comparing them
# as strings would put a file of this repository "outside" it — a guard keyed on the path would then let
# it through (fail open) or refuse a legitimate write. Works for files that do not exist yet: the nearest
# existing directory is resolved, and the rest is normalised lexically (`.` dropped, `..` removes the
# segment before it), as a tool that resolves the path before writing would. Kept as given, the rest made
# `nosuchdir/../../x` look like a path inside the repository (review of the factory hardening, arc-5e1d).
# Returns 1 outside a git repository.
repo_rel() {
    local f=$1 root d rest="" seg
    root=$(git rev-parse --show-toplevel 2>/dev/null) || return 1
    root=$(cd "$root" 2>/dev/null && pwd -P) || return 1
    case "$f" in
        /*) ;;
        *) f="$(pwd -P)/${f#./}" ;;
    esac
    d=$f
    while [ ! -d "$d" ]; do rest="/$(basename "$d")$rest"; d=$(dirname "$d"); done
    d=$(cd "$d" 2>/dev/null && pwd -P) || return 1
    local IFS=/
    for seg in ${rest#/}; do
        case "$seg" in
            ''|.) ;;
            ..) d=$(dirname "$d") ;;
            *) [ "$d" = / ] && d=""; d="$d/$seg" ;;
        esac
    done
    unset IFS
    f=$d
    case "$f" in
        "$root"/*) printf '%s\n' "${f#"$root"/}" ;;
        *) printf '%s\n' "$f" ;;
    esac
}

# require_in_repo <path> [prefix ...] — blocks unless the path is a file of this repository (and, with
# prefixes, under one of them, relative to the root). The one check behind every write guard
# (guard-write-in-repo.sh, write-scope.sh) and of read-scope.sh, so a fix lands in all of them. Refused: any `..`
# (no legitimate write needs one), a final component that is a symlink (the write would follow it out of the
# repository), and a path outside the repository. $SCOPE_VERB names the access in the refusal (default: write).
require_in_repo() {
    local file=$1 rel prefix; shift
    [ -n "$file" ] || block "no file path in the tool call"
    case "/$file/" in */../*) block "path with '..' refused: $file" ;; esac
    [ -L "$file" ] && block "the file is a symlink, a ${SCOPE_VERB:-write} would follow it: $file"
    rel=$(repo_rel "$file") || block "not in a git repository"
    case "$rel" in /*) block "${SCOPE_VERB:-write}s outside the repository are refused: $rel" ;; esac
    [ "$#" -eq 0 ] && return 0
    for prefix in "$@"; do
        case "$rel" in "$prefix"*) return 0 ;; esac
    done
    block "this agent may ${SCOPE_VERB:-write} only under: $* (tried $rel)"
}

# The longest command the guards read, in bytes (backlog #0-416). shell_words and redirect_unsafe walk a
# command one character at a time, and bash's `${s:$i:1}` counts from the start of the string each time, so their time
# grows with the square of the length: 20,000 bytes took 13 s on Linux, 70,000 took 70 s. A hook that runs out of time
# blocks the call (`onFailure: "block"`, ADR-0039), so a long command only stalls a run, but for
# up to the hook's timeout. A cheap check of the length before the expensive reading (OWASP's order) bounds it; no
# command an agent is told to run comes near it, and long text goes through a file. The walk stays quadratic under the
# bound, and the shapes that cost most are not one long word but many parts or paths (`git rm a/b a/b …`, `git rm x ;
# git rm x ; …`, which git_path_unsafe reads part by part): at 8,192 bytes they took up to 13 s on Linux and 56 s on
# macOS's bash 3.2, over an entry's 30 s timeout (the independent review of #0-416). At 4,096 each takes about a
# quarter of that, and test-hooks.sh times the worst of them at the bound against its entry's timeout.
COMMAND_MAX_BYTES=4096

# command_too_long <command> — 0 and the reason when the command is longer than COMMAND_MAX_BYTES; 1 when it is not.
command_too_long() {
    local LC_ALL=C
    [ "${#1}" -gt "$COMMAND_MAX_BYTES" ] || return 1
    echo "the command is ${#1} bytes, longer than the $COMMAND_MAX_BYTES the guards read (backlog #0-416): write long text to a file and pass the file (gh pr create --body-file <file>); a commit message has to be shorter"
}

# shell_words <command> — splits a command into words the way bash would, one per line, quotes and
# backslashes removed; a word holding an unquoted glob character is prefixed with a tab. Three answers, by its
# exit status alone (backlog #0-132): 0 and the words; 3 and the reason it refuses, nothing else; any other status,
# it failed. It refuses what bash would expand into words it does not show: `$` (variables,
# command substitution, $'..' quoting) outside single quotes, an unquoted `{` (brace expansion), an
# unterminated quote, a line continuation (bash drops a backslash-newline, so the words it runs differ), an unquoted
# `#` that begins a word (a comment: bash reads none of the rest of its line, while a quote in it would turn the
# reading here of every line after it; review round 2 of #0-372 b2, sec-6c1e);
# and for an unquoted command separator or redirect (`;` `&` `|` `(` `)` `<` `>`, a
# newline), so that what it returns is the words of exactly one command. Bash 3.2 compatible.
# Fixed (backlog #0-132): it printed its refusal after the words it had already printed, with status 1, and a
# shim told a refusal from a failure by the text; the words are now kept until the end.
shell_words() {
    local s=$1 i=0 n c q="" tok="" have=0 glob=0 nl=$'\n' out="" long
    # A refusal, as for any form it does not read (status 3 and its reason): before the walk, which is the slow part.
    if long=$(command_too_long "$s"); then echo "$long"; return 3; fi
    n=${#s}
    while [ "$i" -lt "$n" ]; do
        c=${s:$i:1}
        if [ "$q" = "'" ]; then
            if [ "$c" = "'" ]; then q=""; else tok="$tok$c"; fi
        elif [ "$q" = '"' ]; then
            # '\' is one literal backslash, matched as a character (backlog #0-149).
            # shellcheck disable=SC1003
            case "$c" in
                '"') q="" ;;
                '$'|'`') echo "expansion inside double quotes"; return 3 ;;
                '\') i=$((i + 1))
                     [ "${s:$i:1}" = "$nl" ] && { echo "a line continuation (backslash-newline)"; return 3; }
                     tok="$tok${s:$i:1}" ;;
                *) tok="$tok$c" ;;
            esac
        else
            # '\' is one literal backslash, matched as a character (backlog #0-149).
            # shellcheck disable=SC1003
            case "$c" in
                "'"|'"') q=$c; have=1 ;;
                '\') i=$((i + 1))
                     [ "${s:$i:1}" = "$nl" ] && { echo "a line continuation (backslash-newline)"; return 3; }
                     tok="$tok${s:$i:1}"; have=1 ;;
                ' '|"$(printf '\t')")
                    if [ "$have" = 1 ]; then
                        if [ "$glob" = 1 ]; then out="$out$(printf '\t')$tok$nl"; else out="$out$tok$nl"; fi
                    fi
                    tok=""; have=0; glob=0 ;;
                '$'|'`') echo "expansion (\$ or a backtick)"; return 3 ;;
                '{') echo "an unquoted { (brace expansion)"; return 3 ;;
                '#') if [ "$have" = 0 ]; then echo "a comment (an unquoted # that begins a word)"; return 3; fi
                     tok="$tok$c"; have=1 ;;
                ';'|'&'|'|'|'('|')'|'<'|'>'|"$nl") echo "a command separator or redirect: run it as a command of its own"; return 3 ;;
                '*'|'?'|'[') tok="$tok$c"; glob=1; have=1 ;;
                *) tok="$tok$c"; have=1 ;;
            esac
        fi
        i=$((i + 1))
    done
    [ -z "$q" ] || { echo "unterminated quote"; return 3; }
    if [ "$have" = 1 ]; then
        if [ "$glob" = 1 ]; then out="$out$(printf '\t')$tok$nl"; else out="$out$tok$nl"; fi
    fi
    printf '%s' "$out"
}

# The command checks below (git_grep_unsafe, commit_unsafe, gh_label_unsafe) answer in three ways: exit 0 and no output — the
# command may run; exit 0 and a reason — refused; any other exit status — the check itself failed, and the caller
# refuses (`why=$(check "$cmd") || block …`).
# Fixed (backlog #0-130): a caller used to look only at the output, and a check run in `$(…)` reports a failure
# only by its exit status: an unset variable under `set -u` aborts it with nothing printed, which read as "may
# run". A failure that does not abort was the same: `grep -q … || return 0` took grep's error (2) for "no match",
# and a `sed` or `tr` that failed left an empty word list that matched nothing. Every such step now returns 2.
# Matching is bash's own (`matches`, `case`), not grep on a here-string: a here-string bash cannot write (bash 3.2
# puts it in a file in $TMPDIR) fails the command with exit 1, which is grep's "no match" again.
# The checks rely on the caller's `set -o pipefail` (both hooks set it) for a pipeline's failure to show.

# matches <text> <ERE> — 0 the text matches, 1 it does not, 2 the expression is invalid. In the C locale: bash returns
# 1 for an error while matching too, and in UTF-8 a byte that is not valid UTF-8 is one (`printf '\xff git grep'`
# did not match `git[[:space:]]`); in C every byte is a character (review of #0-130, sec-9c27). The expressions
# are ASCII, and a non-ASCII letter next to `grep` is then not [[:alnum:]], which only refuses more.
matches() {
    local LC_ALL=C
    [[ $1 =~ $2 ]]
    case $? in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}

# finds <text> <ERE> — 0 when the text matches, 1 when it does not; a match that fails (an invalid expression) refuses
# the call, so a check that cannot tell never reads as "no match" (backlog #0-132). Bash's own match (matches), not
# grep: grep's error (2) and a missing grep (127) both read as "no match" in an `if` or behind `||`, which let the call
# through. And the whole text, not line by line: grep took a command whose first line matched an allow pattern
# (`^git fetch origin main$`) as that command, whatever its next line ran. A deny pattern's `[^;&|]*` now spans
# lines too, so a multi-line command may be refused for words on two lines: it refuses more, never less.
finds() {
    matches "$1" "$2"
    case $? in 0) return 0 ;; 1) return 1 ;; *) block "a check of ${0##*/} failed (an invalid expression), so the call is refused" ;; esac
}

# The programs that run another command given as their arguments (`env git grep …`, `sh -c "gh pr edit …"`): a check
# that reads a command's own words cannot see what such a program runs, so git_grep_unsafe and gh_label_unsafe refuse a
# command behind one. One list for both (backlog #0-132). Not on it, and not refused here: an interpreter run by its
# path or another name, a listed program behind one that is not (`stdbuf sh -c …`), and a git alias; the autopilot's
# dontAsk allow-list does not let them run, and readonly-bash.sh reads only the first two words (decided in #0-132,
# review round 1: refusing any word on the list would refuse plain commands that contain one, such as `command`; a
# guard that reads a command as bash does is #0-167). The allow-list alone would not hold `stdbuf git …` or `stdbuf gh …`:
# Claude Code takes `stdbuf` and a few more off before it matches a rule. guard-protected-bash.sh refuses those itself.
WRAPPER_PROGRAMS='sh bash zsh dash env xargs eval exec command nohup timeout nice sudo time'
is_wrapper() {
    local p
    for p in $WRAPPER_PROGRAMS; do [ "$1" = "$p" ] && return 0; done
    return 1
}

# git_grep_unsafe <command> — prints why a `git grep` command is refused, or nothing when it may run.
# `git grep` is the agents' only search (Claude Code has no Grep or Glob tool in this version, and plain
# `grep -r` would read gitignored secrets such as docker/.env). It searches tracked files only, and an
# allow-list of options keeps it that way: no --untracked/--no-exclude-standard (ignored files: the
# secrets), --no-index, -f/--file, -O/--open-files-in-pager (runs a program). An allow-list, not a list of
# refusals: git accepts any unique prefix of a long option (`--untr`), and the first version, which matched
# exact names, let those through (review of the factory hardening, sec-4c1e). The command is split as bash
# splits it (shell_words), so quoting (`'-Osh'`) cannot hide an option, and an unquoted glob before `--` is
# refused: bash would expand it into file names, and a file named `--untracked` would become an option.
git_grep_unsafe() {
    local cmd=$1 plain words w value=0 paths=0 glob first second why what rc nl=$'\n'
    # Detected on the text without quotes, backslashes and newlines: bash removes them, so `git gr\ep`,
    # `git "grep"` and a line continuation (`git gr\<newline>ep`, review round 2, sec-b7d2) are git grep too.
    plain=$(printf '%s' "$cmd" | tr -d "'\"\\\\\n") || return 2
    # git by its name or a path (`/usr/bin/git`), or a glob that bash may expand into it (`/usr/bin/gi[t]`).
    matches "$plain" '(^|[[:space:];&|(/])git[[:space:]]|[][*?]' || { [ $? -eq 1 ] && return 0; return 2; }
    # The word grep, or a glob made only of grep's letters that bash may expand into it (`gr?p`, `g[r]ep`, `*`) when a
    # file of that name exists (review round 4 of #0-130). A glob with other letters (`src/*.txt`) cannot become grep.
    # Kept knowingly (backlog #0-132): `<the build's test command> | grep FAIL` is refused ("a command with grep and a
    # glob"); grep is not on the autopilot's allow-list, so it costs a prompt in the owner's session only.
    matches "$plain" '(^|[^[:alnum:]_-])grep([^[:alnum:]_-]|$)' || {
        [ $? -eq 1 ] || return 2
        matches "$plain" '(^|[[:space:]])[]grep*?!^[]*[][*?][]grep*?!^[]*([[:space:]]|$)' || { [ $? -eq 1 ] && return 0; return 2; }
    }
    # The words "git" and "grep" appear somewhere. Split as bash would: with no unquoted separator this is one
    # command, and unless its first two words are `git grep` the words were text (a commit message saying
    # "use git grep"), which runs nothing. A real git grep after `&&` or `;` is refused with the separator.
    words=$(shell_words "$cmd"); rc=$?
    [ "$rc" -eq 0 ] || {
        [ "$rc" -eq 3 ] || return 2
        why=$words
        # Only a glob let the command this far (no word git in it): say so, not "git grep" (review round 3 of #0-130).
        # Fixed (backlog #0-207): every other command was named "git grep" too, so `git show <sha>:BACKLOG.md | grep x`
        # was refused as "git grep: a command separator or redirect", and the picker went on rewriting a git grep it
        # had never run. Named by its first two words now (`git show`), "git grep" only when it is one.
        what="git grep"
        matches "$plain" '(^|[[:space:];&|(/])git[[:space:]]' || { [ $? -eq 1 ] || return 2; what="a command with grep and a glob"; }
        if [ "$what" = "git grep" ]; then
            set -f
            # shellcheck disable=SC2086
            set -- $plain
            set +f
            case "${1:-} ${2:-}" in
                "git grep") ;;
                git\ *) what="${1} ${2:-}"; what=${what%%[;&|<>()]*} ;;
                *) what="the command ${1%%[;&|<>()]*}" ;;
            esac
        fi
        echo "$what: $why"; return 0
    }
    first=$(printf '%s\n' "$words" | sed -n 1p) || return 2
    second=$(printf '%s\n' "$words" | sed -n 2p) || return 2
    # git grep run by another program (`env git grep …`, `sh -c "git grep …"`): its options are not visible here.
    if is_wrapper "$first"; then echo "run git grep as the command itself, not through $first"; return 0; fi
    case "$first" in
        git) ;;
        *)
            # A word `grep` with git behind something (`/usr/bin/git grep`, `GIT_DIR=x git grep`) or a glob that bash may
            # expand into git (`/usr/bin/gi[t] grep`) is git grep to bash, but not to the checks below, which start at
            # word 1 (review round 2 of #0-130, as gh_label_unsafe does for gh). `--grep=…` is one word, not this.
            case "$nl$words$nl" in
                *"${nl}grep$nl"*)
                    case "$nl$words$nl" in
                        *"${nl}git$nl"*|*"/git$nl"*|*"$nl$(printf '\t')"*)
                            echo "run git grep as the command itself (no path, program, assignment or glob before it)" ;;
                    esac ;;
            esac
            return 0 ;;
    esac
    # A glob where the subcommand goes (`git gr?p`): bash may expand it into grep, which the checks below would not see.
    case "$second" in "$(printf '\t')"*) echo "git: a glob where the subcommand goes (${second#?}): write the subcommand"; return 0 ;; esac
    if [ "$second" != grep ]; then
        # Git options before the subcommand and a glob that may become grep (`git -C . gr?p`): refused like `git -C . grep`.
        case "$second" in
            -*) case "$nl$words$nl" in *"$nl$(printf '\t')"*) echo "git options before a glob that may expand to a subcommand: write the subcommand first"; return 0 ;; esac ;;
        esac
        # A git command with a word `grep` elsewhere (`git -C . grep`, `git -c x=y grep`) is git grep with
        # git options before it: refused. `--grep=…` or a message containing "grep" is one word, not this.
        case "$nl$words$nl" in *"${nl}grep$nl"*) echo "only 'git grep' itself (no git options before it)" ;; esac
        return 0
    fi
    # The words are read one per line below, so a newline inside a quoted word would make one argument two words
    # here: `'x<newline>--'` read as `--`, every option after it as a path (review of #0-130, sec-4e1a). An unquoted
    # newline is already refused (shell_words), so any newline left is inside a word.
    case "$cmd" in *"$nl"*) echo "git grep: a newline inside a quoted word: write the command on one line (one -e per pattern)"; return 0 ;; esac
    words=$(printf '%s\n' "$words" | sed 1,2d) || return 2
    [ -n "$words" ] || return 0
    while IFS= read -r w; do
        glob=0
        case "$w" in "$(printf '\t')"*) glob=1; w=${w#?} ;; esac
        if [ "$paths" = 1 ]; then continue; fi
        if [ "$glob" = 1 ]; then echo "an unquoted glob before -- ($w): quote the pattern, put paths after --"; return 0; fi
        if [ "$value" = 1 ]; then value=0; continue; fi
        case "$w" in
            --) paths=1 ;;
            -e|-A|-B|-C|--max-depth|--max-count|-m) value=1 ;;
            -[ABCm][0-9]*)
                case "${w#-?}" in *[!0-9]*) echo "git grep option not allowed: $w"; return 0 ;; esac ;;
            --context=[0-9]*|--after-context=[0-9]*|--before-context=[0-9]*|--max-depth=[0-9]*|--max-count=[0-9]*)
                case "${w#*=}" in *[!0-9]*) echo "git grep option not allowed: $w"; return 0 ;; esac ;;
            --line-number|--column|--ignore-case|--word-regexp|--files-with-matches|--name-only|--files-without-match|--count|--no-filename|--with-filename|--extended-regexp|--basic-regexp|--fixed-strings|--perl-regexp|--invert-match|--only-matching|--quiet|--heading|--break|--show-function|--function-context|--full-name|--null|--cached|--and|--or|--not|--all-match|-I|--text)
                ;;
            -[niwlLchHEGFPvoqzpW]*)
                case "${w#-}" in *[!niwlLchHEGFPvoqzpW]*) echo "git grep option not allowed: $w"; return 0 ;; esac ;;
            -*) echo "git grep option not on the allow-list: $w (tracked files only; no -O, --no-index, --untracked, -f)"; return 0 ;;
        esac
        :   # a pass ends in status 0, whatever the branch above, so the status below is only the here-string's
    done <<<"$words" || return 2   # a here-string bash could not write
    return 0
}

# COMMIT_FORM — the one form of `git commit` an agent may run, as a refusal shows it.
COMMIT_FORM='git commit -m "<subject>" [-m "<body>"]... [--trailer "<key>: <value>"]...'

# commit_unsafe <command> [<ERE of a trailer>] — prints why a command that runs `git commit` is refused, or nothing when
# it may run or is no commit; three answers, as above. Backlog #0-396: the command is COMMIT_FORM, matched whole, or it
# is refused, so no option of git's is read and no spelling of `--no-verify` (`-anm x`, `--no-veri`) has to be known. The
# double quotes may hold anything but `"`, `\`, `$` and a backtick, so bash changes nothing inside them, a newline
# included: a message of several lines, or one with a line that begins with `--`, is still one word. The second
# argument narrows the trailers (readonly-bash.sh --architect); it matches inside the quotes, so it names none of those.
# Whether another command is a commit is decided on its words (shell_words), so the word alone passes
# (`git log --grep commit`, a pull request's title). What cannot be split (a chain, an expansion, lines), and what
# a wrapper runs (is_wrapper), is judged by its text: `git` and, after it, `commit`, each a word of its own.
# Refused though they commit nothing: a chain or an expansion that names both (`git log --grep commit | head`), and the
# word commit after git's own options or after any glob (`git --no-pager log --grep commit`, `ls *.md commit`).
# Not seen, and let through (the independent review of #0-396): the word commit put together by bash (`git comm${z}it`,
# `git comm{it,}`, `git $'comm\x69t'`), a glob for it behind git's options (`git -C . comm?t`), a script given to a shell
# that is not the first word (`A=1 sh -c "git commit -n"`, `stdbuf sh -c …`), a commit that another git command runs
# (`git rebase -x`, `git submodule foreach`), an alias, and `git commit-tree`. The session's allow rules alone hold these:
# none matches one of them, so `dontAsk` refuses it (`$'..'` and `$".."` are refused by redirect_unsafe too). An allow rule that would match one needs this check to read it first,
# and check-agent-commands.rb's rules 4 and 5 fail on one together (rule 4: a program not judged safe, a wrapper or an
# interpreter among them; rule 5: an assignment or a wrapper first, git with an option or a pattern for its
# subcommand, a git subcommand that may commit; backlog #0-396 AC13). One allow rule passes both, the build's: it runs
# the build's own code, a test or a plugin's execution bound to a phase, which can run `git commit -n` (#0-116); the stack
# profile's build guard lets only a few goals through (#0-423), and a push is still scanned.
commit_unsafe() {
    local cmd=$1 text='[^"\$`]+' plain words w first why rc git=0 nl=$'\n' tab=$'\t'
    local trailer=${2:-$text} form="write the commit as one command of its own, $COMMIT_FORM, with no \", \\, \$ or backtick inside the quotes"
    matches "$cmd" "^git commit( -m \"$text\")+( --trailer \"$trailer\")*\$" && return 0
    [ $? -eq 1 ] || return 2
    # As bash joins it: a line continuation, quotes and backslashes removed, any other newline a separator.
    plain=$(printf '%s' "${cmd//\\$nl/}" | tr -d "'\"\\\\" | tr '\n' ' ') || return 2
    # Neither the word commit nor a glob that bash may expand into it (`git comm?t`): not a commit, and no slow walk.
    matches "$plain" '(^|[^[:alnum:]_-])commit([^[:alnum:]_-]|$)|(^|[^[:alnum:]_-])git[[:space:]]+[^[:space:]]*[*?[]' \
        || { [ $? -eq 1 ] && return 0; return 2; }
    words=$(shell_words "$cmd"); rc=$?
    [ "$rc" -eq 0 ] || [ "$rc" -eq 3 ] || return 2
    first=${words%%"$nl"*}; first=${first##*/}
    if [ "$rc" -eq 3 ] || is_wrapper "$first"; then
        matches "$plain" '(^|[^[:alnum:]_-])git[^[:alnum:]_-](.*[^[:alnum:]_-])?commit([^[:alnum:]_-]|$)' \
            || { [ $? -eq 1 ] && return 0; return 2; }
        if [ "$rc" -eq 3 ]; then why=$words; else why="run by $first"; fi
        echo "git commit in a command no check can read ($why): $form"; return 0
    fi
    local -a list=()
    while IFS= read -r w; do list+=("$w"); done <<<"$words" || return 2   # a here-string bash could not write (backlog #0-400)
    if [ "$first" = git ]; then
        case "${list[1]:-}" in
            commit) echo "not the one form of git commit an agent may run: $form"; return 0 ;;
            "$tab"*) echo "a glob where git's subcommand goes (${list[1]#?}): write the subcommand"; return 0 ;;
            -*) ;;   # git's own options first: read on, for a commit behind them
            *) return 0 ;;
        esac
    fi
    # git behind something (an assignment, a path, a program, a glob), or its options before the subcommand.
    for w in ${list[@]+"${list[@]}"}; do
        case "$w" in
            git|*/git|"$tab"*) git=1 ;;
            commit) [ "$git" = 0 ] || { echo "git commit with something before it or before its subcommand: $form"; return 0; } ;;
        esac
    done
    return 0
}

# gh_label_unsafe <command> — prints why a `gh pr|issue create|new|edit` command is refused, or nothing when it
# may run. The audits count a `human:*` label on a PR as the owner's word (plugins/autopilot/rules/audit.md), so an autopilot
# session may add or remove only the shipper's own labels (backlog #0-126). An allow-list of label values, not a
# refusal of `human:`: the same reasoning as git_grep_unsafe — gh accepts --label, --label=, -l, -l attached, -l in a
# short-flag cluster and comma lists, and bash joins quoted pieces (`"hu"man:x`). The command is split as bash
# splits it (shell_words), which refuses any expansion: a label or a label flag from a variable cannot be checked.
# `gh issue edit` sets labels on a PR too (a PR is an issue to GitHub) and is checked the same way.
# The labels are the product's (backlog #0-372 AC4): the names `.factory/autopilot.json` gives the roles the shipper
# sets (`autopilot`, `shadow`, `blocked`, `riskHigh`, `needsDecision`, the workflow's SHIPPER_ROLES in
# plugins/autopilot/workflows/backlog-autopilot.js: change both together; never `stop`, the owner's), read from the base
# (base_config) only when the command is a gh create or edit, one name per line (a name may hold a space). It was a
# list of this repository's names, so a product that names its labels otherwise had every `gh pr create` refused.
# Removing is narrower: the shipper only ever removes the `blocked` role's. Removing `autopilot` would take a PR out of
# the audit's data (it lists PRs by that label); removing a human:* label would erase the owner's word (review round 2).
# gh_labels_load — sets GH_LABELS_ALLOWED and GH_LABELS_REMOVABLE from the base's configuration; returns 2 on any
# failure (no base, a configuration that does not validate, a role without a name), so the guard refuses, with the
# reason in GH_LABELS_WHY (not on stdout: a $(...) would lose the lists it sets).
gh_labels_load() {
    base_config >/dev/null 2>&1 || { GH_LABELS_WHY="the base's configuration (.factory/autopilot.json) cannot be read or does not validate"; return 2; }
    GH_LABELS_ALLOWED=$(jq -er '.labels | [.autopilot, .shadow, .blocked, .riskHigh, .needsDecision]
        | if all(type == "string" and length > 0) then .[] else error("a role without a name") end' \
        <<<"$AUTOPILOT_CONFIG" 2>/dev/null) || { GH_LABELS_WHY="a label role the shipper sets has no name in the base's configuration"; return 2; }
    GH_LABELS_REMOVABLE=$(jq -er '.labels.blocked | select(type == "string" and length > 0)' <<<"$AUTOPILOT_CONFIG" 2>/dev/null) \
        || { GH_LABELS_WHY="the blocked role has no name in the base's configuration"; return 2; }
}
gh_label_unsafe() {
    local cmd=$1 plain head words w first second third value="" skip=0 rest why rc nl=$'\n'
    plain=$(printf '%s' "$cmd" | tr -d "'\"\\\\\n") || return 2
    matches "$plain" '(^|[^[:alnum:]_-])(create|new|edit)([^[:alnum:]_-]|$)' || { [ $? -eq 1 ] && return 0; return 2; }
    matches "$plain" '(^|[^[:alnum:]_-])(pr|issue)([^[:alnum:]_-]|$)' || { [ $? -eq 1 ] && return 0; return 2; }
    # A glob before the `pr`/`issue` word (`g? pr edit`, `/opt/homebrew/bin/g[h] pr edit`) is gh to bash but no word
    # `gh` to the checks below (review round 4).
    head=$(printf '%s' "$plain" | sed -E 's/(^|[[:space:]])(pr|issue)([[:space:]]|$).*//') || return 2
    case "$head" in
        *[\*\?\[]*) echo "a glob before the gh subcommand: run gh by its name"; return 0 ;;
    esac
    matches "$plain" '(^|[^[:alnum:]_-])gh([^[:alnum:]_-]|$)' || { [ $? -eq 1 ] && return 0; return 2; }
    words=$(shell_words "$cmd"); rc=$?
    [ "$rc" -eq 0 ] || {
        [ "$rc" -eq 3 ] || return 2
        why=$words
        echo "gh pr create/edit: $why (labels are checked; write the command plainly)"; return 0
    }
    first=$(printf '%s\n' "$words" | sed -n 1p) || return 2
    second=$(printf '%s\n' "$words" | sed -n 2p) || return 2
    third=$(printf '%s\n' "$words" | sed -n 3p) || return 2
    # gh run by another program (`sh -c "gh pr edit …"`, `env gh`): the label it sets is not visible here.
    if is_wrapper "$first"; then echo "run gh as the command itself, not through $first"; return 0; fi
    case "$first" in
        gh)
            # Read one word per line below, as in git_grep_unsafe: a newline inside a quoted word (`'a<newline>--title'`)
            # would turn one argument into two words here (review of #0-130, sec-4e1a). A multi-line body goes in a file.
            case "$cmd" in *"$nl"*) echo "gh: a newline inside a quoted word (a multi-line --title or --body): write the body to a file and use --body-file"; return 0 ;; esac
            ;;
        */gh) echo "run gh by its name, not by a path"; return 0 ;;
        *)
            # One command (shell_words refused separators). A word `gh` that is not the first one is gh run behind
            # something (`GH_REPO=x gh`); `gh` inside a quoted message is part of one word, not this.
            case "$nl$words$nl" in *"${nl}gh$nl"*|*"/gh$nl"*) echo "run gh as the command itself (no prefix before it)" ;; esac
            return 0 ;;
    esac
    # gh finds the subcommand behind flags (`gh --repo x pr edit`, `gh pr -R x edit`, review round 1): any flag before
    # it is refused, so the subcommand is always words 2-3.
    case "$second" in -*) echo "put the subcommand first (gh pr edit …): no flag before it"; return 0 ;; esac
    case "$second" in pr|issue) case "$third" in -*) echo "put the subcommand first (gh $second edit …): no flag before it"; return 0 ;; esac ;; esac
    # `new` is gh's alias of `create` (gh pr new, gh issue new).
    case "$second $third" in "pr create"|"pr new"|"pr edit"|"issue create"|"issue new"|"issue edit") ;; *) return 0 ;; esac
    GH_LABELS_WHY=""
    gh_labels_load || { echo "$GH_LABELS_WHY"; return 2; }
    label_ok() {   # label_ok <allowed list, one per line> <comma-separated values>
        local IFS=, x
        # No glob expansion of a value (`--add-label "*"` named a file; the independent review of #0-372 part a).
        local restore_f=; case $- in *f*) ;; *) restore_f=1; set -f ;; esac
        for x in $2; do
            case "$nl$1$nl" in *"$nl$x$nl"*) ;; *) echo "label '$x' is not one an agent may set or remove here (allowed: ${1//$nl/, }; human:* labels are the owner's)"; [ -z "$restore_f" ] || set +f; return 1 ;; esac
        done
        [ -z "$restore_f" ] || set +f
    }
    words=$(printf '%s\n' "$words" | sed 1,3d) || return 2
    while IFS= read -r w; do
        # An unquoted glob: bash expands it into file names, which an agent can create (`./--remove-label`,
        # `./human:x`), so what runs is not what is read here — refused, as git_grep_unsafe does (review round 3, sec-3a9c).
        case "$w" in "$(printf '\t')"*) echo "an unquoted glob (${w#?}) in gh $second $third: quote it"; return 0 ;; esac
        if [ -n "$value" ]; then label_ok "$value" "$w" || return 0; value=""; continue; fi
        if [ "$skip" = 1 ]; then skip=0; continue; fi
        case "$w" in
            --label|--add-label|-l) value=$GH_LABELS_ALLOWED ;;
            --remove-label) value=$GH_LABELS_REMOVABLE ;;
            --label=*|--add-label=*) label_ok "$GH_LABELS_ALLOWED" "${w#*=}" || return 0 ;;
            --remove-label=*) label_ok "$GH_LABELS_REMOVABLE" "${w#*=}" || return 0 ;;
            # A recover file carries the PR's metadata, labels included, where no word here shows them.
            --recover|--recover=*) echo "gh pr create --recover reads labels from a file: not allowed"; return 0 ;;
            # A flag that takes a value: its value is text (a title may start with a dash), not a flag.
            --title|-t|--body|-b|--body-file|-F|--base|-B|--head|-H|--assignee|-a|--add-assignee|--remove-assignee|--reviewer|-r|--add-reviewer|--remove-reviewer|--milestone|-m|--project|-p|--add-project|--remove-project|--template|-T|--repo|-R)
                skip=1 ;;
            --*) ;;
            *)
                # A short-flag cluster with l (`-dl x`, `-lx`): what follows l is its value, else the next word is.
                if [[ "$w" =~ ^-[A-Za-z]*l(.*)$ ]]; then
                    rest=${BASH_REMATCH[1]}
                    if [ -n "$rest" ]; then label_ok "$GH_LABELS_ALLOWED" "$rest" || return 0; else value=$GH_LABELS_ALLOWED; fi
                fi ;;
        esac
        :   # a pass ends in status 0, whatever the branch above, so the status below is only the here-string's
    done <<<"$words" || return 2   # a here-string bash could not write
    return 0
}

# seed_record — the /autopilot:seed-bugs run on the checked-out branch (backlog #0-172): `<base> <head>` from the SEED record
# in the run's state directory (state_dir, backlog #0-236)
# (`<branch> <base> <head>`, written by plugins/autopilot/scripts/seed-branch.sh, removed by return-to-main.sh), when HEAD is
# on the `review/<8 hex>` branch it names. Nothing on any other branch, so a record a crashed run left behind speaks
# for its own branch only (seed-branch.sh refuses a branch that exists). Returns 2 when the record exists but cannot
# be read, names a branch or commits that are not ones, or, on its branch, commits this repository does not hold
# (security review round 1: a well-formed sha of no commit sent guard-migrations.sh to its "base not found" exception).
seed_record() {
    local dir rec line branch base head on
    dir=$(state_dir) || return 0
    rec="$dir/SEED"
    [ -e "$rec" ] || return 0
    [ -f "$rec" ] && [ -r "$rec" ] || return 2
    IFS= read -r line <"$rec" || [ -n "$line" ] || return 2
    read -r branch base head _ <<<"$line"
    [[ $branch =~ ^review/[0-9a-f]{8}$ && $base =~ ^[0-9a-f]{40}$ && $head =~ ^[0-9a-f]{40}$ ]] || return 2
    on=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) || return 0
    [ "$on" = "$branch" ] || return 0
    git cat-file -e "$base^{commit}" 2>/dev/null && git cat-file -e "$head^{commit}" 2>/dev/null || return 2
    printf '%s %s\n' "$base" "$head"
}

# runtime_path <word> — the repository-relative form of a path argument, resolved as git resolves it (`//`, `.` and
# `..` components), on stdout; exit 3 when it cannot be resolved inside the repository (an absolute or `~` path, a
# `..` above the root). The root itself is the empty string.
runtime_path() {
    local w=$1 part out=""
    local -a parts=()
    case "$w" in /*|~*) return 3 ;; esac
    # Split by read, not by an unquoted $w: a word bash would glob (`.ai/*`, quoted in the command) must stay as written
    # (security review round 3 of #0-235), not expand against the hook's working directory.
    IFS=/ read -r -a parts <<<"$w" || return 3
    for part in ${parts[@]+"${parts[@]}"}; do
        case "$part" in
            ""|.) ;;
            ..) [ -n "$out" ] || return 3
                case "$out" in */*) out=${out%/*} ;; *) out="" ;; esac ;;
            *) out=${out:+$out/}$part ;;
        esac
    done
    printf '%s' "$out"
}

# protected_entry_hit <path> <mode> — 0 when a repository-relative path (runtime_path's form, the root "") is an entry
# of the session's protected list (env.FACTORY_PROTECTED_ENTRIES, separated by `:`, a directory ending in `/`, written
# by plugins/autopilot/bin/autopilot-settings beside FACTORY_PROTECTED_RE), or under one; with mode `ancestor`, also
# when it holds one (the root, `.ai` for `.ai/rules/`). The path is lower case (lower_ascii); the entries are lowered
# here: a case-insensitive file system (the owner's macOS clone) takes `PLUGINS` for `plugins` (backlog #0-372 AC9).
# 1 otherwise; 2 when it fails.
protected_entry_hit() {
    local path=$1 entry e mode=$2 entries
    local -a list=()
    entries=$(lower_ascii "${FACTORY_PROTECTED_ENTRIES:-}") || return 2
    IFS=: read -r -a list <<<"$entries" || return 2
    for entry in ${list[@]+"${list[@]}"}; do
        [ -n "$entry" ] || continue
        e=${entry%/}
        case "$path" in "$e"|"$e"/*) return 0 ;; esac
        if [ "$mode" = ancestor ]; then
            [ -z "$path" ] && return 0
            case "$e" in "$path"/*) return 0 ;; esac
        fi
    done
    return 1
}

# lower_ascii <text> — the text with A-Z lowered, on stdout; fails (status 2) when tr does (backlog #0-130: a check that
# cannot run refuses). A word holding any other byte than printable ASCII is refused before this (git_path_unsafe): a
# case-insensitive file system folds more than A-Z (APFS takes `pluginſ`, U+017F, for `plugins`, tested 2026-12-12).
lower_ascii() {
    local out
    # shellcheck disable=SC2018,SC2019 # A-Z only, on purpose: the bytes past ASCII are refused before this
    out=$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z') || return 2
    printf '%s' "$out"
}

# git_path_unsafe <command> — the reason a shell write by path could reach a protected entry (backlog #0-372 AC9, which
# took in #0-354), the run's state among them (under .git/, an entry, since backlog #0-236; it was the gitignored
# .ai/runs/ of the working tree, #0-235, sec-4a1d), or nothing. The command is read as words (shell_words), each path argument resolved as git resolves
# it (runtime_path: `./`, `//`, `/./`, `..`), and the resolved path compared with the list's entries, so no spelling of a
# path in the words of a plain `git` or `mkdir` reaches past it (a command over lines is the guard's to refuse; one led
# by an assignment, or by a wrapper of WRAPPER_PROGRAMS, `builtin` or `stdbuf`, with git or mkdir among its words or in
# its script, is refused here, and so are git's options that move the root: `-C`, `--git-dir`, `--work-tree`,
# `--config-env`, `-c core.worktree`): the text patterns of FACTORY_PROTECTED_RE stay as the second line
# (#0-372 part a, whose review took three rounds of spellings). Read as words: `git add`, `rm`, `mv`, `checkout` and `restore` (whose path
# arguments git reads; `git checkout -b`'s branch is a word like a path, harmless unless named after an entry), and
# `mkdir`. What it refuses:
#   - a path that is a protected entry or under one, for every one of them (`git mv -f x .git/autopilot/LOCK` overwrote
#     the lock, exit 0, git 2.54: it is under `.git/`);
#   - for `rm`, `mv`, `checkout` and `restore`, which change the tree, a path that holds an entry (`.ai`, the root:
#     `git mv . x`, `git checkout -- .`): `git mv x plugins` after `git mv plugins old` put a session's own hooks
#     where the plugin loads from (#0-354). Not for `git add`, which only stages: `git add .` is how a change is
#     staged, and a protected file cannot be changed to be staged;
#   - `git add -f`/`--force` (any abbreviation, `-f` in a cluster), which stages ignored files, the product's local
#     secrets among them (one line of the shipper's secret scan, not the control: `.gitignore` is not protected, and
#     an emptied one lets `git add .` stage them too);
#   - a glob, quoted or not (git expands a quoted one itself; for `git add` only one that can reach a dot directory),
#     git's pathspec magic (`:(glob)`, `:/`), a backslash in a word git reads (its pathspec's glob escape), and
#     `--pathspec-from-file`: paths no word shows; and `git -C`, `--git-dir`, `--work-tree`, `--config-env` and
#     `-c core.worktree`, which move the root the paths are resolved against;
#   - a path that cannot be resolved inside the repository (absolute, `~`, `..` above the root), and one holding a
#     byte other than printable ASCII (a case-insensitive file system folds more than A-Z: `pluginſ` is `plugins`);
#   - `--pathspec-from-file` in every abbreviation git takes (`--pathspec-fr=`): every word that begins `--pathspec-f`.
# With no entries in the session (FACTORY_PROTECTED_ENTRIES unset or empty), or entries that are not paths separated by
# `:` (a value cut or reshaped on its way to the hook), every such command is refused (fail closed). A compound command is cut at its separators and redirects
# and each part is checked; a part shell_words still refuses (a substitution, a quote across a separator) is refused
# when its text, quotes and backslashes removed as bash removes them, holds `git … add|rm|mv|checkout|restore` or
# `mkdir`. Exit 0 always but on a failure of its own (2).
git_path_unsafe() {
    local cmd=$1 words rc w sub="" i=0 n opts=1 path part why plain tab prog rest
    local -a list=()
    # Refused with its reason before shell_words (backlog #0-416): it would refuse it too, and this check would then
    # read the command's parts one by one.
    command_too_long "$cmd" && return 0
    tab=$(printf '\t')
    words=$(shell_words "$cmd"); rc=$?
    if [ "$rc" -eq 3 ]; then
        matches "$cmd" '[;&|()<>]'; rc=$?
        [ "$rc" -le 1 ] || return 2
        if [ "$rc" -eq 0 ]; then
            while IFS= read -r part; do
                [ -n "${part//[[:space:]]/}" ] || continue
                [ "$part" != "$cmd" ] || break
                why=$(git_path_unsafe "$part") || return 2
                [ -z "$why" ] || { echo "$why"; return 0; }
            done <<<"${cmd//[;&|()<>]/$'\n'}" || return 2   # a here-string bash could not write (backlog #0-400)
            return 0
        fi
        plain=$(printf '%s' "$cmd" | tr -d "'\"\\\\") || return 2
        if matches "$plain" '(^|[^[:alnum:]_.-])(git([[:space:]][^;&|]*)?[[:space:]](add|rm|mv|checkout|restore)|mkdir)([[:space:]]|$)'; then
            echo "a path write (git add, rm, mv, checkout, restore or mkdir) in a command shell_words cannot split ($words): run it as one plain command"
        else
            [ $? -eq 1 ] || return 2
        fi
        return 0
    fi
    [ "$rc" -eq 0 ] || return 2
    # A here-string bash could not write reads as an empty command, "nothing unsafe" (backlog #0-400).
    while IFS= read -r w; do list+=("$w"); done <<<"$words" || return 2
    n=${#list[@]}
    [ "$n" -gt 0 ] || return 0
    prog=${list[0]##*/}
    # Anything before git or mkdir (an assignment, `GIT_WORK_TREE=. git rm ...`; a wrapper, `/usr/bin/env`, `!`,
    # `flock`, `script`, ...) changes what runs and where and hides it from the words below: a command whose first word
    # is neither, with a word git or mkdir (by its name, whatever its directory) after it, is refused, a default and not
    # a list of wrappers (the independent review of #0-372 b2, finding 4). A wrapper that takes a script
    # (WRAPPER_PROGRAMS: `sh -c 'git rm x'`, `eval`) is refused when git or mkdir is a word inside the script, too
    # (review rounds 2 and 3). No allow rule of the session starts so.
    if [ "$prog" != git ] && [ "$prog" != mkdir ]; then
        for w in "${list[@]:1}"; do
            case "${w##*/}" in git|mkdir)
                echo "${list[0]} before ${w##*/} changes what runs or where, which no check reads: run ${w##*/} as the command's first word (backlog #0-372)"
                return 0 ;;
            esac
            if is_wrapper "$prog"; then
                matches "$w" '(^|[[:space:];&|/(`])(git|mkdir)([[:space:]]|$)'; rc=$?
                [ "$rc" -le 1 ] || return 2
                if [ "$rc" -eq 0 ]; then
                    echo "${list[0]} given a script with git or mkdir in it, which no check reads: run git or mkdir as the command's first word (backlog #0-372)"
                    return 0
                fi
            fi
        done
        return 0
    fi
    i=1
    case "$prog" in
        git)
            while [ "$i" -lt "$n" ]; do
                w=${list[$i]}
                case "$w" in
                    -C|--git-dir|--work-tree|--git-dir=*|--work-tree=*|--config-env|--config-env=*|--exec-path=*) sub=root; break ;;
                    # core.worktree moves the root as --work-tree does (review round 3 of #0-372 b2); a key is any case.
                    -c)
                        w=$(lower_ascii "${list[$((i + 1))]:-}") || return 2
                        case "$w" in core.worktree|core.worktree=*) w=-c; sub=root; break ;; esac
                        i=$((i + 2)) ;;
                    --namespace) i=$((i + 2)) ;;
                    -*) i=$((i + 1)) ;;
                    *) sub=$w; i=$((i + 1)); break ;;
                esac
            done
            case "$sub" in add|rm|mv|checkout|restore) ;; root)
                case "$(printf '%s\n' "${list[@]}")" in
                    *$'\n'add$'\n'*|*$'\n'rm$'\n'*|*$'\n'mv$'\n'*|*$'\n'checkout$'\n'*|*$'\n'restore$'\n'*)
                        echo "git $w moves the root a path is resolved against: run git from the repository's root, without -C, --git-dir, --work-tree, --config-env or -c core.worktree (backlog #0-372)"; return 0 ;;
                esac
                return 0 ;;
            *) return 0 ;; esac ;;
        mkdir) sub="mkdir" ;;
        *) return 0 ;;
    esac
    matches "${FACTORY_PROTECTED_ENTRIES:-}" '^[A-Za-z0-9._/-]+(:[A-Za-z0-9._/-]+)*$' || {
        echo "the session's settings carry no protected entries, or none as paths separated by : (env.FACTORY_PROTECTED_ENTRIES), so a path write cannot be checked: write them with plugins/autopilot/bin/autopilot-settings (backlog #0-372)"; return 0; }
    while [ "$i" -lt "$n" ]; do
        w=${list[$i]}; i=$((i + 1))
        if [ "$opts" = 1 ]; then
            [ "$w" = -- ] && { opts=0; continue; }
            case "$w" in --pathspec-f*)
                echo "git $sub $w names its paths in a file no check reads: name them in the command (backlog #0-372)"; return 0 ;;
            esac
            if [ "$sub" = add ]; then
                case "$w" in
                    --f|--fo|--for|--forc|--force|--force=*) echo "git add $w stages ignored files, which no review reads and which may hold the product's local secrets (an .env file): no agent adds an ignored file (backlog #0-235)"; return 0 ;;
                    --*) continue ;;
                    -*f*) echo "git add $w holds -f, which stages ignored files, which no review reads and which may hold the product's local secrets (an .env file): no agent adds an ignored file (backlog #0-235)"; return 0 ;;
                esac
            fi
            # An option's value is a word of its own: the branch of `checkout -b`, the source of `restore -s`, a mode.
            case "$sub:$w" in
                checkout:-b|checkout:-B|checkout:--orphan|restore:-s|restore:--source|mkdir:-m|mkdir:--mode) i=$((i + 1)); continue ;;
            esac
            case "$w" in -*) continue ;; esac
        fi
        # A glob, quoted or not (git expands a quoted one itself). `git add` only stages, so for it one that cannot reach
        # a dot directory passes, as before (`src/*.txt`: bash's glob, and git's, reach a name starting with a dot only
        # through a segment that starts with one); every other write refuses any. Such a glob in `git add` is not compared
        # with the protected entries (`git add 'plugins/x/*.sh'` passes where `git add plugins/x/a.sh` does not): it only
        # stages, as `git add -A` does by design, and a protected file cannot be changed to be staged (the review of
        # #0-372 b2, security round 4, non-blocking, kept so on purpose).
        case "$w" in
            "$tab"*|*[*?[]*)
                if [ "$sub" != add ] || matches "${w#"$tab"}" '(^|/)[.]'; then
                    echo "$sub with a glob (${w#"$tab"}), which could reach a protected path: name the paths (backlog #0-235, #0-372)"; return 0
                fi
                continue ;;
        esac
        # A backslash, for git: its pathspec reads `\` as a glob's escape (`A\GENTS.md` matches AGENTS.md), so a path
        # spelt with one reaches past both the words and the text (the independent review of #0-372 b2, finding 1).
        if [ "$sub" != mkdir ]; then
            case "$w" in :*) echo "git $sub $w uses git's pathspec magic, which no check reads: name the paths (backlog #0-372)"; return 0 ;; esac
            case "$w" in *\\*) echo "git $sub $w holds a backslash, which git's pathspec reads as a glob's escape: name the path without one (backlog #0-372)"; return 0 ;; esac
        fi
        rest=$(printf '%s' "$w" | LC_ALL=C tr -d ' -~') || return 2
        [ -z "$rest" ] || { echo "$sub of $w, a path holding a byte other than printable ASCII, which a case-insensitive file system may fold into a protected name: name it in ASCII (backlog #0-372)"; return 0; }
        path=$(runtime_path "$w") || { echo "$sub of $w, a path that does not resolve inside the repository: name it relative to the root, without .. (backlog #0-235)"; return 0; }
        path=$(lower_ascii "$path") || return 2
        protected_entry_hit "$path" "$([ "$sub" = add ] || [ "$sub" = mkdir ] && echo inside || echo ancestor)"; rc=$?
        if [ "$rc" -eq 0 ]; then
            echo "$sub of $w reaches a human-owned path (${path:-the root}, .ai/rules/protected-paths.md): agents never change these; if the item needs it, stop and report NEEDS_HUMAN (backlog #0-372)"; return 0
        fi
        [ "$rc" -eq 1 ] || return 2
    done
    return 0
}

# redirect_unsafe <command> — the reason a command writes its output to a file, or nothing (backlog #0-372 AC9): an
# output redirection outside quotes (`>`, `>>`, `>|`, `&>`, `N>`, a process substitution `>(`), and git's `--output`
# (any abbreviation git takes: `--outp=`), quoted or not, since git reads it as an option either way. Allowed: a
# descriptor's copy (`2>&1`, `>&2`) and `/dev/null`. A command with a substitution (`$(`, a backtick) that holds a `>`
# anywhere is refused: what is quoted inside it cannot be told from here. No agent writes a file by the shell (the
# file tools do, under their denies); Claude Code itself refuses a redirect an allow rule does not cover, so this is
# the second line, for the session's hooks (#0-372: the text patterns let a spelling past three times). Its own scan,
# not shell_words: that one refuses every separator and redirect without saying which, while this one must let a
# descriptor's copy and /dev/null through; both read quoting the same way, and what neither reads as bash does (a
# comment, a heredoc: both need a newline to end) the guard refuses before them, as a command over lines.
redirect_unsafe() {
    local s=$1 i=0 n c q="" rest t name flat
    # Refused with its reason before the walk below (backlog #0-416).
    command_too_long "$s" && return 0
    n=${#s}
    # ANSI-C and locale quoting (`$'..'`, `$".."`) are refused outright: inside them `\'` does not end the quote and
    # `\x67` is a `g`, so neither this scanner nor a text pattern reads what bash runs (`$'--output=plu\x67ins/..'`;
    # the review of #0-372 b2, sec-3a71). No agent needs them.
    # shellcheck disable=SC2016 # `$'` and `$"` are the command's own text, matched, not expanded here
    case "$s" in *"\$'"*|*'$"'*) echo "ANSI-C or locale quoting (\$'..', \$\"..\"), which no check reads as bash does: quote with plain ' or \" (backlog #0-372)"; return 0 ;; esac
    # shellcheck disable=SC2016 # `$(` and the backtick are the command's own text, matched, not expanded here
    case "$s" in *'$('*'>'*|*'>'*'$('*|*'`'*'>'*|*'>'*'`'*) echo "an output redirection inside a command substitution cannot be checked: write the file with the file tools (backlog #0-372)"; return 0 ;; esac
    t="${s#"${s%%[![:space:]]*}"}"; t=${t%%[[:space:];|&)]*}
    [ "${t##*/}" != tee ] || { echo "tee writes to the files it names: write a file with the file tools, never through the shell (backlog #0-372)"; return 0; }
    while [ "$i" -lt "$n" ]; do
        c=${s:$i:1}
        if [ "$q" = "'" ]; then [ "$c" = "'" ] && q=""
        elif [ "$q" = '"' ]; then
            # '\' is one literal backslash, matched as a character (backlog #0-149).
            # shellcheck disable=SC1003
            case "$c" in '"') q="" ;; '\') i=$((i + 1)) ;; esac
        else
            # '\' is one literal backslash, matched as a character (backlog #0-149).
            # shellcheck disable=SC1003
            case "$c" in
                "'"|'"') q=$c ;;
                '\') i=$((i + 1)) ;;
                '|'|';'|'&'|'(')
                    # `tee`, which writes its input to the files it names, as the program after a pipe or a separator
                    # (AC9 names it; the independent review of #0-372 b2, finding 3).
                    rest=${s:$((i + 1))}; rest="${rest#"${rest%%[![:space:]&]*}"}"; t=${rest%%[[:space:];|&)]*}
                    [ "${t##*/}" != tee ] || { echo "tee writes to the files it names: write a file with the file tools, never through the shell (backlog #0-372)"; return 0; } ;;
                '>')
                    rest=${s:$((i + 1))}
                    # A descriptor's copy only when the whole word after `>&` is digits or `-`: `>&1name` writes to the
                    # file 1name (sec-5d0c).
                    t=${rest#'&'}; t=${t%%[[:space:];|&)]*}
                    case "$rest" in
                        '&'*) case "$t" in ""|*[!0-9]*) [ "$t" = - ] || { echo "an output redirection to a file (>&$t): write a file with the file tools, never through the shell (backlog #0-372)"; return 0; } ;; esac ;;
                        *)
                            rest=${rest#'>'}; rest=${rest#'|'}
                            rest="${rest#"${rest%%[![:space:]]*}"}"
                            case "$rest" in
                                /dev/null|/dev/null[[:space:]\;\&\|\)]*) ;;
                                *) echo "an output redirection to a file (${s:$i:24}): write a file with the file tools, never through the shell (backlog #0-372)"; return 0 ;;
                            esac ;;
                    esac ;;
            esac
        fi
        i=$((i + 1))
    done
    local -a toks=()
    # Split by read, not by an unquoted expansion: a word bash would glob must stay as written.
    flat=$(printf '%s' "$s" | tr -d "'\"\\\\" | tr '\n' ' ') || return 2
    read -r -a toks <<<"$flat" || return 2
    for t in ${toks[@]+"${toks[@]}"}; do
        name=${t%%=*}
        case "$name" in --o|--ou|--out|--outp|--outpu|--output) echo "git's $name writes its output to a file it names: write a file with the file tools, never through the shell (backlog #0-372)"; return 0 ;; esac
    done
    return 0
}

# state_dir — the directory of the run's state (the lock, the seed record, the record that the hooks are live): git's own
# directory's `autopilot` (`git rev-parse --git-path autopilot`, .git/autopilot in a plain clone), which git never tracks,
# stages or removes on a switch; plugins/autopilot/scripts/_common.sh's STATE_DIR is the same rule (backlog #0-236: in
# .ai/runs/ of the working tree an agent reached it through git without naming it). Returns 1 outside a repository.
state_dir() {
    local d
    d=$(git rev-parse --path-format=absolute --git-path autopilot 2>/dev/null) && [ -n "$d" ] || return 1
    printf '%s\n' "$d"
}

# record_hooks_live <hook input> — the one writer of the record that the plugin's hooks saw a call (backlog #0-353 AC2):
# `<epoch seconds> <session id>`, the session_id of the hook's input, which plugins/autopilot/scripts/_common.sh's
# plugin_hooks_live accepts only for the session it runs in. Run by plugin-probe.sh for plugin-live.sh and by
# factory-ops-bash.sh for the preflight. Returns 1 when it cannot write, or the input names no session.
record_hooks_live() {
    local sid dir rc
    sid=$(json_get "$1" '.session_id'); rc=$?
    [ "$rc" -eq 0 ] && [ -n "$sid" ] || return 1
    case "$sid" in *[!A-Za-z0-9-]*) return 1 ;; esac
    dir=$(state_dir) || return 1
    mkdir -p "$dir" && printf '%s %s\n' "$(date +%s)" "$sid" > "$dir/plugin-hooks-live"
}

# The base an autopilot run compares against is the commit the preflight recorded in the run's lock (state_dir's LOCK,
# `<runId> <sha>`), not a ref: a ref can be moved by the session (`git fetch . HEAD:refs/remotes/origin/main`,
# a local branch named origin/main), a recorded sha cannot. Outside a run: $FACTORY_BASE_REF, origin's default branch (origin/HEAD), origin/main, main.
base_ref() {
    local dir lock sha
    lock=/nonexistent
    dir=$(state_dir) && lock="$dir/LOCK"
    if [ -f "$lock" ]; then
        # The first line only, as the scripts' lock_field reads it (review of #0-415 part a's pin, security): every
        # line would make a two-line value of a lock written past the guards (#0-116), which failed closed but read
        # the lock differently from the scripts.
        sha=$(awk 'NR == 1 { print $2 }' "$lock" 2>/dev/null)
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
    if [ -n "$head" ] && git rev-parse --verify --quiet "$head" >/dev/null 2>&1; then echo "$head"; return; fi
    if git rev-parse --verify --quiet refs/remotes/origin/main >/dev/null 2>&1; then echo refs/remotes/origin/main; else echo refs/heads/main; fi
}

# migration_base_ref — the base guard-migrations.sh compares with: base_ref, except on a /autopilot:seed-bugs run's branch
# (backlog #0-172), where it is the run's base, main with the merged change reverted. A migration the change added is
# new there, as it was on the change's own branch, so the seeder can plant in it with Edit (against origin/main, where
# every migration of a merged change is, P-19 was refused). Only this guard reads it: base_ref stays main's (or the
# lock's) for every other check, factory_scripts_intact above all (architecture review round 1 of #0-172). The lock
# comes first: seed-branch.sh refuses to start while an autopilot run holds it, and during a run a record an agent
# wrote itself changes nothing. A record that cannot be read, or names a commit
# that does not exist, is ignored (base_ref, the stricter answer); write-scope.sh --seed refuses on it.
migration_base_ref() {
    local dir seed
    dir=$(state_dir) || dir=/nonexistent
    if [ ! -f "$dir/LOCK" ] && seed=$(seed_record) && [ -n "$seed" ]; then echo "${seed%% *}"; return; fi
    base_ref
}

# base_config — the product's configuration (.factory/autopilot.json) as base_ref records it, validated by
# _config.sh's config_load (the one validator, backlog #0-344): sets AUTOPILOT_CONFIG and returns 0, or names the
# reasons on stderr and returns 1. Never the working tree's file, which an agent's branch could change: the rule of
# base_ref and of the scripts' runs (backlog #0-346 step 4a.2b, the owner: read at every call that needs it, from the
# base). Read by guard-git-push.sh (baseBranch), webfetch-allowlist.sh (verifierDomains) and profile-hook.sh (profile).
# Returns 3, nothing read, when the base itself does not exist (a clone without main or origin). profile-hook.sh lets
# the owner's session through with a warning on any failure here, 1 or 3 (FAC-S04, ADR-0070's amendment); the other
# callers guard the autopilot's session only and refuse on both.
base_config() {
    local here base
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || return 1
    # shellcheck source=plugins/autopilot/scripts/_config.sh
    . "$here/../scripts/_config.sh" || { echo "cannot load the plugin's _config.sh" >&2; return 1; }
    base=$(base_ref)
    git rev-parse --verify --quiet "$base^{commit}" >/dev/null 2>&1 || { echo "base $base not found" >&2; return 3; }
    config_load "$base"
}

# run_branch — the feature branch the workflow recorded for this run's item: the third field of the lock (state_dir's LOCK)
# (`<runId> <sha> <branch>`, written by plugins/autopilot/scripts/state.sh branch, backlog #0-131). Nothing outside a run,
# or before the workflow recorded it. Like the sha, it is written by a factory script, which only factory-ops runs
# (guard-factory-scripts.sh), and the autopilot refuses an agent's writes to the lock itself (its denies, and
# guard-protected-bash.sh, git's --output included), except code run through the build (#0-116) and a command shaped
# past the shell guard's text match (#0-167). Returns 2 when the lock exists but cannot be read.
run_branch() {
    local dir lock
    dir=$(state_dir) || return 0
    lock="$dir/LOCK"
    [ -f "$lock" ] || return 0
    [ -r "$lock" ] || return 2
    awk 'NR == 1 { print $3 }' "$lock" || return 2
}

# The factory's own scripts must be exactly what the base branch has: the item branch is untrusted code,
# and a gate that the branch can rewrite is no gate. Prints a reason and returns 1 when they differ. The plugin's
# directory too (backlog #0-345): the gate runs its profile's scripts (plugins/autopilot/profiles/<profile>/).
# Its twin: plugins/autopilot/scripts/resume-item.sh makes the same comparison on a branch before it is checked out (backlog
# #0-253, so a resume never switches to a branch this guard would refuse): change both together. resume-item.sh also
# compares .ai/rules/, .claude/ and CLAUDE.md outside its agent-editable blocks (backlog #0-398), which this does not:
# during a run no agent can change them (the path gate stops it), so they differ from the base only on a resumed
# branch, which it refuses before the switch, and comparing them here would cost every factory script's call.
factory_scripts_intact() {
    local base; base=$(base_ref)
    git rev-parse --verify --quiet "$base" >/dev/null 2>&1 || { echo "base ref $base not found"; return 1; }
    # The whole of plugins/: the plugin's scripts (scripts/factory/ before backlog #0-346), its profiles (#0-345), its
    # hooks, and the marketplace that says where the plugin loads from (review round 1 of #0-346).
    if ! git diff --quiet "$base" -- plugins 2>/dev/null; then echo "plugins differs from $base"; return 1; fi
    if [ -n "$(git ls-files --others --exclude-standard -- plugins 2>/dev/null)" ]; then echo "untracked files in plugins"; return 1; fi
    return 0
}

# Every hook that sources this file refuses a plugin that is not this repository's (backlog #0-346).
plugin_root_checked
