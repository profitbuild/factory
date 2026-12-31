#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/bin/check-commit-message (incident-platform backlog #0-396 AC2), in a temporary repository:
# a code commit needs a subject of at most 72 bytes with no (backlog #…) at its end, a Why: line and a point after it;
# a technical commit (every path under .ai/ or a BACKLOG*.md at the root) needs the subject and its trailers; the
# trailer block holds Backlog and Co-Authored-By only. Each case stages its own paths; a few read a commit instead.
# Run: plugins/autopilot/tests/test-check-commit-message.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

CHECK=$(cd "$(dirname "$0")/../bin" && pwd)/check-commit-message
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

R=$WORK/repo
(
    set -e
    git init -q -b main "$R"
    cd "$R"
    git config user.email t@t && git config user.name t
    mkdir -p .ai/work/0-25 svc docs/.ai
    echo a > svc/A.java && echo a > .ai/work/0-25/progress.md && echo a > BACKLOG.md && echo a > BACKLOG-DONE.md
    echo a > docs/BACKLOG.md && echo a > docs/.ai/x.md
    git add . && git commit -q -m init
) || { echo "::error::cannot set up the test repository in $R"; exit 1; }
cd "$R" || exit 1

# stage <path>... — the index holds a change to these paths only.
stage() {
    git reset -q || exit 1
    local p
    for p in "$@"; do echo "$RANDOM" >> "$p" && git add "$p" || exit 1; done
}
# expect <0|1|2> <name> <message> [<option>...] — the check on the message, with the index as staged before.
expect() {
    local want=$1 name=$2 msg=$3 rc
    shift 3
    printf '%s' "$msg" | "$CHECK" "$@" >"$WORK/out" 2>"$WORK/err"; rc=$?
    if [ "$rc" -eq "$want" ]; then ok "$name"; else fail "$name: expected exit $want, got $rc: $(cat "$WORK/out" "$WORK/err")"; fi
}
# says <name> <file> <text> — the last case's output (out or err) holds the text.
says() {
    if grep -qF -- "$3" "$WORK/$2"; then ok "$1"; else fail "$1: no \"$3\" in its $2: $(cat "$WORK/$2")"; fi
}

CO='Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
GOOD="fix(orders-service): keep the queue's version on a retry

Why: a retry lost the version, so two workers took one order.

- The retry reads the version again before it writes.
- Rejected: a lock per order; the queue holds thousands.

Backlog: #0-25
$CO"

echo "a code commit"
stage svc/A.java
expect 0 "the format, as the rule's example"            "$GOOD"
expect 0 "... with --require-backlog"                   "$GOOD" --require-backlog
expect 0 "no trailer, without --require-backlog"        $'fix: x\n\nWhy: y.\n\n- z'
expect 1 "no trailer, with --require-backlog"           $'fix: x\n\nWhy: y.\n\n- z' --require-backlog
says "... names the missing trailer" out "no Backlog: #0-<n> trailer"
expect 0 "two Backlog lines, one per item"              $'fix: x\n\nWhy: y.\n\n- z\n\nBacklog: #0-25\nBacklog: #0-26' --require-backlog
expect 0 "the Why: and its list in one paragraph"       $'fix: x\n\nWhy: y.\n- z\n\nBacklog: #0-25'
expect 0 "a list line that begins with --"              $'fix: x\n\nWhy: y.\n\n- z\n--no-verify'
expect 1 "no Why:"                                      $'fix: x\n\n- z\n\nBacklog: #0-25'
says "... says so" out "no Why: line"
expect 1 "a Why: and no point"                          $'fix: x\n\nWhy: y, and more text.\n\nBacklog: #0-25'
says "... says so" out "no point (- …) after the Why: line"
expect 1 "a point before the Why: only"                 $'fix: x\n\n- z\n\nWhy: y.\n\nBacklog: #0-25'
expect 1 "an empty Why:"                                $'fix: x\n\nWhy: \n\n- z'
# git reads a one-line Why: with nothing after it as a trailer: refused as no Why: and as an unknown key.
expect 1 "a one-line Why: with no list and no trailer"  $'fix: x\n\nWhy: y.'
says "... the key git reads in it" out "a trailer whose key is not Backlog or Co-Authored-By: Why: y."
says "... and no Why: in the body" out "no Why: line"
expect 1 "only a subject"                               'fix: x'
s72=$(printf 'fix: %067d' 0)
expect 0 "a subject of 72 bytes"                        "$s72"$'\n\nWhy: y.\n\n- z'
expect 1 "a subject of 73 bytes"                        "${s72}1"$'\n\nWhy: y.\n\n- z'
says "... says so" out "the subject is over 72 bytes"
expect 1 "a subject ending in (backlog #0-25)"          $'fix: x (backlog #0-25)\n\nWhy: y.\n\n- z'
says "... says so" out "the subject ends in (backlog #…)"
expect 1 "... (Backlog #0-25), and a space after"       $'fix: x (Backlog #0-25) \n\nWhy: y.\n\n- z'
expect 0 "a number that is the content stays"           $'docs(backlog): add #0-395\n\nWhy: y.\n\n- z'
expect 0 "(backlog #0-25) inside the subject"           $'fix: x (backlog #0-25) and y\n\nWhy: y.\n\n- z'
# The independent review of factory#63: the item at the end in other spellings.
for subj in 'fix: x (backlog 0-25)' 'fix: x (BACKLOG #0-25)' 'fix: x (backlog #0-25).' 'fix: x [backlog #0-25]' \
            'fix: x (backlog #0-25, #0-26)'; do
    expect 1 "a subject ending in the item: $subj"     "$subj"$'\n\nWhy: y.\n\n- z'
done
expect 1 "an empty subject"                             $'\n\nWhy: y.\n\n- z'
expect 1 "a second line that is not empty"              $'fix: x\nmore\n\nWhy: y.\n\n- z'
expect 1 "an unknown trailer"                           $'fix: x\n\nWhy: y.\n\n- z\n\nBacklog: #0-25\nADR: 0042'
says "... names it" out "a trailer whose key is not Backlog or Co-Authored-By: ADR: 0042"
expect 1 "Factory-Run, which is #0-204's"               $'fix: x\n\nWhy: y.\n\n- z\n\nFactory-Run: 20261102-113931'
expect 1 "a Backlog value that is no item"              $'fix: x\n\nWhy: y.\n\n- z\n\nBacklog: 0-25'
expect 1 "a Co-Authored-By with no address"            $'fix: x\n\nWhy: y.\n\n- z\n\nBacklog: #0-25\nCo-Authored-By: Claude'
expect 1 "a trailer key in another case"               $'fix: x\n\nWhy: y.\n\n- z\n\nbacklog: #0-25'
expect 1 "Signed-off-by, which git counts for a block"  $'fix: x\n\nWhy: y.\n\n- z\nSigned-off-by: a <a@b>'

echo "a technical commit: every path under .ai/ or a BACKLOG*.md at the root"
stage .ai/work/0-25/progress.md BACKLOG.md
expect 0 "the subject and its trailers"                 $'chore(autopilot): start backlog #0-25\n\nBacklog: #0-25\n'"$CO" --require-backlog
expect 0 "... with a line of body"                      $'chore(autopilot): start backlog #0-25\n\nAutopilot run 20261102-113931.\n\nBacklog: #0-25' --require-backlog
expect 0 "only a subject, without --require-backlog"    'docs(backlog): add #0-430'
expect 1 "its trailers are still checked"               $'chore(autopilot): start backlog #0-25\n\nFactory-Agent: autopilot:shipper'
expect 1 "its subject is still checked"                 $'chore(autopilot): close (backlog #0-25)\n\nBacklog: #0-25'
expect 1 "no Backlog with --require-backlog"            'chore(autopilot): close backlog #0-25' --require-backlog
stage BACKLOG-DONE.md
expect 0 "BACKLOG-DONE.md is a BACKLOG*.md"             'docs(backlog): close #0-25'
stage .ai/work/0-25/progress.md svc/A.java
expect 1 "one code path among them: the full format"    $'chore(autopilot): block backlog #0-25\n\nBacklog: #0-25'
says "... asks for the Why:" out "no Why: line"
stage docs/BACKLOG.md
expect 1 "a BACKLOG.md below the root is code"          'docs: x'
stage docs/.ai/x.md
expect 1 "a .ai/ below the root is code"                'docs: x'
git reset -q
expect 1 "nothing staged: a code commit"                'docs: x'
# The independent review of factory#63: a move into .ai/ stages both paths, and a path outside ASCII stays under .ai/.
git mv svc/A.java .ai/A.java || exit 1
expect 1 "a code file moved under .ai/: a code commit" $'chore(autopilot): move\n\nBacklog: #0-25'
says "... asks for the Why:" out "no Why: line"
git commit -q -m 'chore(autopilot): move' -m 'Why: y.' -m '- z' --trailer 'Backlog: #0-25' || exit 1
"$CHECK" HEAD >"$WORK/out" 2>&1; rc=$?
if [ "$rc" -eq 0 ]; then ok "... and the commit, read from the history, agrees"; else fail "the moved commit: expected exit 0, got $rc: $(cat "$WORK/out")"; fi
git mv .ai/A.java svc/A.java && git commit -q -m 'chore: back' || exit 1
echo a > .ai/work/notatka-ł.md && git add .ai/work/notatka-ł.md || exit 1
expect 0 "a path outside ASCII under .ai/ is technical" $'docs(autopilot): note\n\nBacklog: #0-25' --require-backlog
git commit -q -m 'docs(autopilot): note' --trailer 'Backlog: #0-25' || exit 1
"$CHECK" --require-backlog HEAD >"$WORK/out" 2>&1; rc=$?
if [ "$rc" -eq 0 ]; then ok "... and so is its commit"; else fail "the commit of .ai/work/notatka-ł.md: expected exit 0, got $rc: $(cat "$WORK/out")"; fi

echo "a line that begins with #"
stage svc/A.java
hashed=$(printf '%s\n\n%s\n\n%s\n%s\n' 'fix: x' 'Why: y.' '- z' '#0-204 takes the rest.' | git interpret-trailers --trailer 'Backlog: #0-25') || exit 1
expect 1 "git puts the trailers above it"               "$hashed"
says "... and the reason says why" out "a line that begins with #, which git reads as a comment"

echo "the length"
stage svc/A.java
long=$(printf 'word %.0s' $(seq 1 101))
expect 0 "past 100 words: a warning, not a refusal"     $'fix: x\n\nWhy: '"$long"$'\n\n- z'
says "... on stderr" err "past about 100"
expect 0 "the trailers do not count"                    $'fix: x\n\nWhy: '"$(printf 'w %.0s' $(seq 1 90))"$'\n\n- z\n\nBacklog: #0-25\n'"$CO"
if [ -s "$WORK/err" ]; then fail "... yet it warned: $(cat "$WORK/err")"; else ok "... and no warning"; fi
expect 0 "a glob in the text is a word, not files"     $'fix: x\n\nWhy: * * *.\n\n- z'

echo "a commit, read from the history"
stage svc/A.java
printf '%s' "$GOOD" | git commit -q -F - || exit 1
if "$CHECK" --require-backlog HEAD >"$WORK/out" 2>&1; then ok "a commit in the format"; else fail "a commit in the format: $(cat "$WORK/out")"; fi
stage .ai/work/0-25/progress.md
git commit -q -m 'docs(autopilot): plan backlog 0-25' --trailer 'Backlog: #0-25' || exit 1
if "$CHECK" --require-backlog HEAD >"$WORK/out" 2>&1; then ok "a technical commit, made with --trailer"; else fail "a technical commit, made with --trailer: $(cat "$WORK/out")"; fi
stage svc/A.java
git commit -q -m 'fix: x' -m 'Why: y.' --trailer 'Backlog: #0-25' || exit 1
"$CHECK" HEAD >"$WORK/out" 2>&1; rc=$?
if [ "$rc" -eq 1 ]; then ok "a code commit whose one-line Why: git took into its trailers"; else fail "that commit: expected exit 1, got $rc: $(cat "$WORK/out")"; fi
"$CHECK" no-such-commit >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok "no such commit: exit 2"; else fail "no such commit: expected exit 2, got $rc"; fi
git switch -q -c side HEAD~1 && stage BACKLOG.md && git commit -q -m side && git switch -q main \
    && git merge -q --no-edit side >/dev/null || exit 1
"$CHECK" HEAD >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok "a merge commit: exit 2, not judged"; else fail "a merge commit: expected exit 2, got $rc"; fi
"$CHECK" --amend </dev/null >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok "an unknown option: exit 2"; else fail "an unknown option: expected exit 2, got $rc"; fi

[ "$failures" -eq 0 ] || { echo "$failures case(s) failed"; exit 1; }
echo "all passed"
