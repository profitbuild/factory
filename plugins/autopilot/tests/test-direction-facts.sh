#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/direction-facts.sh (incident-platform backlog #0-429) and the functions of
# _backlog.sh it shares with autopilot-backlog, in a clone of a made-up product whose history is written here with fixed
# dates: what was closed and added in a period, each item's place, where a period starts, and that whatever cannot be
# read is an error with a reason, never an empty list.
# Run: plugins/autopilot/tests/test-direction-facts.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

# shellcheck source=_product.sh
. "$(dirname "$0")/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SRC=$WORK/origin
CLONE=$WORK/clone
make_product "$SRC" || exit 1
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

item() {   # item <n> [priority]
    printf '### 0-%s. Item %s\n\n**Type:** docs · **Priority:** %s · **Status:** Open\n' "$1" "$1" "${2:-Medium}"
    printf '**Autopilot:** human-only · **Risk:** low · **Complexity:** low · **Depends on:** —\n\n'
}
backlog() {   # backlog <n>...
    local i
    printf '# Backlog\n\n## Open items\n\n| # | Title | Type | Priority | Status |\n|---|---|---|---|---|\n'
    for i in "$@"; do printf '| [0-%s](#0-%s) | Item %s | docs | Medium | Open |\n' "$i" "$i" "$i"; done
    printf '\n---\n\n'
    for i in "$@"; do item "$i"; done
}
finished() {   # finished <n>...
    local i
    printf '# Done\n\n| # | What | PR |\n|---|---|---|\n'
    for i in "$@"; do printf '| 0-%s | Done \\| %s | PR #%s |\n' "$i" "$i" "$i"; done
    printf '\n## Details\n\n| 0-999 | a table of an old section | no row |\n'
}
queue() {   # queue <target text>
    printf '# Execution queue\n\n'
    [ -z "$1" ] || printf '## Target\n\n%s\n\n' "$1"
    printf '<!-- queue:start -->\n| # | Group | Item | Why here |\n|---|---|---|---|\n| 1 | A | #0-1 | x |\n| 2 | A | #0-3 | x |\n<!-- queue:end -->\n\n'
    printf '## Not queued\n- #0-4,\n  #0-5: after #0-6, which is open.\n- Every other open item: later.\n\n## Changes\n- #0-7: named here only\n'
}
commit() {   # commit <day> <message>
    (cd "$SRC" && git add -A && GIT_AUTHOR_DATE="$1 12:00:00" GIT_COMMITTER_DATE="$1 12:00:00" \
        git -c user.name=t -c user.email=t@t commit -q -m "$2") || { echo "::error::cannot commit: $2"; exit 1; }
}
facts() { (cd "$CLONE" && git fetch -q && plugins/autopilot/scripts/direction-facts.sh "$@" 2>&1); }
is() {   # is <name> <jq condition> <json>
    if jq -e "$2" <<<"$3" >/dev/null 2>&1; then ok "$1"; else fail "$1: not $2 in: $(head -c 900 <<<"$3")"; fi
}
refused() {   # refused <name> <part of the reason> [argument]...
    local name=$1 want=$2 out code
    shift 2
    out=$(facts "$@"); code=$?
    if [ "$code" -eq 1 ] && jq -e --arg w "$want" '.ok == false and (.reason | contains($w)) and (keys == ["ok", "reason"])' <<<"$out" >/dev/null 2>&1
    then ok "$name"; else fail "$name: exit $code, not '$want' in: $(head -c 600 <<<"$out")"; fi
}

mkdir -p "$SRC/.ai/plan" "$SRC/.ai/audit"
backlog 1 2 3 4 > "$SRC/BACKLOG.md"; finished 50 > "$SRC/BACKLOG-DONE.md"; queue 'Ship it.' > "$SRC/.ai/plan/queue.md"
commit 2026-03-01 first
first=$(git -C "$SRC" rev-parse HEAD)
# 1 is closed, in two rows; 5 and 7 are added; 6 is added and closed inside the period.
backlog 2 3 4 5 7 > "$SRC/BACKLOG.md"; finished 50 1 6 1 > "$SRC/BACKLOG-DONE.md"
commit 2026-03-10 second
git clone -q "$SRC" "$CLONE" || { echo "::error::cannot clone the product"; exit 1; }

echo "what changed since a day"
out=$(facts 2026-03-05); code=$?
if [ "$code" -eq 0 ]; then ok "exit 0"; else fail "exit $code: $out"; fi
is "the period: from the last commit before the day, to origin's base branch" \
    ".ok and .since == {commit: \"$first\", from: \"2026-03-05\"} and .base == \"$(git -C "$SRC" rev-parse HEAD)\"" "$out"
is "the target's text" '.target == "Ship it."' "$out"
is "the items closed, each once, one added in the period marked, none of Details" \
    '[.closed[] | [.id, .addedInPeriod]] == [["0-1", false], ["0-6", true]]' "$out"
is "where each was delivered, past an escaped pipe in its title" '.closed[0] | .delivered == "PR #1" and .title == "Done | 1"' "$out"
is "the items added and still open" '[.added[].id] == ["0-5", "0-7"]' "$out"
is "the numbers" '.counts == {closed: 2, added: 3, addedStillOpen: 2, open: 5, openWithoutPlace: 2}' "$out"
is "an item \"Not queued\" gives a reason, on a wrapped bullet" '.added[0].place == "not queued"' "$out"
is "an item another section names has no place" '.added[1].place == null' "$out"
is "the open ones without a place: no row, no reason" '[.openWithoutPlace[].id] == ["0-2", "0-7"]' "$out"
counted=$(cd "$CLONE" && bash -c '. plugins/autopilot/scripts/_backlog.sh; closed_since "$1" HEAD' _ "$first")
if [ "$counted" = '["0-1","0-6"]' ]; then ok "autopilot-backlog counts the same items"; else fail "closed_since: $counted"; fi
places=$(cd "$CLONE" && bash -c '. plugins/autopilot/scripts/_backlog.sh; not_queued_json < .ai/plan/queue.md' | jq -c .)
if [ "$places" = '["0-4","0-5"]' ]; then ok "an id inside a reason (#0-6) is given none"; else fail "not queued: $places"; fi
if [ -z "$(git -C "$CLONE" status --porcelain --ignored)" ]; then ok "nothing is written"; else fail "it wrote: $(git -C "$CLONE" status --porcelain --ignored)"; fi
backlog 9 > "$CLONE/BACKLOG.md"
if [ "$(facts 2026-03-05)" = "$out" ]; then ok "the working tree is not read"; else fail "it read the working tree"; fi
git -C "$CLONE" checkout -q -- BACKLOG.md

echo "a period that cannot be"
refused "a day past the month's end" "not a day" 2026-02-30
refused "a month past the year's" "not a day" 2026-13-01
refused "another text git would read as a date" "not a day" yesterday
refused "a day before the history" "does not reach before" 2020-01-01
refused "a day after the last commit" "nothing landed" 2026-03-11
refused "two arguments" "usage" 2026-03-05 2026-03-06
refused "no day and no report" "no direction report"

echo "the last report"
report() {   # report <file> <Base line>
    printf '# Direction\n\n%s\nPeriod: x\n' "$2" > "$SRC/.ai/audit/$1"
}
second=$(git -C "$SRC" rev-parse HEAD)
report 2026-03-10-direction.md "Base: $first"
report 2026-03-09-pipeline.md "Base: $second"
commit 2026-03-11 'a report'
is "a period starts at the commit the report names" \
    ".since == {commit: \"$first\", from: \".ai/audit/2026-03-10-direction.md\"} and .counts.closed == 2" "$(facts)"
report 2026-03-10-2-direction.md "Base: $first"
report 2026-03-10-10-direction.md "Base: $second"
commit 2026-03-12 'the second and the tenth of a day'
is "the tenth report of a day is its newest" \
    ".since == {commit: \"$second\", from: \".ai/audit/2026-03-10-10-direction.md\"} and .counts.closed == 0" "$(facts)"
is "a day given wins over the report" '.since.from == "2026-03-05"' "$(facts 2026-03-05)"
for bad in "Base: ${second:0:12}" "Base: $(printf '%040d' 7)" "base $second"; do
    report 2026-03-13-direction.md "$bad"; commit 2026-03-13 "a report with $bad"
    refused "a report that names no commit of the base: $bad" "2026-03-13-direction.md has no line"
done
rm "$SRC/.ai/audit/2026-03-13-direction.md"; commit 2026-03-14 'the bad report gone'

echo "the report the skill writes is one direction_last reads"
# The file name and the Base line of the skill's own template, filled in as it says.
skill=$CLONE/plugins/autopilot/skills/direction/SKILL.md
name=$(grep -oE '\.ai/audit/<YYYY-MM-DD>-2-direction\.md|<YYYY-MM-DD>-2-direction\.md' "$skill" | head -1)
line=$(awk '/^```markdown/ { on = 1; next } /^```/ { on = 0 } on && /^Base: /' "$skill")
if [ -n "$name" ] && [ "$(grep -c . <<<"$line")" -eq 1 ]; then
    name=${name##*/}; report "${name/<YYYY-MM-DD>/2026-03-14}" "${line/<*>/$second}"; commit 2026-03-14 'a report of the template'
    is "the template's name and Base line" \
        ".since == {commit: \"$second\", from: \".ai/audit/2026-03-14-2-direction.md\"}" "$(facts)"
else fail "no file name or not one Base line in the template: '$name', '$line'"; fi

echo "a file that cannot be read is no empty list"
queue '' > "$SRC/.ai/plan/queue.md"; commit 2026-03-15 'no target'
refused "no section Target" "no target" 2026-03-05
printf '\n## Target\n\n \n## More\ntext\n' >> "$SRC/.ai/plan/queue.md"; commit 2026-03-16 'an empty target'
refused "a section Target with no text" "no target" 2026-03-05
queue 'Ship it.' | sed 's/#0-3 |/#0-88 |/' > "$SRC/.ai/plan/queue.md"; commit 2026-03-17 'a row of no item'
refused "a queue check-queue.sh refuses, with its error" "#0-88 is neither" 2026-03-05
queue 'Ship it.' > "$SRC/.ai/plan/queue.md"; commit 2026-03-18 'the queue back'
is "a control: it is read again" '.ok' "$(facts 2026-03-05)"
(cd "$SRC" && git rm -q BACKLOG-DONE.md); commit 2026-03-19 'no done file'
# Row 1 is done, so check-queue.sh already refuses; without it the file itself is asked for.
backlog 1 2 3 4 5 7 > "$SRC/BACKLOG.md"; commit 2026-03-20 'every row open'
refused "no BACKLOG-DONE.md on the base" "cannot read BACKLOG-DONE.md" 2026-03-05
finished 50 > "$SRC/BACKLOG-DONE.md"; commit 2026-03-21 'the done file back'
refused "no BACKLOG-DONE.md where the period starts" "where the period starts" 2026-03-21
cp "$SRC/BACKLOG.md" "$WORK/backlog.md"
printf '# Backlog\n\n## 0-1. A heading of another form\n' > "$SRC/BACKLOG.md"; commit 2026-03-22 'no item in the form read'
cp "$WORK/backlog.md" "$SRC/BACKLOG.md"; commit 2026-03-23 'the items back'
refused "no item in BACKLOG.md where the period starts" "where the period starts" 2026-03-23
(cd "$SRC" && git rm -q .ai/plan/queue.md); commit 2026-03-24 'no queue'
refused "no queue" "no .ai/plan/queue.md" 2026-03-05

if [ "$failures" -gt 0 ]; then echo "$failures direction-facts test(s) failed"; exit 1; fi
echo "All direction-facts tests passed."
