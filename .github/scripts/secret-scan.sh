#!/usr/bin/env bash
# ============================================================
# Scans the commits of a range for secrets with betterleaks (backlog #0-109, ADR-0036), the staged change before
# it is committed (backlog #0-156, ADR-0075), or a text about to be published (backlog #0-436).
#
# A copy of profitbuild/incident-platform's .github/scripts/secret-scan.sh (backlog #0-268 there): the backlog items
# and ADRs named here, messages included, are that repository's. ci.yml's `Secret Scan` job runs it here, on the
# commits of a pull request or a push to main, as incident-platform's does. Stage T of its ADR-0055 makes one template
# of it; until then a change to either copy is made to both, and incident-platform's CI fails when the two differ
# beyond this paragraph.
#
#   secret-scan.sh <betterleaks binary> <from> <to>
#   secret-scan.sh <betterleaks binary> --staged     what `git commit` would record now (the pre-commit hook's)
#   secret-scan.sh <betterleaks binary> --text       the text on stdin: a pull request's title and body
#
# Scans what every commit in <from>..<to> adds (`git log -p -m`), not the tree at <to>: a secret added in
# one commit of a pull request and deleted in the next is in neither tree, but the merge commit keeps both
# commits in main's history, public for good, and the commit that added it is scanned. `-m` gives a merge
# commit its diff against each parent: without it `git log -p` shows none, and a secret written while
# resolving a conflict (and deleted later) passed unseen (security review of #0-109; a case of the tests).
# The same finding can then be reported once per parent.
# Every commit's message is scanned too, a merge's included (backlog #0-436): `betterleaks git` reads what the commits add
# to files and no message, so a token in one passed, and a message is as public as a file. Each message is scanned on its
# own, so a finding names its commit and the line of the message. ci.yml's secret-scan job passes the pull
# request's base and head, or a push's before and after. The rules are betterleaks' own defaults, generic
# passwords and keys included (what GitHub's push protection does not see: the JWT secret, the AES keys,
# the database passwords), and nothing in the repository can change them:
#   - a .betterleaks.toml or .gitleaks.toml at the root, which betterleaks would read in place of its
#     defaults, fails the scan: a pull request could otherwise switch a rule off in the change it
#     scans. The config variables (BETTERLEAKS_CONFIG[_TOML], GITLEAKS_CONFIG[_TOML]) are unset here;
#   - an ignore file at the root (.betterleaksignore or .gitleaksignore, findings by fingerprint) fails it
#     too: betterleaks reads the root's even when --gitleaks-ignore-path names another directory (found by
#     test-secret-scan.sh); that flag names an empty one, so no other is read either.
# A finding that is no secret (a test's fixed password, a placeholder) is allowed on its own line,
# with `gitleaks:allow: <reason>` (or `betterleaks:allow: <reason>`) in the same comment, where the reviewer
# sees both. A line allowed in one commit and deleted in a later one is in no final diff, so every commit
# of the range that adds or removes an allow comment gets a ::warning naming it and the file (not the
# line, which may hold the secret): the reviewer sees each one in the checks. The commits already on main
# were reviewed once, when this check was added (ADR-0036).
# The reason is required (backlog #0-156, ADR-0075): betterleaks passes any line holding the marker, so a marker
# alone hid whatever its line held with nothing for the reviewer to weigh. A line the range adds with
# the marker not followed by `: ` and a reason fails, named by commit and file (not the line); what the reason
# says is the reviewer's to judge, as #0-149's `# not-a-download: <why>`.
# In a message and in --text the marker allows nothing (#0-436): a text has no line of code whose comment a reviewer would
# read, and a sentence that looks like a secret is written another way.
# Findings are redacted: one ::error annotation each (rule, file, line, commit), never the value.
# Exit status (backlog #0-156): 0 nothing found; 1 the range brings something to fix (a finding, a bare allow
# marker, a config or an ignore file at the root); 2 the range could not be scanned (usage, an empty --text, a scanner that is
# missing or fails, a range end that is no commit, an all-zero <from>: a new branch or a force-push, no range).
# CI fails on both, and so do the pre-commit hook, the autopilot's test gate and its push guard. --staged reads the
# same rules, root files and allow markers, on `git diff --cached` (betterleaks `git --pre-commit --staged`). Validation
# against live APIs is off unless --validation is given, and this script never gives it: it would send what it
# finds to the provider.
# Needs git and jq. Run from the repository root. Tests: test-secret-scan.sh.
# ============================================================
set -euo pipefail

usage() { echo "usage: $0 <betterleaks binary> <from> <to> | <betterleaks binary> --staged | <betterleaks binary> --text < <file>" >&2; exit 2; }
staged=false text=false
case "$#:${2:-}:${3:-}" in
    2:--staged:) staged=true; scanner=$1 from="" to="" ;;
    2:--text:) text=true; scanner=$1 from="" to="" ;;
    3:--*|3:*:--*) usage ;;
    3:*) scanner=$1 from=$2 to=$3 ;;
    *) usage ;;
esac

[ -x "$scanner" ] || { echo "::error::$scanner is not an executable betterleaks (backlog #0-109)"; exit 2; }
if [ "$staged" = false ] && [ "$text" = false ]; then
    if [[ "$from" =~ ^0+$ ]]; then
        echo "::error::no range to scan: the push has no previous commit (a new branch or a force-push); the ruleset of main allows neither (backlog #0-109)"
        exit 2
    fi
    for end in "$from" "$to"; do
        if ! git rev-parse --quiet --verify "$end^{commit}" >/dev/null; then
            echo "::error::$end is not a commit of this clone (fetch the full history: fetch-depth 0) (backlog #0-109)"
            exit 2
        fi
    done
fi
for config in .betterleaks.toml .gitleaks.toml; do
    if [ -e "$config" ]; then
        echo "::error file=$config::$config would replace the scanner's default rules; a finding that is no secret is allowed on its line with gitleaks:allow: <reason> (backlog #0-109, ADR-0036)"
        exit 1
    fi
done
for ignore in .betterleaksignore .gitleaksignore; do
    if [ -e "$ignore" ]; then
        echo "::error file=$ignore::$ignore would hide findings by fingerprint, out of the reviewer's sight; a finding that is no secret is allowed on its line with gitleaks:allow: <reason> (backlog #0-109, ADR-0036)"
        exit 1
    fi
done
unset BETTERLEAKS_CONFIG BETTERLEAKS_CONFIG_TOML GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
# A local `git replace` shows another object in a commit's place, and a push sends the real one (#0-436).
export GIT_NO_REPLACE_OBJECTS=1

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/no-ignore-file"
report=$work/report.json

# scan_text <file> <where> — scans a text that is no file of a commit (a commit's message, a pull request's title and body).
# Returns 1 on a finding, each one an ::error with its rule and its line in the text, never the value; a scanner that
# fails ends the script with 2. --ignore-gitleaks-allow: no marker counts here (the header says why).
# The scanner gets the text after TEXT_PAD empty lines, taken off the line it reports (the challenge of #0-436):
# `betterleaks stdin` guesses a file's type from its first bytes and skips one it takes for a binary, as clean, so a title
# beginning with `MZ` or `%PDF`, or with `ustar` at byte 257, was not scanned at all. More than 257 lines, or the padding
# only moves the `ustar` that counts to an earlier byte of the text.
TEXT_PAD=512
scan_text() {
    local rc=0
    { printf "%${TEXT_PAD}s" '' | tr ' ' '\n'; cat "$1"; } >"$work/padded" || { echo "::error::cannot write the text to scan (backlog #0-436)"; exit 2; }
    "$scanner" stdin --ignore-gitleaks-allow --gitleaks-ignore-path "$work/no-ignore-file" \
        --redact --no-banner --no-color --log-level warn \
        --report-format json --report-path "$report" --exit-code 3 <"$work/padded" || rc=$?
    case "$rc" in
        0) return 0 ;;
        3)
            jq -r --arg where "$2" --argjson pad "$TEXT_PAD" '.[] | "::error::\(.RuleID) in \($where), line \(.StartLine - $pad): a secret, or what looks like one. A real one is rotated now if it ever left this machine; either way write the text without it: an allow comment does not count here (backlog #0-436)"' "$report"
            return 1
            ;;
        *)
            echo "::error::betterleaks failed (exit $rc) on $2 (backlog #0-436)"
            exit 2
            ;;
    esac
}

if [ "$text" = true ]; then
    cat >"$work/text"
    # Nothing on stdin is a broken pipe or a wrong file, not a clean text.
    if ! grep -q '[^[:space:]]' "$work/text"; then
        echo "::error::no text to scan on stdin (backlog #0-436)"
        exit 2
    fi
    scan_text "$work/text" "the text" || exit 1
    echo "No secret in the text."
    exit 0
fi

# Every allow comment the range adds or removes (-G matches either), by commit and file (a range only: the staged
# change is warned about in CI, once it is a commit). `leaks.allow` matches both spellings in a basic regular
# expression, which is what -G reads (no alternation on BSD's). Its `.` stands for the colon so that this line is no
# marker without a reason itself (#0-156). A commit's
# line starts with a tab, which no path line can: git quotes a path holding a control character (a file
# named `C 0` was taken for a commit line before, security review of #0-109).
[ "$staged" = true ] || git log -m --format='%x09%H' --name-only -G'leaks.allow' "$from..$to" -- \
    | awk '/^\t[0-9a-f]+$/ { c = substr($0, 2, 12); next } NF { print c "\t" $0 }' | sort -u \
    | while IFS=$'\t' read -r commit file; do
        # The marker is named with its colon and a reason's place: written bare, this line was itself a marker without a
        # reason, and the scan refused its own script in a range that adds it whole (incident-platform #0-351 AC6).
        echo "::warning file=$file::commit $commit adds or removes an allow comment (gitleaks:allow: <reason>) in $file: read the line and its reason in that commit (backlog #0-109)"
    done

# Every line the range (or the staged change) adds with an allow marker and no reason (backlog #0-156), by commit and
# file. The patch's headers (`diff --git` to the first `@@`) are skipped, so an added line whose text starts with `++`
# is not taken for a `+++` header; the commit line starts with a tab, as above. `[[:space:]]` is POSIX awk's, BSD's
# too. The -G pattern's `.` stands for the colon so that this line, added with #0-156, is no marker without a reason.
if [ "$staged" = true ]; then
    patch=$(git diff --cached --no-color --unified=0)
    where="the staged change"
else
    patch=$(git log -m -p --no-color --unified=0 --format='%x09%H' -G'leaks.allow' "$from..$to" --)
    where="commit"
fi
bare=$(printf '%s\n' "$patch" \
    | awk '/^\t[0-9a-f]+$/ { c = substr($0, 2, 12); hdr = 0; next }
           /^diff --git / { hdr = 1; next }
           hdr && /^\+\+\+ / { f = substr($0, 5); sub(/^b\//, "", f); next }
           /^@@/ { hdr = 0; next }
           !hdr && /^\+/ && /leaks:allow/ && !/leaks:allow:[[:space:]]*[^[:space:]]/ { print (c == "" ? "-" : c) "\t" f }' | sort -u)
if [ -n "$bare" ]; then
    # `-` stands for no commit (the staged change): read would drop an empty first field, a tab being whitespace to IFS.
    while IFS=$'\t' read -r commit file; do
        if [ "$commit" = - ]; then by=$where; else by="commit $commit"; fi
        echo "::error file=$file::$by adds a gitleaks:allow comment without its reason: write it as gitleaks:allow: <why this is no secret> (backlog #0-156)"
    done <<<"$bare"
fi

# The messages of the range's commits (#0-436). The list is read first, so a git that fails is no empty range. A message is
# the commit object's own bytes, after its headers (the first empty line; a header's own empty line starts with a space):
# `git log` converts it from the encoding its header names, so a commit that says IBM037 showed the scanner other characters
# than it holds, and its token passed. LC_ALL=C: BSD's sed stops at a byte that is no UTF-8. Not seen, knowingly: a token
# written on purpose in such an encoding's own bytes (EBCDIC, UTF-7); this scan is for a secret let out by mistake.
messages=0
if [ "$staged" = false ]; then
    git rev-list "$from..$to" -- >"$work/commits" || { echo "::error::git cannot list the commits of $from..$to (backlog #0-436)"; exit 2; }
    while read -r commit; do
        git cat-file commit "$commit" | LC_ALL=C sed '1,/^$/d' >"$work/text" || { echo "::error::git cannot read the message of commit $commit (backlog #0-436)"; exit 2; }
        scan_text "$work/text" "the message of commit ${commit:0:12}" || messages=$((messages + 1))
    done <"$work/commits"
fi

# --exit-code 3 for findings, so any other non-zero exit is the scanner failing, not a finding.
rc=0
if [ "$staged" = true ]; then
    target=(--pre-commit --staged)
    scope="the staged change"
else
    target=(--log-opts="-m $from..$to")
    scope="the $(git rev-list --count "$from..$to") commit(s) of $from..$to"
fi
"$scanner" git . "${target[@]}" --gitleaks-ignore-path "$work/no-ignore-file" \
    --redact --no-banner --no-color --log-level warn \
    --report-format json --report-path "$report" --exit-code 3 || rc=$?
case "$rc" in
    0)
        if [ -n "$bare" ]; then
            echo "No secret in $scope, but $(wc -l <<<"$bare" | tr -d ' ') allow comment(s) without a reason."
            exit 1
        fi
        if [ "$messages" -gt 0 ]; then
            echo "No secret in the files of $scope, but one in the message of $messages commit(s)."
            exit 1
        fi
        echo "No secret in $scope."
        ;;
    3)
        jq -r --arg where "$where" '.[] | "::error file=\(.File),line=\(.StartLine)::\(.RuleID) in \(if .Commit == "" then $where else "commit " + .Commit[0:12] end): a secret, or what looks like one. A real one is rotated now (once pushed, the branch is public); one that is not is allowed on its line with gitleaks:allow: <reason> (backlog #0-109)"' "$report"
        echo "$(jq length "$report") finding(s) in $scope."
        exit 1
        ;;
    *)
        echo "::error::betterleaks failed (exit $rc) (backlog #0-109)"
        exit 2
        ;;
esac
