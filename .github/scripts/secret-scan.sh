#!/usr/bin/env bash
# ============================================================
# Scans the commits of a range for secrets with betterleaks (backlog #0-109, ADR-0036), or the staged change before
# it is committed (backlog #0-156, ADR-0075).
#
# A copy of profitbuild/incident-platform's .github/scripts/secret-scan.sh (backlog #0-268 there): the backlog items
# and ADRs named here, messages included, are that repository's. ci.yml's `Secret Scan` job runs it here, on the
# commits of a pull request or a push to main, as incident-platform's does. Stage T of its ADR-0055 makes one template
# of it; until then a change to either copy is made to both, and incident-platform's CI fails when the two differ
# beyond this paragraph.
#
#   secret-scan.sh <betterleaks binary> <from> <to>
#   secret-scan.sh <betterleaks binary> --staged     what `git commit` would record now (the pre-commit hook's)
#
# Scans what every commit in <from>..<to> adds (`git log -p -m`), not the tree at <to>: a secret added in
# one commit of a pull request and deleted in the next is in neither tree, but the merge commit keeps both
# commits in main's history, public for good, and the commit that added it is scanned. `-m` gives a merge
# commit its diff against each parent: without it `git log -p` shows none, and a secret written while
# resolving a conflict (and deleted later) passed unseen (security review of #0-109; a case of the tests).
# The same finding can then be reported once per parent. ci.yml's secret-scan job passes the pull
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
# Findings are redacted: one ::error annotation each (rule, file, line, commit), never the value.
# Exit status (backlog #0-156): 0 nothing found; 1 the range brings something to fix (a finding, a bare allow
# marker, a config or an ignore file at the root); 2 the range could not be scanned (usage, a scanner that is
# missing or fails, a range end that is no commit, an all-zero <from>: a new branch or a force-push, no range).
# CI fails on both, and so do the pre-commit hook, the autopilot's test gate and its push guard. --staged reads the
# same rules, root files and allow markers, on `git diff --cached` (betterleaks `git --pre-commit --staged`). Validation
# against live APIs is off unless --validation is given, and this script never gives it: it would send what it
# finds to the provider.
# Needs git and jq. Run from the repository root. Tests: test-secret-scan.sh.
# ============================================================
set -euo pipefail

usage() { echo "usage: $0 <betterleaks binary> <from> <to> | <betterleaks binary> --staged" >&2; exit 2; }
staged=false
if [ $# -eq 2 ] && [ "$2" = --staged ]; then staged=true; scanner=$1 from="" to=""
elif [ $# -eq 3 ] && [ "$2" != --staged ] && [ "$3" != --staged ]; then scanner=$1 from=$2 to=$3
else usage; fi

[ -x "$scanner" ] || { echo "::error::$scanner is not an executable betterleaks (backlog #0-109)"; exit 2; }
if [ "$staged" = false ]; then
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

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/no-ignore-file"
report=$work/report.json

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
