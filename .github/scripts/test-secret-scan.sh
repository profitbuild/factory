#!/usr/bin/env bash
# ============================================================
# Tests .github/scripts/secret-scan.sh (backlog #0-109): one temporary git repository per case, a base
# commit and the case's commits on top, and the script run on base..HEAD with the real betterleaks. Every
# failing case names the message it must give, so a case cannot pass on another refusal.
#
# A copy of profitbuild/incident-platform's .github/scripts/test-secret-scan.sh (backlog #0-268 there): the backlog
# items named here are that repository's. ci.yml's `Secret Scan` job runs it before the scan, with the same pinned
# betterleaks. Stage T of its ADR-0055 makes one template of it; until then a change to either copy is made to both,
# and incident-platform's CI fails when the two differ beyond this paragraph.
#
# The secret is a GitHub token betterleaks' default rule matches, built at run time from two halves: this
# file holds no string the scanner (or GitHub's push protection) would take for one.
#
# Needs the betterleaks the script runs: BETTERLEAKS=<path> (CI: secret-scan, the pinned one). Locally:
#   BETTERLEAKS=<path to betterleaks> .github/scripts/test-secret-scan.sh
# ============================================================
set -euo pipefail

BETTERLEAKS=${BETTERLEAKS:?BETTERLEAKS must name the betterleaks binary the script runs}
SCRIPT="$(cd "$(dirname "$0")" && pwd)/secret-scan.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
passed=0
n=0
dir=""
TOKEN="ghp_Zq7mT2vLx9Rk4Nw8""Hc3Bf6Yd1Sa5Pe0Ju2Gi" # gitleaks:allow: made up, never issued by GitHub (the cases need a match)
# The two markers without a reason, built at run time too (backlog #0-156): written whole, the lines of this file that
# add them would be bare markers themselves, which secret-scan.sh refuses in the range it scans.
GL="gitleaks"":allow"
BL="betterleaks"":allow"

ok()   { echo "  ok: $1"; passed=$((passed+1)); }
fail() { echo "::error::$1"; failures=$((failures+1)); }

# fresh: a new repository with one clean commit; BASE is that commit.
fresh() {
    n=$((n+1)); dir="$WORK/case$n"
    mkdir -p "$dir"
    git -C "$dir" init -q
    git -C "$dir" config user.email test@example.com
    git -C "$dir" config user.name test
    echo "base" > "$dir/README"
    git -C "$dir" add README
    git -C "$dir" commit -qm base
    BASE=$(git -C "$dir" rev-parse HEAD)
}
# commit <file> <content> — writes the file (an empty content deletes it) and commits.
commit() {
    if [ -z "$2" ]; then git -C "$dir" rm -q "$1"; else printf '%s\n' "$2" > "$dir/$1"; git -C "$dir" add "$1"; fi
    git -C "$dir" commit -qm "change $1"
}
# expect <name> <0|1|2> <text the output must contain> [<from>] — runs the script on <from> (default BASE)..HEAD;
# the exit status must be <want> exactly: 1 is what the range brings, 2 a range that could not be scanned (#0-156).
expect() {
    local name=$1 want=$2 text=$3 from=${4:-$BASE} out rc=0
    out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" "$from" HEAD 2>&1) || rc=$?
    if [ "$want" = 0 ] && [ "$rc" -ne 0 ]; then fail "$name: refused: $out"; return; fi
    if [ "$want" != 0 ] && [ "$rc" -eq 0 ]; then fail "$name: accepted: $out"; return; fi
    if [ "$rc" != "$want" ]; then fail "$name: exit $rc, not $want: $out"; return; fi
    case "$out" in *"$text"*) ;; *) fail "$name: output does not contain '$text': $out"; return ;; esac
    case "$out" in *"$TOKEN"*) fail "$name: the output carries the secret: $out"; return ;; esac
    ok "$name"
}

echo "secret-scan.sh: what the range adds"
fresh; commit app.txt "nothing secret here"
expect "a clean range" 0 "No secret in the 1 commit(s)"
fresh; commit config.txt "token = $TOKEN"
expect "a secret added in the range, redacted, with its file and line" 1 "::error file=config.txt,line=1::github-pat in commit"
fresh; commit config.txt "token = $TOKEN"; commit config.txt ""
expect "a secret added and deleted in the range (in no tree)" 1 "github-pat in commit"
fresh; commit config.txt "token = $TOKEN"; BASE=$(git -C "$dir" rev-parse HEAD); commit app.txt "unrelated"
expect "a secret before the range is not this range's" 0 "No secret in the 1 commit(s)"
fresh; commit fixture.txt "token = $TOKEN # gitleaks:allow: a test fixture, revoked"
expect "a finding allowed on its line" 0 "No secret"
expect "an allowed line is named in a warning" 0 "::warning file=fixture.txt::commit"
fresh; commit fixture.txt "token = $TOKEN # betterleaks:allow: a test fixture"
expect "a finding allowed with betterleaks:allow, named in a warning" 0 "::warning file=fixture.txt::commit"
fresh; commit fixture.txt "token = $TOKEN # gitleaks:allow: a test fixture"; commit fixture.txt ""
expect "an allowed line deleted later is still named (it is in no final diff)" 0 "::warning file=fixture.txt::commit"
fresh; commit "C 0" "token = $TOKEN # gitleaks:allow: a test fixture"
expect "an allowed line in a file named like a commit line is named" 0 "::warning file=C 0::commit"
fresh; commit app.txt "nothing secret here"
out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" "$BASE" HEAD 2>&1) || true
case "$out" in *"::warning"*) fail "a range without an allow comment warns: $out" ;; *) ok "a range without an allow comment warns nothing" ;; esac

echo "secret-scan.sh: an allow comment carries its reason (backlog #0-156)"
fresh; commit fixture.txt "token = $TOKEN # $GL"
expect "a gitleaks marker without its reason" 1 "::error file=fixture.txt::commit"
expect "a gitleaks marker without its reason is named as such" 1 "without its reason"
fresh; commit fixture.txt "token = $TOKEN # $BL"
expect "a betterleaks marker without its reason" 1 "without its reason"
fresh; commit fixture.txt "token = $TOKEN # $GL:   "
expect "a marker with an empty reason" 1 "without its reason"
fresh; commit app.txt "see $GL"
expect "a bare marker on a line with no finding" 1 "without its reason"
# The scan's own script, added whole by a product (incident-platform #0-351 AC6): it names the marker in its comments
# and messages, and every one of them must carry its colon and a reason's place, or the scan refuses itself.
fresh; commit secret-scan.sh "$(cat "$SCRIPT")"
expect "the scan's own script, added whole, is no marker without a reason" 0 "No secret"
fresh; commit fixture.txt "x = 1 // gitleaks:allow: a fixture"; commit fixture.txt "x = 2"
expect "a line with its reason replaced by one without a marker" 0 "No secret"
fresh; commit fixture.txt "x = 1 // $GL"; BASE=$(git -C "$dir" rev-parse HEAD); commit fixture.txt ""
expect "a bare marker removed in the range is not one it adds" 0 "No secret"
fresh; commit fixture.txt "++i; // $GL"
expect "an added line starting with ++ is not taken for a header" 1 "::error file=fixture.txt::commit"
fresh; commit "C 0" "token = $TOKEN # $GL"
expect "a bare marker in a file named like a commit line" 1 "::error file=C 0::commit"
fresh; commit config.txt "token = $TOKEN"; commit fixture.txt "x # $GL"
expect "a finding and a bare marker are both reported" 1 "github-pat in commit"
expect "a bare marker is reported beside a finding" 1 "without its reason"

echo "secret-scan.sh --staged: what git commit would record (backlog #0-156)"
# expect_staged <name> <0|1|2> <text> — runs the script on the case's staged change
expect_staged() {
    local name=$1 want=$2 text=$3 out rc=0
    out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" --staged 2>&1) || rc=$?
    if [ "$rc" != "$want" ]; then fail "$name: exit $rc, not $want: $out"; return; fi
    case "$out" in *"$text"*) ;; *) fail "$name: output does not contain '$text': $out"; return ;; esac
    case "$out" in *"$TOKEN"*) fail "$name: the output carries the secret: $out"; return ;; esac
    ok "$name"
}
# stage <file> <content> — writes the file and stages it, without committing
stage() { printf '%s\n' "$2" > "$dir/$1"; git -C "$dir" add "$1"; }
fresh; stage app.txt "nothing secret here"
expect_staged "a clean staged change" 0 "No secret in the staged change"
fresh; stage config.txt "token = $TOKEN"
expect_staged "a secret staged, redacted, with its file and line" 1 "::error file=config.txt,line=1::github-pat in the staged change"
fresh; printf 'token = %s\n' "$TOKEN" > "$dir/config.txt"; stage app.txt "x"
expect_staged "a secret in the working tree but not staged is not the commit's" 0 "No secret in the staged change"
fresh; commit config.txt "token = $TOKEN"; stage app.txt "x"
expect_staged "a secret already committed is not the staged change's" 0 "No secret in the staged change"
fresh; stage fixture.txt "token = $TOKEN # gitleaks:allow: a test fixture"
expect_staged "a staged finding allowed with its reason" 0 "No secret in the staged change"
fresh; stage fixture.txt "token = $TOKEN # $GL"
expect_staged "a staged marker without its reason" 1 "::error file=fixture.txt::the staged change adds a $GL comment without its reason"
fresh; stage .gitleaks.toml "[allowlist]"
expect_staged "a staged .gitleaks.toml at the root" 1 "::error file=.gitleaks.toml::.gitleaks.toml would replace"
out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" --staged extra 2>&1) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"usage:"* ]]; then ok "--staged takes nothing more"; else fail "--staged with an extra argument: $out"; fi

echo "secret-scan.sh: the commits' messages (backlog #0-436)"
# say <message> — commits a clean change with this message
say() { echo "$n $RANDOM" >> "$dir/app.txt"; git -C "$dir" add app.txt; git -C "$dir" commit -qm "$1"; }
fresh; say "fix: x

Why: the token $TOKEN was wrong."
expect "a secret in a message, redacted, with its commit and line" 1 "::error::github-pat in the message of commit $(git -C "$dir" rev-parse --short=12 HEAD), line 3"
expect "a secret in a message alone: the last line says the files are clean" 1 "No secret in the files of the 1 commit(s)"
fresh; say "fix: x

Why: the token was wrong."
expect "the same message without the secret" 0 "No secret in the 1 commit(s)"
fresh; say "fix: the token $TOKEN"; said=$(git -C "$dir" rev-parse --short=12 HEAD); say "fix: y"
expect "a secret in an earlier commit's subject names that commit" 1 "in the message of commit $said, line 1"
fresh; say "fix: x

token = $TOKEN gitleaks:allow: a test fixture"
expect "an allow marker in a message allows nothing" 1 "github-pat in the message of commit"
fresh; say "fix: x

token = $TOKEN betterleaks:allow: a test fixture"
expect "nor does the marker's other spelling" 1 "github-pat in the message of commit"
fresh; say "fix: the token $TOKEN"; BASE=$(git -C "$dir" rev-parse HEAD); say "fix: y"
expect "a message before the range is not this range's" 0 "No secret in the 1 commit(s)"
fresh; git -C "$dir" switch -qc side; say "fix: side"; git -C "$dir" switch -q -
git -C "$dir" merge -q --no-ff -m "Merge side

token $TOKEN" side
expect "a secret in a merge commit's message (GitHub writes the pull request's title there)" 1 "in the message of commit $(git -C "$dir" rev-parse --short=12 HEAD), line 3"
fresh; echo x >> "$dir/app.txt"; git -C "$dir" add app.txt
git -C "$dir" -c i18n.commitEncoding=IBM037 commit -qm "fix: x

token $TOKEN" 2>/dev/null
[ "$(git -C "$dir" cat-file commit HEAD | grep -c '^encoding IBM037$')" = 1 ] || fail "no encoding header: the case below would test nothing"
expect "a secret in a message whose commit names another encoding" 1 "github-pat in the message of commit $(git -C "$dir" rev-parse --short=12 HEAD), line 3"
fresh; say "$(printf 'fix: \xff\xfe no UTF-8\n\ntoken %s' "$TOKEN")" 2>/dev/null
expect "a secret in a message that is no UTF-8" 1 "github-pat in the message of commit"
fresh; say "MZ header check

token $TOKEN"
expect "a message that begins like a binary file is scanned" 1 "github-pat in the message of commit $(git -C "$dir" rev-parse --short=12 HEAD), line 3"
fresh; say "fix: the token $TOKEN"; real=$(git -C "$dir" rev-parse HEAD)
git -C "$dir" replace "$real" "$(git -C "$dir" commit-tree -p "$BASE" -m clean "HEAD^{tree}")"
[ "$(git -C "$dir" log -1 --format=%s "$real")" = clean ] || fail "the commit is not replaced: the case below would test nothing"
expect "a message hidden by git replace is scanned as a push would send it" 1 "github-pat in the message of commit ${real:0:12}"
fresh; say "fix: the token $TOKEN"; commit config.txt "token = $TOKEN"
expect "a secret in a message and one in a file: the message is reported" 1 "github-pat in the message of commit"
expect "a secret in a message and one in a file: the file is reported" 1 "::error file=config.txt,line=1::github-pat in commit"

echo "secret-scan.sh --text: a text before it is published (backlog #0-436)"
# expect_text <name> <0|1|2> <text the output must contain> <stdin> — runs the script on the text
expect_text() {
    local name=$1 want=$2 text=$3 out rc=0
    out=$(cd "$dir" && printf '%s' "$4" | "$SCRIPT" "$BETTERLEAKS" --text 2>&1) || rc=$?
    if [ "$rc" != "$want" ]; then fail "$name: exit $rc, not $want: $out"; return; fi
    case "$out" in *"$text"*) ;; *) fail "$name: output does not contain '$text': $out"; return ;; esac
    case "$out" in *"$TOKEN"*) fail "$name: the output carries the secret: $out"; return ;; esac
    ok "$name"
}
fresh
expect_text "a clean title and body" 0 "No secret in the text." "fix(x): a title

## Summary
- the token was wrong"
expect_text "a secret in the title, redacted" 1 "::error::github-pat in the text, line 1" "fix(x): $TOKEN

## Summary"
expect_text "a secret on the last line, with no newline after it" 1 "::error::github-pat in the text, line 3" "fix(x): a title

token $TOKEN"
expect_text "an allow marker in a text allows nothing" 1 "github-pat in the text" "token = $TOKEN # gitleaks:allow: a test fixture"
expect_text "nor does the marker's other spelling in a text" 1 "github-pat in the text" "token = $TOKEN # betterleaks:allow: a test fixture"
# What the scanner takes for a binary file by its first bytes and skips, as clean.
for start in MZ %PDF BZh SQLi '!<arch>' '{\rtf'; do
    expect_text "a text that begins with $start is scanned" 1 "::error::github-pat in the text, line 3" "$start a title

token $TOKEN"
done
# A tar's mark is `ustar` at byte 257. At 256 and at 0 it counts once the padding is 1 or 257 lines: too short.
for at in 257 256 0; do
    expect_text "a text with ustar at byte $at is scanned" 1 "::error::github-pat in the text, line 2" "$(printf "%${at}s" '' | tr ' ' x)ustar
token $TOKEN"
done
expect_text "no text at all is no clean text" 2 "no text to scan" ""
expect_text "white space alone is no clean text" 2 "no text to scan" "
  "
commit .gitleaks.toml "[allowlist]
regexes = ['''.*''']"
expect_text "a .gitleaks.toml at the root" 1 "::error file=.gitleaks.toml::.gitleaks.toml would replace" "token $TOKEN"
out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" --text extra 2>&1 </dev/null) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"usage:"* ]]; then ok "--text takes nothing more"; else fail "--text with an extra argument: $out"; fi
for option in --staged --text; do
    out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" "$BASE" "$option" 2>&1 </dev/null) && rc=0 || rc=$?
    if [ "$rc" -eq 2 ] && [[ "$out" == *"usage:"* ]]; then ok "$option is no end of a range"; else fail "$option as the end of a range: $out"; fi
done

echo "secret-scan.sh: merge commits"
fresh; git -C "$dir" switch -qc side; commit README "side"; git -C "$dir" switch -q -
commit README "main side"; git -C "$dir" merge -q side >/dev/null 2>&1 || true
printf 'token = %s\n' "$TOKEN" > "$dir/README"; git -C "$dir" commit -qam "merge, the conflict resolved"
commit README "clean again"
expect "a secret written in a merge's conflict resolution, deleted later" 1 "github-pat in commit"
fresh; git -C "$dir" switch -qc side; commit README "side"; git -C "$dir" switch -q -
commit README "main side"; git -C "$dir" merge -q side >/dev/null 2>&1 || true
printf 'token = %s # gitleaks:allow: a test fixture\n' "$TOKEN" > "$dir/README"; git -C "$dir" commit -qam "merge, the conflict resolved"
merge=$(git -C "$dir" rev-parse HEAD); commit README "clean again"
expect "an allow comment written in a merge's conflict resolution names the merge" 0 "::warning file=README::commit ${merge:0:12}"

echo "secret-scan.sh: nothing in the repository changes the rules"
fresh; commit .gitleaks.toml "[allowlist]
paths = ['''.*''']"; commit config.txt "token = $TOKEN"
expect "a .gitleaks.toml at the root" 1 "::error file=.gitleaks.toml::.gitleaks.toml would replace"
fresh; commit .betterleaks.toml "[allowlist]
paths = ['''.*''']"
expect "a .betterleaks.toml at the root" 1 "::error file=.betterleaks.toml::.betterleaks.toml would replace"
fresh; commit config.txt "token = $TOKEN"
fp=$(cd "$dir" && "$BETTERLEAKS" git . --log-opts="$BASE..HEAD" --no-banner --log-level error --report-format json --report-path - 2>/dev/null | jq -r '.[0].Fingerprint' || true)
[ -n "$fp" ] && [ "$fp" != null ] || fail "no fingerprint to ignore: the case below would test nothing"
commit .gitleaksignore "$fp"
expect "a .gitleaksignore at the root" 1 "::error file=.gitleaksignore::.gitleaksignore would hide findings"
commit .gitleaksignore ""; commit .betterleaksignore "$fp"
expect "a .betterleaksignore at the root" 1 "::error file=.betterleaksignore::.betterleaksignore would hide findings"
fresh; commit config.txt "token = $TOKEN"
printf '[allowlist]\npaths = ['"'''.*'''"']\n' > "$WORK/open.toml"
out=$(cd "$dir" && GITLEAKS_CONFIG="$WORK/open.toml" BETTERLEAKS_CONFIG="$WORK/open.toml" "$SCRIPT" "$BETTERLEAKS" "$BASE" HEAD 2>&1) && rc=0 || rc=$?
if [ "$rc" -ne 0 ] && [[ "$out" == *"github-pat in commit"* ]]; then ok "a config variable from the environment is not read"; else fail "a config variable from the environment is read: $out"; fi

echo "secret-scan.sh: fails closed"
fresh; commit app.txt "x"
expect "an all-zero <from> (a new branch, a force-push)" 2 "no range to scan" 0000000000000000000000000000000000000000
expect "a <from> that is no commit" 2 "is not a commit of this clone" deadbeefdeadbeefdeadbeefdeadbeefdeadbeef
out=$(cd "$dir" && "$SCRIPT" /nonexistent/betterleaks "$BASE" HEAD 2>&1) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"is not an executable betterleaks"* ]]; then ok "a missing scanner"; else fail "a missing scanner: $out"; fi
printf '#!/bin/sh\nexit 2\n' > "$WORK/broken-scanner"; chmod +x "$WORK/broken-scanner"
out=$(cd "$dir" && "$SCRIPT" "$WORK/broken-scanner" "$BASE" HEAD 2>&1) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"betterleaks failed (exit 2)"* ]]; then ok "a scanner that fails"; else fail "a scanner that fails: $out"; fi
out=$(cd "$dir" && echo x | "$SCRIPT" "$WORK/broken-scanner" --text 2>&1) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"betterleaks failed (exit 2) on the text"* ]]; then ok "a scanner that fails on a text"; else fail "a scanner that fails on a text: $out"; fi
# A scanner that reads files and fails on the messages alone: the files' clean answer must not stand for both.
# shellcheck disable=SC2016 # $1 is the stub's own argument, written into it, not this shell's
printf '#!/bin/sh\n[ "$1" = stdin ] && exit 2\nexit 0\n' > "$WORK/broken-stdin"; chmod +x "$WORK/broken-stdin"
out=$(cd "$dir" && "$SCRIPT" "$WORK/broken-stdin" "$BASE" HEAD 2>&1) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"on the message of commit"* ]]; then ok "a scanner that fails on the messages alone"; else fail "a scanner that fails on the messages alone: $out"; fi
out=$(cd "$dir" && "$SCRIPT" "$BETTERLEAKS" "$BASE" 2>&1) && rc=0 || rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"usage:"* ]]; then ok "two arguments"; else fail "two arguments: $out"; fi

if [ "$failures" -gt 0 ]; then echo "$failures secret-scan case(s) failed"; exit 1; fi
echo "All $passed secret-scan cases passed."
