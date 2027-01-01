#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/bin/autopilot-backlog (incident-platform backlog #0-403), in a clone of a made-up product
# whose queue, backlog and pin are written here. `gh` is replaced by a stub: the product's open pull requests' heads from
# one file, the plugin repository's (`--repo`) titles from another, and a failure of both, or of `--repo` alone, when a
# third or a fourth exists. Also the title
# rule (TITLE_ITEMS_JQ) against its cases, fixtures/item-pr-titles.tsv, and backlog_json's files (AC9, AC10). And the
# clones beside this one (backlog #0-422), made next to it, with the rule of their directories
# (DIRECTORY_ITEMS_JQ) against fixtures/item-directory-names.tsv; the branch's rule is test-queue.sh's (LOCKED_BY_JQ).
# Run: plugins/autopilot/tests/test-autopilot-backlog.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

# shellcheck source=_product.sh
. "$(dirname "$0")/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SRC=$WORK/origin
make_product "$SRC" || exit 1
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }
has()  { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else fail "$1: no '$2' in: $(head -c 900 <<<"$3")"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then fail "$1: '$2' in: $(head -c 900 <<<"$3")"; else ok "$1"; fi; }

mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<EOF
#!/bin/sh
[ -f "$WORK/gh-fails" ] && exit 1
case " \$* " in
    *" --repo "*) [ -f "$WORK/gh-repo-fails" ] && exit 1
        # With plugin-prs.json the script's own --jq filter runs on it, as gh runs it on GitHub's answer.
        if [ -f "$WORK/plugin-prs.json" ]; then
            while [ \$# -gt 1 ] && [ "\$1" != --jq ]; do shift; done
            jq -r "\$2" "$WORK/plugin-prs.json"
        else cat "$WORK/plugin-prs" 2>/dev/null; fi ;;
    *) cat "$WORK/open-prs" 2>/dev/null ;;
esac
exit 0
EOF
chmod +x "$WORK/bin/gh"
: > "$WORK/open-prs"
: > "$WORK/plugin-prs"
export PATH="$WORK/bin:$PATH"

item() {   # item <n> <autopilot> <depends on> <touches> [type]
    printf '### 0-%s. Item %s\n\n**Type:** %s · **Priority:** Medium · **Status:** Open\n' "$1" "$1" "${5:-docs}"
    printf '**Autopilot:** %s · **Risk:** low · **Complexity:** low · **Depends on:** %s\n**Touches:** %s\n\n' "$2" "$3" "$4"
}
# shellcheck disable=SC2016 # the backticks are Markdown's, in the backlog's text, not the shell's
{
    printf '# Backlog\n\n## Open items\n\n| # | Title | Type | Priority | Status |\n|---|---|---|---|---|\n'
    for i in 2 3 4 5 6 7 8 9 10; do printf '| [0-%s](#0-%s) | Item %s | docs | Medium | Open |\n' "$i" "$i" "$i"; done
    printf '\n---\n\n'
    item 2 ready '#0-1' 'docs (`docs/guide.md`, `BACKLOG.md`)'
    item 3 ready '#0-2' 'docs (`docs/other.md`)'
    item 4 human-only '—' 'docs (`docs/guide.md`, e.g. `BACKLOG.md`), ci (`example/tool`: `scripts/run.sh`)'
    item 5 human-only '#0-2' 'docs (`docs/five.md`)'
    item 6 human-only '—' 'docs (`docs/six.md`)'
    item 7 ready '—' 'docs (`docs/seven.md`)'
    item 8 not-ready '—' 'docs'
    item 9 not-ready '—' 'docs'
    item 10 ready '—' 'docs (`docs/ten.md`)'
} > "$SRC/BACKLOG.md"
printf '# Done\n\n| # | What | PR |\n|---|---|---|\n| 0-1 | One | PR #1 |\n\n## Details\n' > "$SRC/BACKLOG-DONE.md"
mkdir -p "$SRC/.ai/plan"
queue() {   # queue [extra row]
    {
        printf '# Execution queue\n\n<!-- queue:start -->\n| # | Group | Item | Why here |\n|---|---|---|---|\n'
        printf '| 1 | A | #0-1 | x |\n| 2 | A | #0-2 | x |\n| 3 | A | #0-3 | x |\n| 4 | A | #0-4 | x |\n'
        printf '| 5 | B | #0-5 | x |\n| 6 | B | #0-6 | x |\n| 7 | B | #0-7 | x |\n| 8 |  | #0-8 | x |\n| 9 |  | #0-9 | x |\n'
        printf '| 10 | C | #0-10 | x |\n'
        [ -z "${1:-}" ] || printf '%s\n' "$1"
        printf '<!-- queue:end -->\n'
    } > "$SRC/.ai/plan/queue.md"
}
queue
printf 'PLUGIN_SOURCE=https://github.com/example/plugin.git\nPLUGIN_COMMIT=%040d\n' 0 > "$SRC/.factory/plugin.pin"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m product) || { echo "::error::cannot commit the product"; exit 1; }

CLONE=$WORK/beside/clone   # in a directory of its own: the view reads the clones beside it (backlog #0-422)
mkdir -p "$WORK/beside"
git clone -q "$SRC" "$CLONE" || { echo "::error::cannot clone the product"; exit 1; }
git -C "$CLONE" branch -q docs/0-7-seven
view() { (cd "$CLONE" && plugins/autopilot/bin/autopilot-backlog "$@" 2>&1); }

next_item() { (cd "$CLONE" && plugins/autopilot/scripts/next-item.sh "$(git rev-parse refs/remotes/origin/HEAD)" 2>&1); }

BESIDE=$WORK/beside
clone_beside() {   # clone_beside <directory> <branch> [address of its origin]
    if ! { git clone -q "$SRC" "$BESIDE/$1" && git -C "$BESIDE/$1" switch -q -c "$2"; }; then
        echo "::error::cannot make the clone $1"; exit 1
    fi
    [ -z "${3:-}" ] || git -C "$BESIDE/$1" remote set-url origin "$3"
}

echo "the next open group, its states and the progress (AC1-AC5)"
out=$(view); code=$?
if [ "$code" -eq 0 ]; then ok "exit 0"; else fail "exit $code: $out"; fi
has "names the commit it read" "Queue at $(git -C "$SRC" rev-parse --short=12 HEAD) (origin/main" "$out"
has "the total progress" "1 of 10 rows done, 5 of 5 groups open" "$out"
has "one group by default" "Group A" "$out"
hasnt "no second group by default" "Group B" "$out"
has "a done row of the group stands in it" "✓ #0-1" "$out"
has "a ready item with its dependency done can start" "$(printf '#0-2  Item 2\n      can start: the autopilot (ready)')" "$out"
has "a ready item waits for an open dependency" "$(printf '#0-3  Item 3\n      waits: waits for #0-2')" "$out"
has "a human-only item, Open, nothing open before it, can start" "$(printf '#0-4  Item 4\n      can start: the owner (human-only)')" "$out"
has "the legend names what it cannot see" "Not seen: a branch whose name holds no /0-N-" "$out"

echo "files and the warning (AC9-AC11)"
has "two rows that can start and name one file are a warning" "#0-2 and #0-4 (can start, can start) both name docs/guide.md" "$out"
hasnt "BACKLOG.md, which every item writes, is not compared" "both name BACKLOG.md" "$out"
hasnt "nor is it with another file" "BACKLOG.md," "$(grep 'both name' <<<"$out")"

echo "in progress, by a branch and by a pull request's title (AC6, AC7)"
printf 'docs/0-3-other\n' > "$WORK/open-prs"
printf '12\tdocs: six (test-product backlog #0-6)\n13\tdocs: sixty (test-product backlog #0-60)\n' > "$WORK/plugin-prs"
out=$(view 3)
has "n=3: the second group" "Group B" "$out"
has "n=3: a row with no group is a group of its own" "Row 8" "$out"
hasnt "n=3: the fourth open group is not shown" "Row 9" "$out"
has "an open pull request's head holds its item" "$(printf '#0-3  Item 3\n      in progress: branch docs/0-3-other')" "$out"
has "a local branch holds its item" "in progress: branch docs/0-7-seven" "$out"
has "the plugin's pull request title holds its item" "in progress: example/plugin#12" "$out"
hasnt "a title naming #0-60 holds no #0-6" "example/plugin#13" "$out"
printf '13\tdocs: sixty (test-product backlog #0-60)\n' > "$WORK/plugin-prs"
has "#0-6 can start when only #0-60 is named" "$(printf '#0-6  Item 6\n      can start')" "$(view 3)"
: > "$WORK/open-prs"; : > "$WORK/plugin-prs"
# A title with a line break stays one pull request: its second line is no number of another (review round 1 of factory#76).
printf '[{"number": 14, "title": "docs: six\\nforged\\t(test-product backlog #0-6)"}]\n' > "$WORK/plugin-prs.json"
out=$(view 3)
has "a title with a line break is read whole, under its own number" "in progress: example/plugin#14" "$out"
hasnt "and its second line is not printed as a number" "forged" "$out"
rm -f "$WORK/plugin-prs.json"

echo "GitHub not answering (AC8)"
touch "$WORK/gh-fails"
out=$(view 3); code=$?
if [ "$code" -eq 0 ]; then ok "still a view"; else fail "exit $code without GitHub: $out"; fi
hasnt "nothing can start" "can start" "$(grep -v '^✓' <<<"$out")"
has "a row reads unknown" "$(printf '#0-2  Item 2\n      unknown: GitHub did not answer')" "$out"
has "a local branch is still seen" "in progress: branch docs/0-7-seven" "$out"
has "a done row is still done" "✓ #0-1" "$out"
rm -f "$WORK/gh-fails"
touch "$WORK/gh-repo-fails"
out=$(view 3)
has "the plugin's repository alone not answering: unknown too" "$(printf '#0-6  Item 6\n      unknown: GitHub did not answer')" "$out"
hasnt "and nothing can start" "can start" "$(grep -v '^✓' <<<"$out")"
rm -f "$WORK/gh-repo-fails"

echo "the clones beside this one (backlog #0-422)"
clone_beside product-a fix/0-4-0-5-both
clone_beside plugin-0-6 feat/no-item https://github.com/example/plugin.git
out=$(view 3)
has "a branch of another clone holds its item, with the clone's name" "$(printf '#0-4  Item 4\n      in progress: clone product-a (fix/0-4-0-5-both)')" "$out"
has "and the second item it names" "$(printf '#0-5  Item 5\n      in progress: clone product-a (fix/0-4-0-5-both)')" "$out"
has "a clone of the plugin's repository, by its directory" "$(printf '#0-6  Item 6\n      in progress: clone plugin-0-6 (feat/no-item)')" "$out"
has "an item no clone names can still start" "$(printf '#0-2  Item 2\n      can start')" "$out"
has "the warning is no ban" "(a reason to look, not a ban)" "$(git -C "$BESIDE/product-a" branch -m fix/0-4-one; view 3)"
for address in https://token@github.com/example/plugin git@github.com:example/plugin.git ssh://git@github.com/example/plugin.git \
    https://github.com/Example/Plugin https://token@GitHub.com/EXAMPLE/plugin.git; do   # the last two: backlog #0-426
    git -C "$BESIDE/plugin-0-6" remote set-url origin "$address"
    out=$(view 3)
    has "the plugin's address in another form: ${address/token@/}" "in progress: clone plugin-0-6" "$out"
    hasnt "and it is not printed" "token@" "$out"
done
for address in https://github.com/other/plugin.git https://github.com.example.org/example/plugin.git https://github.com/example/plugin/more; do
    git -C "$BESIDE/plugin-0-6" remote set-url origin "$address"
    has "another repository says nothing: $address" "$(printf '#0-6  Item 6\n      can start')" "$(view 3)"
done
git -C "$BESIDE/plugin-0-6" remote set-url origin https://github.com/other/plugin.git
has "a clone of another repository says nothing" "$(printf '#0-6  Item 6\n      can start')" "$(view 3)"
git -C "$BESIDE/plugin-0-6" remote set-url origin https://github.com/example/plugin.git
# An origin that is no github.com address, here an SSH host alias: the same with and without .git or a / at its end, and
# another repository when anything else differs (the challenge of factory#76).
own=$(git -C "$CLONE" config --get remote.origin.url)
git -C "$CLONE" remote set-url origin git@github-work:example/product.git
for address in git@github-work:example/product git@github-work:example/product.git git@github-work:example/product/; do
    git -C "$BESIDE/product-a" remote set-url origin "$address"
    has "an SSH host alias is this repository: $address" "in progress: clone product-a" "$(view 3)"
done
for address in git@github-work:example/Product.git git@github-home:example/product.git; do
    git -C "$BESIDE/product-a" remote set-url origin "$address"
    hasnt "and another one is not: $address" "in progress: clone product-a" "$(view 3)"
done
git -C "$CLONE" remote set-url origin "$own"
git -C "$BESIDE/product-a" remote set-url origin "$own"
git -C "$BESIDE/plugin-0-6" branch -m feat/0-5-reused
out=$(view 3)
has "a branch that names an item wins over the directory" "$(printf '#0-5  Item 5\n      in progress: clone plugin-0-6 (feat/0-5-reused)')" "$out"
has "so the directory's item can start" "$(printf '#0-6  Item 6\n      can start')" "$out"
git -C "$BESIDE/plugin-0-6" checkout -q --detach
has "a detached HEAD (a rebase) falls back to the directory" "in progress: clone plugin-0-6 (no branch)" "$(view 3)"
git -C "$BESIDE/plugin-0-6" switch -q main
has "a clone on its base branch says nothing, whatever its directory" "$(printf '#0-6  Item 6\n      can start')" "$(view 3)"
git -C "$BESIDE/product-a" branch -m fix/0-1-0-60-x
out=$(view 3)
has "a done item stays done" "✓ #0-1" "$out"
hasnt "and #0-60 is no #0-6" "in progress: clone product-a" "$out"
git -C "$BESIDE/product-a" worktree add -q "$BESIDE/linked" -b fix/0-6-linked
has "a worktree beside this clone is read as a clone" "in progress: clone linked (fix/0-6-linked)" "$(view 3)"
git -C "$BESIDE/product-a" worktree remove --force "$BESIDE/linked"

# A program the other clone's configuration names must not run. The control shows that the trap is one: git status runs it.
printf '#!/bin/sh\necho ran > "%s"\nexit 1\n' "$WORK/trap-ran" > "$WORK/trap.sh"; chmod +x "$WORK/trap.sh"
for key in core.fsmonitor core.pager core.sshCommand alias.symbolic-ref alias.config; do
    case "$key" in alias.*) git -C "$BESIDE/product-a" config "$key" "!$WORK/trap.sh" ;; *) git -C "$BESIDE/product-a" config "$key" "$WORK/trap.sh" ;; esac
done
view 3 >/dev/null
if [ -e "$WORK/trap-ran" ]; then fail "the view ran a program another clone's configuration names"; else ok "no program of another clone's configuration runs"; fi
git -C "$BESIDE/product-a" status >/dev/null 2>&1
if [ -e "$WORK/trap-ran" ]; then ok "control: git status runs it"; else fail "control: the trap never runs, so the case above shows nothing"; fi

mkdir -p "$BESIDE/broken/.git" "$BESIDE/no-clone"
out=$(view 3); code=$?
if [ "$code" -eq 0 ]; then ok "a clone git cannot read does not stop the view"; else fail "exit $code beside a broken clone: $out"; fi
has "and is named" "Not read, git cannot open it: broken." "$out"
rm -rf "$BESIDE/broken"

# Names others chose reach the terminal as printable ASCII only (backlog #0-426): ESC in a directory's name, and in a
# branch's U+009B, which git accepts there and some terminals read as ESC [.
esc=$(printf '\033'); c1=$(printf '\302\233')
mkdir -p "$BESIDE/bad${esc}[2J/.git"
git -C "$BESIDE/product-a" branch -m "fix/0-4-x${c1}y"
mv "$BESIDE/product-a" "$BESIDE/product${esc}[31m-a"
printf 'docs/0-3-p%sq\n' "$c1" > "$WORK/open-prs"
out=$(view 3)
has "a clone's directory and branch are printed without control characters" "in progress: clone product?[31m-a (fix/0-4-x?y)" "$out"
has "so is a directory git cannot open" "git cannot open it: bad?[2J." "$out"
has "and a pull request's branch" "in progress: branch docs/0-3-p?q" "$out"
hasnt "no ESC is left in the output" "$esc" "$out"
hasnt "and no U+009B" "$c1" "$out"
: > "$WORK/open-prs"
mv "$BESIDE/product${esc}[31m-a" "$BESIDE/product-a"
rm -rf "$BESIDE/bad${esc}[2J" "$BESIDE/no-clone" "$BESIDE/product-a" "$BESIDE/plugin-0-6"

clone_beside product-b fix/0-4-x
touch "$WORK/gh-fails"
has "a clone is still seen when GitHub does not answer" "in progress: clone product-b" "$(view 3)"
rm -f "$WORK/gh-fails"
next_item > "$WORK/with"
rm -rf "$BESIDE/product-b"
next_item > "$WORK/without"
chosen=$(jq -r '.item // "" | ltrimstr("#")' "$WORK/without")
clone_beside product-b "docs/${chosen:-0-2}-taken"
next_item > "$WORK/taken"
if [ -n "$chosen" ] && cmp -s "$WORK/with" "$WORK/without" && cmp -s "$WORK/taken" "$WORK/without"; then ok "next-item.sh chooses the same with a clone beside, even one on the item it chooses"
else fail "next-item.sh's choice changed with a clone beside: $(head -c 300 "$WORK/without") / $(head -c 300 "$WORK/taken")"; fi
rm -rf "$BESIDE/product-b"

echo "an item a branch names second is held for the autopilot too (review round 1 of factory#66)"
if [ -z "$chosen" ]; then fail "next-item.sh chose no item, so the case below shows nothing: $(head -c 300 "$WORK/without")"
else
    git -C "$CLONE" branch "fix/0-90-$chosen-both"
    has "the view shows it in progress" "in progress: branch fix/0-90-$chosen-both" "$(view 9)"
    second=$(next_item)
    other=$(jq -r '.item // "none" | ltrimstr("#")' <<<"$second")
    if [ -n "$other" ] && [ "$other" != "$chosen" ]; then ok "and next-item.sh does not choose it (#$chosen, now $other)"
    else fail "next-item.sh chose #$chosen, which fix/0-90-$chosen-both holds"; fi
    git -C "$CLONE" branch -q -D "fix/0-90-$chosen-both"
fi

echo "a pin that names no GitHub repository"
printf 'PLUGIN_SOURCE=file:///somewhere/plugin\nPLUGIN_COMMIT=%040d\n' 0 > "$SRC/.factory/plugin.pin"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'a local pin') && git -C "$CLONE" fetch -q
printf '12\tdocs: six (test-product backlog #0-6)\n' > "$WORK/plugin-prs"
out=$(view 3)
has "says the plugin's pull requests are not read" "No .factory/plugin.pin naming a GitHub repository" "$out"
has "and reads no title" "$(printf '#0-6  Item 6\n      can start')" "$out"
printf 'PLUGIN_SOURCE=https://github.com/Example/Plugin.git\nPLUGIN_COMMIT=%040d\n' 0 > "$SRC/.factory/plugin.pin"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'a pin in capitals') && git -C "$CLONE" fetch -q
has "a pin in another letter case is the same repository (backlog #0-426)" "in progress: example/plugin#12" "$(view 3)"
: > "$WORK/plugin-prs"
printf 'PLUGIN_SOURCE=https://github.com/example/plugin.git\nPLUGIN_COMMIT=%040d\n' 0 > "$SRC/.factory/plugin.pin"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'the pin back') && git -C "$CLONE" fetch -q

echo "how many items were closed since the last direction report (backlog #0-429)"
has "no report yet: said, with the command" "No direction report yet: /autopilot:direction <date>" "$(view)"
land() { (cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m "$1") && git -C "$CLONE" fetch -q; }
mkdir -p "$SRC/.ai/audit"
printf '# Direction\n\nBase: %s\n' "$(git -C "$SRC" rev-parse HEAD)" > "$SRC/.ai/audit/2026-03-01-direction.md"
land 'a direction report'
has "none closed since the report" "(.ai/audit/2026-03-01-direction.md): 0." "$(view)"
cp "$SRC/BACKLOG-DONE.md" "$WORK/done-before"
awk '{ print } /^\| 0-1 /{ print "| 0-70 | Seventy | PR #70 |"; print "| 0-71 | Seventy-one | PR #71 |" }' "$WORK/done-before" > "$SRC/BACKLOG-DONE.md"
land 'two items closed'
has "two closed since" "(.ai/audit/2026-03-01-direction.md): 2." "$(view)"
printf '# Direction\n\nBase: nothing\n' > "$SRC/.ai/audit/2026-03-02-direction.md"
land 'a report with no base'
out=$(view); code=$?
if [ "$code" -eq 0 ]; then ok "a report it cannot use does not stop the view"; else fail "exit $code for a bad report: $out"; fi
has "and is named, never counted as none" "unknown, .ai/audit/2026-03-02-direction.md has no line" "$out"
rm -r "$SRC/.ai/audit"; cp "$WORK/done-before" "$SRC/BACKLOG-DONE.md"
land 'the reports gone'

echo "the base, never the working tree, and nothing written (AC1)"
before=$(view 2)
queue '| 11 | D | #0-99 | x |'
cp "$SRC/.ai/plan/queue.md" "$CLONE/.ai/plan/queue.md"
if [ "$(view 2)" = "$before" ]; then ok "a change of the working tree's queue changes nothing"
else fail "the view read the working tree"; fi
git -C "$CLONE" checkout -q -- .ai/plan/queue.md
if [ -z "$(git -C "$CLONE" status --porcelain --ignored)" ]; then ok "the clone is as it was: no file written, none ignored"
else fail "the view wrote: $(git -C "$CLONE" status --porcelain --ignored)"; fi

echo "what check-queue.sh refuses is an error that names it, as next-item.sh stops on it (AC8)"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'a row of no item') && git -C "$CLONE" fetch -q
out=$(view); code=$?
if [ "$code" -eq 1 ]; then ok "exit 1"; else fail "exit $code for a row naming no item: $out"; fi
has "names the item" "#0-99 is neither an open item in BACKLOG.md nor done in BACKLOG-DONE.md" "$out"
has "says the autopilot starts nothing" "so the autopilot starts nothing" "$out"
queue '| 11 | D | soon | x |'
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'a row of no id') && git -C "$CLONE" fetch -q
has "names a row with no id" "row 11 (11): no backlog item id" "$(view)"
queue
# shellcheck disable=SC2016 # the backticks are Markdown's, in the backlog's text, not the shell's
sed 's/^\*\*Touches:\*\* docs (`docs\/ten.md`)$/**Touches:** nosuchmodule/' "$SRC/BACKLOG.md" > "$WORK/b" && mv "$WORK/b" "$SRC/BACKLOG.md"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'a ready item of an unknown module') && git -C "$CLONE" fetch -q
out=$(view); code=$?
if [ "$code" -eq 1 ]; then ok "a ready item check-queue.sh refuses stops the view, never reads can start"
else fail "exit $code for a ready item of an unknown module: $out"; fi
has "names it" "#0-10: unknown module \"nosuchmodule\"" "$out"
# No BACKLOG-DONE.md is an error, not "0 rows done"; one with no row yet is a view (the independent review of #0-428). The
# queue names no done item and no item depends on one, so check-queue.sh has nothing to refuse.
sed -e 's/nosuchmodule/docs/' -e 's/\*\*Depends on:\*\* #0-1$/**Depends on:** —/' "$SRC/BACKLOG.md" > "$WORK/b" && mv "$WORK/b" "$SRC/BACKLOG.md"
grep -v '#0-1 |' "$SRC/.ai/plan/queue.md" > "$WORK/q" && mv "$WORK/q" "$SRC/.ai/plan/queue.md"
printf '# Done\n\n| # | What | PR |\n|---|---|---|\n' > "$SRC/BACKLOG-DONE.md"
(cd "$SRC" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m 'nothing done yet') && git -C "$CLONE" fetch -q
out=$(view); code=$?
if [ "$code" -eq 0 ]; then ok "an empty table of done items is a view"; else fail "exit $code for an empty table: $out"; fi
has "with nothing done" "0 of 9 rows done" "$out"
(cd "$SRC" && git rm -q BACKLOG-DONE.md && git -c user.name=t -c user.email=t@t commit -q -m 'no BACKLOG-DONE.md') && git -C "$CLONE" fetch -q
out=$(view); code=$?
if [ "$code" -eq 1 ]; then ok "no BACKLOG-DONE.md: exit 1"; else fail "exit $code with no BACKLOG-DONE.md: $out"; fi
has "and it is named" "cannot read BACKLOG-DONE.md on refs/remotes/origin/main" "$out"
for bad in 0 x 01; do
    (cd "$CLONE" && plugins/autopilot/bin/autopilot-backlog "$bad" >/dev/null 2>&1); code=$?
    if [ "$code" -eq 2 ]; then ok "n=$bad is refused"; else fail "n=$bad: exit $code"; fi
done
(cd "$CLONE" && plugins/autopilot/bin/autopilot-backlog 1 2 >/dev/null 2>&1); code=$?
if [ "$code" -eq 2 ]; then ok "two arguments are refused"; else fail "two arguments: exit $code"; fi

echo "backlog_json's files (AC9, AC10)"
files=$(cd "$CLONE" && bash -c '. plugins/autopilot/scripts/_backlog.sh; . plugins/autopilot/scripts/_config.sh; config_load >/dev/null 2>&1
    printf "### 0-1. x\n\n**Touches:** ci (\`owner/name\`: new \`a/b.sh\`, e.g. \`README.md\` 2.1), docs (\`docs/\`; \`xy.md\`: a section)\n" | backlog_json "nothing" | jq -c ".[0].files"')
if [ "$files" = '["README.md","a/b.sh","docs/","xy.md"]' ]; then ok "the paths in parentheses, as written, a repository's name and words without a dot or slash left out"
else fail "files: $files"; fi

echo "the title rule against its cases (AC7)"
CASES=$SRC/plugins/autopilot/tests/fixtures/item-pr-titles.tsv
TITLE_ITEMS_JQ=$(. "$SRC/plugins/autopilot/scripts/_backlog.sh" && printf '%s' "$TITLE_ITEMS_JQ")
cases=0
while IFS=$'\t' read -r id title want extra; do
    case "$id" in '#'*|'') continue ;; esac
    cases=$((cases+1))
    if [ -n "${extra:-}" ] || [ -z "$title" ] || { [ "$want" != named ] && [ "$want" != not ]; }; then
        fail "a malformed case in item-pr-titles.tsv: $id $title $want"; continue
    fi
    got=$(jq -n -r --arg id "$id" --arg t "$title" "$TITLE_ITEMS_JQ"' if any($t | titleItems[]; . == $id) then "named" else "not" end') \
        || { fail "jq could not run the title rule on $id $title"; continue; }
    [ "$got" = "$want" ] || fail "title: $id in '$title' is $got, the case says $want"
done < "$CASES"
if [ "$cases" -ge 10 ]; then echo "  ok: the title rule agrees with all $cases cases of item-pr-titles.tsv"
else fail "item-pr-titles.tsv holds $cases cases, fewer than its 10"; fi

echo "the rule of a clone's directory against its cases (backlog #0-422)"
DIRECTORY_ITEMS_JQ=$(. "$SRC/plugins/autopilot/scripts/_backlog.sh" && printf '%s' "$DIRECTORY_ITEMS_JQ")
CASES=$SRC/plugins/autopilot/tests/fixtures/item-directory-names.tsv
cases=0
while IFS=$'\t' read -r name want extra; do
    case "$name" in '#'*|'') continue ;; esac
    cases=$((cases+1))
    if [ -n "${extra:-}" ] || [ -z "$want" ]; then fail "a malformed case in item-directory-names.tsv: $name $want"; continue; fi
    got=$(jq -n -r --arg n "$name" "$DIRECTORY_ITEMS_JQ"' $n | directoryItems | if . == [] then "-" else join(" ") end') \
        || { fail "jq could not run the rule on $name"; continue; }
    [ "$got" = "$want" ] || fail "the directory $name names '$got', the case says '$want'"
done < "$CASES"
if [ "$cases" -ge 8 ]; then echo "  ok: the rule agrees with all $cases cases of item-directory-names.tsv"
else fail "item-directory-names.tsv holds $cases cases, fewer than its 8"; fi

if [ "$failures" -gt 0 ]; then echo "$failures autopilot-backlog test(s) failed"; exit 1; fi
echo "All autopilot-backlog tests passed."
