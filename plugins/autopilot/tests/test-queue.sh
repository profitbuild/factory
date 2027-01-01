#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/check-queue.sh and plugins/autopilot/scripts/next-item.sh, in a temporary repository
# with a small backlog. `gh` is replaced by a stub that prints the branches of open PRs from a file.
# Run: plugins/autopilot/tests/test-queue.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

# shellcheck source=_product.sh
. "$(dirname "$0")/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# The made-up product whose files the cases copy; the plugin in it is this one.
SRC=$WORK/test-product
make_product "$SRC" || exit 1
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

# expect_jq <name> <json> <jq expression that must be true>. `input` under -n: an empty answer (a script that crashed
# and printed nothing) is an error, not a pass; `jq -e` alone exits 0 on no input at all, which let a case pass on a
# script that failed with "Argument list too long" (incident-platform backlog #0-407).
expect_jq() {
    if printf '%s' "$2" | jq -n -e "input | ($3)" >/dev/null 2>&1; then ok "$1"; else fail "$1: '$3' is false for: $(printf '%s' "$2" | head -c 600)"; fi
}

mkdir -p "$WORK/repo/plugins/autopilot/scripts" "$WORK/repo/.ai/plan" "$WORK/repo/.ai/rules" "$WORK/bin"
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/_backlog.sh "$SRC"/plugins/autopilot/scripts/_protected.sh "$SRC"/plugins/autopilot/scripts/_config.sh "$SRC"/plugins/autopilot/scripts/check-queue.sh "$SRC"/plugins/autopilot/scripts/next-item.sh "$WORK/repo/plugins/autopilot/scripts/"
cp "$SRC"/.ai/rules/protected-paths.md "$WORK/repo/.ai/rules/"
mkdir -p "$WORK/repo/.factory" && cp "$SRC"/.factory/autopilot.json "$WORK/repo/.factory/"   # backlog #0-344
printf '#!/bin/sh\ncat "%s/open-prs" 2>/dev/null; [ ! -f "%s/gh-fails" ]\n' "$WORK" "$WORK" > "$WORK/bin/gh"
chmod +x "$WORK/bin/gh"
: > "$WORK/open-prs"
export PATH="$WORK/bin:$PATH"

cd "$WORK/repo" || exit 1
git init -q -b main
printf '.ai/runs/\n' > .gitignore

backlog() {   # backlog <autopilot of 0-8>
cat > BACKLOG.md <<EOF
# Backlog

## Open items

| # | Title | Type | Priority | Status |
|---|---|---|---|---|
| [0-1](#0-1-a) | One | bug | Medium | Open |
| [0-2](#0-2-b) | Two | bug | Medium | Open |
| [0-3](#0-3-c) | Three | tech-debt | Low | Open |
| [0-4](#0-4-d) | Four | tech-debt | Medium | Open |
| [0-5](#0-5-e) | Five | ci | High | Open |
| [0-6](#0-6-f) | Six | design | High | Open |
| [0-7](#0-7-g) | Seven | tech-debt | Low | Open |
| [0-8](#0-8-h) | Eight | tech-debt | Low | Open |
| [0-10](#0-10-j) | Ten | tech-debt | Low | Open |
| [0-11](#0-11-k) | Eleven | tech-debt | Low | Open |
| [0-12](#0-12-l) | Twelve | bug | Low | Open |
| [0-13](#0-13-m) | Thirteen | bug | Low | Open |
| [0-14](#0-14-n) | Fourteen | bug | Low | Open |
| [0-15](#0-15-o) | Fifteen | bug | Low | Open |
| [0-16](#0-16-p) | Sixteen | bug | Low | Open |
| [0-17](#0-17-q) | Seventeen | bug | Low | Open |
| [0-18](#0-18-r) | Eighteen | bug | Low | In progress |
| [0-19](#0-19-s) | Nineteen | secruity | Low | Open |

---

### 0-1. One

**Type:** bug · **Priority:** Medium · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** incident-service (incident.fsm)

### 0-2. Two

**Type:** bug · **Priority:** Medium · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** #0-1
**Touches:** incident-service (incident.api)

### 0-3. Three

**Type:** tech-debt · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** oncall-service

### 0-4. Four

**Type:** tech-debt · **Priority:** Medium · **Status:** Open
**Autopilot:** not-ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** notification-service

### 0-5. Five

**Type:** ci · **Priority:** High · **Status:** Open
**Autopilot:** human-only · **Risk:** high · **Complexity:** low · **Depends on:** —

### 0-6. Six

**Type:** design · **Priority:** High · **Status:** Open
**Autopilot:** ready · **Risk:** high · **Complexity:** low · **Depends on:** —

### 0-7. Seven

**Type:** tech-debt · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** shared (tenant)

### 0-8. Eight

**Type:** tech-debt · **Priority:** Low · **Status:** Open
**Autopilot:** $1 · **Risk:** low · **Complexity:** low · **Depends on:** #0-9 · **Follow-up of:** #0-9
**Touches:** escalation-service

### 0-10. Ten

**Type:** tech-debt · **Priority:** Low · **Status:** Open
**Autopilot:** proposed · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** frontend

### 0-11. Eleven

**Type:** tech-debt · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —

### 0-12. Twelve

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** high · **Complexity:** medium · **Depends on:** —
**Touches:** k8s (overlays/dev), ci (.github/scripts, .github/workflows/ci.yml)

### 0-13. Thirteen

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** incident-service (incident.api)

**Acceptance criteria.**
AC1. The endpoint answers 404 for another tenant.
AC2. The existing check .github/scripts/check-tenant-status-config.sh still passes.

### 0-14. Fourteen

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** root (CLAUDE.md "Commands")

### 0-15. Fifteen

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** high · **Complexity:** low · **Depends on:** —
**Touches:** root (mvnw, .mvn/wrapper)

### 0-16. Sixteen

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** high · **Complexity:** low · **Depends on:** —
**Touches:** k8s (overlays/dev), ci

### 0-17. Seventeen

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** high · **Complexity:** low · **Depends on:** —
**Touches:** root (plugins)

### 0-18. Eighteen

**Type:** bug · **Priority:** Low · **Status:** In progress — autopilot run 20261101-000000. Quotes **Status:** Open.
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** oncall-service

### 0-19. Nineteen

**Type:** secruity · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** oncall-service

### 0-24. Twenty-four

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** incident-service (incident.api), ci (the check of
.github/workflows/ci.yml)

### 0-25. Twenty-five

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** root (README.md (the Hardening section), CLAUDE.md), incident-service (incident.api)

### 0-26. Twenty-six

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:**
high · **Complexity:** medium · **Depends on:** #0-4
**Touches:** incident-service

### 0-29. Twenty-nine

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** #0-9,
	#0-9
**Touches:** incident-service,
	ci (.github/workflows/ci.yml)

### 0-30. Thirty

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:**
#0-4, #0-4
**Touches:** incident-service

### 0-31. Thirty-one

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** high ·
**Complexity:** high · **Depends on:** #0-9
**Touches:** incident-service

### 0-33. Thirty-three

**Type:** bug · **Priority:** Low · **Status:** Open
**Autopilot:** ready · **Risk:** high
**Complexity:** high · **Depends on:** #0-9
**Touches:** incident-service

### 0-32. Thirty-two

**Type:** bug · **Priority:** Low · **Status:**
Open
**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —
**Touches:** incident-service
EOF
}
backlog proposed
cat > BACKLOG-DONE.md <<'EOF'
| # | Title | Delivered in |
|---|---|---|
| 0-9 | Nine | PR #1 |
EOF

# with_lane [all|no-bug]: adds the High-bug lane's items (backlog #0-329) to the BACKLOG.md that backlog() wrote, in
# this table order: 0-22 a High bug waiting for the open #0-4, 0-20 and 0-21 two High bugs that can start, 0-23 a ready
# tech-debt of Priority High (no-bug: 0-23 alone). 0-1 is a Medium bug, so no other test meets the lane.
lane_item() {  # lane_item <n> <type> <depends on>: its table row on stdout, its section appended to $WORK/sections
    echo "| [0-$1](#0-$1-x) | Item $1 | $2 | High | Open |"
    { printf '\n### 0-%s. Item %s\n\n**Type:** %s · **Priority:** High · **Status:** Open\n' "$1" "$1" "$2"
      printf '**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** %s\n' "$3"
      printf '**Touches:** incident-service\n'; } >> "$WORK/sections"
}
with_lane() {
    local rows
    : > "$WORK/sections"
    if [ "${1:-all}" = all ]; then
        rows=$(lane_item 22 bug '#0-4'; lane_item 20 bug '—'; lane_item 21 bug '—'; lane_item 23 tech-debt '—')
    else
        rows=$(lane_item 23 tech-debt '—')
    fi
    ROWS=$rows awk '{ print } /^\| \[0-19\]/ { print ENVIRON["ROWS"] }' BACKLOG.md > BACKLOG.tmp \
        && mv BACKLOG.tmp BACKLOG.md && cat "$WORK/sections" >> BACKLOG.md
}

queue() {     # queue <item> ...   (rows in this order)
    { echo '# Execution queue'; echo; echo '<!-- queue:start -->'
      echo '| # | Item | Why here |'; echo '|---|---|---|'
      n=0; for item in "$@"; do n=$((n+1)); echo "| $n | #$item | because |"; done
      echo '<!-- queue:end -->'; } > .ai/plan/queue.md
}
extra_item() {  # extra_item <n> <touches>: a ready item appended to BACKLOG.md (backlog() writes the file anew)
    printf '\n### 0-%s. Item %s\n\n**Type:** bug · **Priority:** Low · **Status:** Open\n' "$1" "$1" >> BACKLOG.md
    printf '**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** —\n**Touches:** %s\n' "$2" >> BACKLOG.md
}
gqueue() {    # gqueue <group>:<item> ...   (rows in this order, the Group column second, as in a factory's queue; backlog #0-402)
    { echo '# Execution queue'; echo; echo '<!-- queue:start -->'
      echo '| # | Group | Item | Why here |'; echo '|---|---|---|---|'
      n=0; for gi in "$@"; do n=$((n+1)); echo "| $n | ${gi%%:*} | #${gi#*:} | because |"; done
      echo '<!-- queue:end -->'; } > .ai/plan/queue.md
}
human_item() {  # human_item <n> <type> <depends on> <touches>: a human-only item appended to BACKLOG.md (backlog #0-402)
    printf '\n### 0-%s. Item %s\n\n**Type:** %s · **Priority:** Low · **Status:** Open\n' "$1" "$1" "$2" >> BACKLOG.md
    printf '**Autopilot:** human-only · **Risk:** high · **Complexity:** low · **Depends on:** %s\n**Touches:** %s\n' "$3" "$4" >> BACKLOG.md
}
commit() { git add -A >/dev/null && git -c user.email=t@t -c user.name=t commit -q -m "${1:-x}" --allow-empty && git rev-parse HEAD; }
CQ=plugins/autopilot/scripts/check-queue.sh
NI=plugins/autopilot/scripts/next-item.sh

echo "check-queue"
expect_jq "no queue file is valid"         "$($CQ)" '.valid and (.present | not)'
queue 0-1 0-2 0-3;                         expect_jq "dependency before dependant"   "$($CQ)" '.valid and .openRows == 3'
queue 0-2 0-1;                             expect_jq "dependency queued after"       "$($CQ)" '(.valid | not) and (.errors | any(test("queued after")))'
queue 0-2;                                 expect_jq "dependency missing"            "$($CQ)" '(.valid | not) and (.errors | any(test("neither done nor queued")))'
# A finished item's section under "## Details" that holds a table row of the open 0-1: not a done row.
cp BACKLOG-DONE.md BACKLOG-DONE.bak
printf '\n## Details\n\n### 0-9. Nine\n\n| 0-1 | quoted in a table of its own | PR #2 |\n' >> BACKLOG-DONE.md
queue 0-2;                                 expect_jq "a row under Details is not done" "$($CQ)" '(.valid | not) and (.errors | any(test("neither done nor queued")))'
# Details long enough that a reader which stops at the heading would close the pipe on `cat` (SIGPIPE): the done table
# above it must still be read (0-9 done, so queueing it alone is valid).
for _ in $(seq 20000); do echo "filler line of a long finished section"; done >> BACKLOG-DONE.md
queue 0-9;                                 expect_jq "a long Details still reads the table" "$($CQ)" '.valid and .openRows == 0'
mv BACKLOG-DONE.bak BACKLOG-DONE.md
queue 0-7 0-3;                             expect_jq "shared next to others is fine" "$($CQ)" '.valid'
queue 0-5;                                 expect_jq "a human-only row is the owner's work: valid, no warning" "$($CQ)" '.valid and .openRows == 1 and .warnings == []'
# One queue for the owner and the autopilot (backlog #0-402): a human-only row is not held to the autopilot's rules (a
# design item, a protected path, a Touches naming another repository), but its dependencies are, both ways.
human_item 40 design '—' 'factory (plugins/autopilot/scripts), ci (.github/workflows/ci.yml)'
human_item 41 ci '#0-1' 'ci'
printf '\n### 0-43. Item 43\n\n**Type:** bug · **Priority:** Low · **Status:** Open\n**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** #0-40\n**Touches:** incident-service\n' >> BACKLOG.md
queue 0-40;                                expect_jq "human-only: design, a protected path, another repository: valid" "$($CQ)" '.valid and .warnings == []'
queue 0-41;                                expect_jq "human-only: its dependency must still be queued" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-41 depends on #0-1, which is neither done nor queued")))'
queue 0-41 0-1;                            expect_jq "human-only: its dependency queued after it" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-41 depends on #0-1, which is queued after it")))'
queue 0-43 0-40;                           expect_jq "a dependency on a human-only row queued after: refused" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-43 depends on #0-40, which is queued after it")))'
queue 0-40 0-43;                           expect_jq "a ready item after the human-only row it needs" "$($CQ)" '.valid and .openRows == 2'
gqueue 4a:0-40 4a:0-43 5:0-3;              expect_jq "a Group column: the items read, groups together" "$($CQ)" '.valid and .rows == 3 and .openRows == 3'
gqueue 4a:0-40 5:0-3 4a:0-43;              expect_jq "a group split by another row: refused" "$($CQ)" '(.valid | not) and (.errors | any(test("group 4a is split: its rows \\(1, 3\\)")))'
gqueue :0-1 :0-3;                          expect_jq "a Group column left empty: as without one" "$($CQ)" '.valid and .rows == 2'
# A second header row: it would remap the columns of every row after it, read as data by whoever reads the rendered
# table (review round 1 of #0-402). Here it would make the scripts read #0-3 from the Why here column.
gqueue 4a:0-40 4a:0-43; printf '| x | Item | why | #0-3 |\n' > "$WORK/late-header"
awk -v f="$WORK/late-header" '/^\| 2 \|/ { while ((getline l < f) > 0) print l } { print }' .ai/plan/queue.md > "$WORK/q" && mv "$WORK/q" .ai/plan/queue.md
expect_jq "a header row after the first: refused, the columns kept" "$($CQ)" \
    '(.valid | not) and (.errors | any(test("^row 2 names a column Item"))) and .rows == 2'
# An escaped pipe, one cell where the table is rendered, and a header naming a column twice: the scripts would read
# another item than the one the owner sees (the independent review of #0-402).
gqueue 4a:0-40 4a:0-43; awk '/^\| 1 \|/ { print "| 1 | 4a | #0-40 | why | more |"; next } { print }' .ai/plan/queue.md > "$WORK/q" && mv "$WORK/q" .ai/plan/queue.md
expect_jq "a row of more cells than the header: refused" "$($CQ)" \
    '(.valid | not) and (.errors | any(test("^row 1 has 5 cells, the header 4")))'
# Review round 3: an escaped pipe with one cell fewer keeps the count, and GitHub shows #0-43 as the Item; and a row
# without its leading pipe is one GitHub shows. Both are refused by the line of the file.
gqueue 4a:0-40 4a:0-43; awk '/^\| 1 \|/ { print "| 1 | g \\| #0-40 | #0-43 |"; next } { print }' .ai/plan/queue.md > "$WORK/q" && mv "$WORK/q" .ai/plan/queue.md
expect_jq "an escaped pipe, the cells as many as the header's: refused" "$($CQ)" \
    '(.valid | not) and (.errors | any(test("^line 6 of the file holds an escaped pipe")))'
gqueue 4a:0-40 4a:0-43; awk '/^\| 2 \|/ { sub(/^\| /, ""); print; next } { print }' .ai/plan/queue.md > "$WORK/q" && mv "$WORK/q" .ai/plan/queue.md
expect_jq "a row without its leading pipe: refused" "$($CQ)" \
    '(.valid | not) and (.errors | any(test("^line 7 of the file, between the markers, does not start with")))'
# Review round 4: the Item cell is the id alone; a comment GitHub hides, or a link, must not name the item.
gqueue 4a:0-40 4a:0-43; awk '/^\| 1 \|/ { print "| 1 | 4a | <!-- #0-43 --> #0-40 | why |"; next } { print }' .ai/plan/queue.md > "$WORK/q" && mv "$WORK/q" .ai/plan/queue.md
expect_jq "an Item cell with more than the id: refused" "$($CQ)" \
    '(.valid | not) and (.errors | any(test("^row 1 \\(1\\): no backlog item id: its Item cell must be exactly")))'
gqueue 4a:0-40 4a:0-43; awk '/^\| 1 \|/ { print "| 1 | 4a | 0-40 | why |"; next } { print }' .ai/plan/queue.md > "$WORK/q" && mv "$WORK/q" .ai/plan/queue.md
expect_jq "an Item cell of the id without its #: read" "$($CQ)" '.valid and .rows == 2'
{ echo '<!-- queue:start -->'; echo '| # | Item | Why here | Item |'; echo '|---|---|---|---|'
  echo '| 1 | #0-3 | why | #0-1 |'; echo '<!-- queue:end -->'; } > .ai/plan/queue.md
expect_jq "a header naming a column twice: refused" "$($CQ)" \
    '(.valid | not) and (.errors | any(test("the header names the column Item twice")))'
backlog proposed
queue 0-6;                                 expect_jq "design item queued"            "$($CQ)" '(.valid | not) and (.errors | any(test("design item")))'
queue 0-19;                                expect_jq "type with no branch prefix queued" "$($CQ)" '(.valid | not) and (.errors | any(test("type \\(Type: secruity\\) has no branch prefix")))'
queue 0-99;                                expect_jq "unknown item"                  "$($CQ)" '(.valid | not) and (.errors | any(test("neither an open item")))'
queue 0-1 0-1;                             expect_jq "item twice"                    "$($CQ)" '(.valid | not) and (.errors | any(test("queued 2 times")))'
queue 0-9 0-3;                             expect_jq "done item stays valid"         "$($CQ)" '.valid and .openRows == 1'
queue 0-10;                                expect_jq "unknown module"                "$($CQ)" '(.valid | not) and (.errors | any(test("unknown module")))'
queue 0-11;                                expect_jq "no Touches is a warning"       "$($CQ)" '.valid and (.warnings | any(test("not be measured")))'
queue 0-12;                                expect_jq "protected path in Touches"     "$($CQ)" '(.valid | not) and (.errors | any(test("#0-12 names \\.github in Touches")))'
queue 0-15;                                expect_jq "build config in Touches"       "$($CQ)" '(.valid | not) and (.errors | any(test("#0-15 names \\.mvn, mvnw ")))'
queue 0-16;                                expect_jq "a bare ci in Touches"          "$($CQ)" '(.valid | not) and (.errors | any(test("#0-16 names ci \\(no path given\\)")))'
queue 0-17;                                expect_jq "a directory without its slash" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-17 names plugins in")))'
queue 0-13 0-14;                           expect_jq "a criterion may refer to .github/; CLAUDE.md blocks are the implementer's" "$($CQ)" '.valid'
queue 0-4;                                 expect_jq "not-ready is a warning"        "$($CQ)" '.valid and (.warnings | any(test("queue stops at it")))'
# Touches read whole and split at its top-level commas (backlog #0-335, #0-201).
queue 0-25;                                expect_jq "nested parentheses: the modules, nothing inside" "$($CQ)" '.valid'
queue 0-24;                                expect_jq "a wrapped Touches: the path on its second line" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-24 names \\.github in Touches")))'
rm .ai/plan/queue.md
extra_item 27 'incident-service (incident.api); no API change, no migration'
expect_jq "an impact after a semicolon: a ready item refused with no queue" "$($CQ)" \
    '(.valid | not) and (.present | not) and (.errors | any(test("#0-27: unknown module \"incident-service ; no API change\" in Touches")))'
backlog proposed; extra_item 28 'incident-service (incident.api, root (CLAUDE.md)'
expect_jq "parentheses that do not balance: refused" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-28: its parentheses do not balance")))'
# An Autopilot field written under Touches (review round 3 of #0-335): read into Touches, so refused, never dropped.
backlog proposed; extra_item 34 'incident-service'; printf '**Depends on:** #0-4\n' >> BACKLOG.md
expect_jq "a Depends on under Touches is not dropped: the item is refused" "$($CQ)" '(.valid | not) and (.errors | any(test("#0-34: unknown module")))'
backlog proposed
printf '| 1 | #0-1 | x |\n' > .ai/plan/queue.md; expect_jq "markers missing"     "$($CQ)" '(.valid | not) and (.errors | any(test("queue:start")))'
printf '<!-- queue:start -->\n| # | Item | Why here |\n|---|---|---|\n| 1 | soon | x |\n<!-- queue:end -->\n' > .ai/plan/queue.md
expect_jq "row without an id"              "$($CQ)" '(.valid | not) and (.errors | any(test("no backlog item id")))'
queue 0-1; base=$(commit q1); rm .ai/plan/queue.md
expect_jq "--ref reads the commit, not the tree" "$($CQ --ref "$base")" '.valid and .present and .rows == 1'

echo "next-item"
rm -f .ai/plan/queue.md; base=$(commit noqueue)
expect_jq "no queue: priority order"            "$($NI "$base")" '.ok and .item == "#0-1" and .source == "priority" and .type == "bug" and .branchPrefix == "fix"'
expect_jq "manual item with an open dependency" "$($NI "$base" 0-2)" '.ok and .item == null and (.reason | test("waits for #0-1"))'
expect_jq "manual item that can start"          "$($NI "$base" 0-3)" '.ok and .item == "#0-3" and .source == "manual" and .modules == ["oncall-service"] and .risk == "low" and .complexity == "low" and .type == "tech-debt" and .branchPrefix == "refactor"'
expect_jq "manual item that is human-only"      "$($NI "$base" 0-5)" '.ok and .item == null and (.reason | test("not ready"))'
expect_jq "protected path in Touches: no start" "$($NI "$base" 0-12)" '.ok and .item == null and (.reason | test("Touches names \\.github, a path the autopilot may not write"))'
expect_jq "a criterion naming .github/: starts" "$($NI "$base" 0-13)" '.ok and .item == "#0-13"'
expect_jq "CLAUDE.md agent-editable: starts"    "$($NI "$base" 0-14)" '.ok and .item == "#0-14"'
# start-item.sh starts only an Open item: chosen here and refused there, it would come back on every run (#0-209).
expect_jq "ready but not Open: no start"        "$($NI "$base" 0-18)" '.ok and .item == null and (.reason | test("its status is not Open \\(Status: In progress"))'
# The branch's prefix comes from the type (backlog #0-195): a type with none is not chosen, not given a guessed prefix.
expect_jq "a type with no branch prefix: no start" "$($NI "$base" 0-19)" '.ok and .item == null and (.reason | test("its type \\(Type: secruity\\) has no branch prefix"))'
# A field line goes on to its next lines (backlog #0-335): the protected path and the dependency on them count.
expect_jq "a wrapped Touches: its protected path stops the start" "$($NI "$base" 0-24)" '.ok and .item == null and (.reason | test("Touches names \\.github"))'
expect_jq "a wrapped Autopilot line keeps its dependency" "$($NI "$base" 0-26)" '.ok and .item == null and (.reason | test("waits for #0-4"))'
expect_jq "nested parentheses: starts, with its modules" "$($NI "$base" 0-25)" '.ok and .item == "#0-25" and .modules == ["incident-service", "root"]'
# Review round 1 of #0-335: a tab, a line that starts with #0-N or with the Autopilot line's own field, a Type line.
expect_jq "a tab in a continuation: the protected path still counts" "$($NI "$base" 0-29)" '.ok and .item == null and (.reason | test("Touches names \\.github"))'
expect_jq "a continuation that starts with #0-4 is text, named once" "$($NI "$base" 0-30)" '.ok and .item == null and .reason == "#0-30 cannot start: waits for #0-4"'
expect_jq "a Complexity on a line of its own continues the Autopilot line" "$($NI "$base" 0-31)" '.ok and .item == "#0-31" and .risk == "high" and .complexity == "high"'
expect_jq "a field line without its closing dot: the values stay apart" "$($NI "$base" 0-33)" '.ok and .item == "#0-33" and .risk == "high" and .complexity == "high"'
expect_jq "a Type line is read alone, as start-item.sh reads it" "$($NI "$base" 0-32)" '.ok and .item == null and (.reason | test("its status is not Open \\(Status: none\\)"))'
extra_item 27 'incident-service (incident.api); no API change'; base=$(commit bad-touches)
expect_jq "a ready item whose Touches does not read: no start on any path" "$($NI "$base" 0-3)" '(.ok | not) and (.reasons[0] | test("invalid.*#0-27: unknown module"))'
backlog proposed; base=$(commit noqueue-again)
queue 0-3 0-1; base=$(commit q)
expect_jq "first queue row"                     "$($NI "$base")" '.ok and .item == "#0-3" and .source == "queue" and .position == 1'
queue 0-9 0-3 0-1; base=$(commit q1b)
expect_jq "done rows are skipped"               "$($NI "$base")" '.ok and .item == "#0-3" and .position == 2'
queue 0-4 0-1; base=$(commit q2)
expect_jq "a not-ready row stops the queue"     "$($NI "$base")" '.ok and .item == null and (.reason | test("#0-4")) and (.skipped[0].item == "#0-4")'
queue 0-3 0-1; base=$(commit q2b)
echo "fix/0-3-three" > "$WORK/open-prs"
expect_jq "an open PR stops the queue"          "$($NI "$base")" '.ok and .item == null and (.reason | test("in progress"))'
: > "$WORK/open-prs"
git branch -q refactor/0-3-left-over
expect_jq "a local branch is a lock too"        "$($NI "$base")" '.ok and .item == null'
git branch -q -D refactor/0-3-left-over
queue 0-9; base=$(commit q3)
expect_jq "queue done: no fallback"             "$($NI "$base")" '.ok and .item == null and (.reason | test("plan-backlog"))'
echo "one queue with the owner's rows (backlog #0-402)"
backlog proposed; human_item 40 design '—' 'factory (plugins/autopilot/scripts)'
printf '\n### 0-43. Item 43\n\n**Type:** bug · **Priority:** Low · **Status:** Open\n**Autopilot:** ready · **Risk:** low · **Complexity:** low · **Depends on:** #0-40\n**Touches:** incident-service\n' >> BACKLOG.md
gqueue 4a:0-40 5:0-3; base=$(commit human-first)
expect_jq "a human-only row is passed over: the next row starts" "$($NI "$base")" '.ok and .item == "#0-3" and .source == "queue" and .position == 2 and .skipped[0].item == "#0-40" and (.skipped[0].why | test("human-only"))'
# The owner's rows passed over are one entry, whatever their number (incident-platform backlog #0-414 AC1, AC2).
human_item 44 design '—' 'factory (plugins/autopilot/scripts)'; human_item 45 design '—' 'factory (plugins/autopilot/scripts)'
queue 0-3; base=$(commit no-owner-rows)
expect_jq "no human-only row before the row taken: no entry for them" "$($NI "$base")" '.ok and .item == "#0-3" and .skipped == []'
gqueue 4a:0-40 4a:0-44 5:0-3; base=$(commit two-owner-rows)
expect_jq "two human-only rows passed over: one entry, first and last, their count" "$($NI "$base")" \
    '.ok and .item == "#0-3" and (.skipped | length) == 1 and .skipped[0].item == "#0-40 … #0-44" and (.skipped[0].why | startswith("2 human-only rows, the owner'"'"'s"))'
gqueue 4a:0-40 4a:0-44 4a:0-45 5:0-3; base=$(commit three-owner-rows)
expect_jq "three human-only rows passed over: one entry" "$($NI "$base")" \
    '.ok and .item == "#0-3" and (.skipped | length) == 1 and .skipped[0].item == "#0-40 … #0-45" and (.skipped[0].why | startswith("3 human-only rows"))'
queue 0-40 0-3; base=$(commit one-owner-row)
expect_jq "one human-only row passed over: its own id, the count of one" "$($NI "$base")" \
    '.ok and .item == "#0-3" and .skipped == [{item: "#0-40", why: "1 human-only row, the owner'"'"'s: the autopilot passes over it"}]'
gqueue 4a:0-40 5:0-3 6:0-44; base=$(commit an-owner-row-after-the-head)
expect_jq "an owner's row after the row taken is not counted: only those before it" "$($NI "$base")" \
    '.ok and .item == "#0-3" and .skipped == [{item: "#0-40", why: "1 human-only row, the owner'"'"'s: the autopilot passes over it"}]'
queue 0-40 0-44 0-45 0-43 0-3; base=$(commit owners-before-a-waiting-head)
expect_jq "three owner's rows before a head that cannot start: one entry for them, the head its own" "$($NI "$base")" \
    '.ok and .item == null and (.skipped | length) == 2 and .skipped[0].item == "#0-40 … #0-45" and .skipped[1].item == "#0-43" and (.skipped[1].why | test("waits for #0-40"))'
queue 0-40 0-44; base=$(commit only-owner-rows)
expect_jq "only the owner's rows left: the reason as before, one entry for them" "$($NI "$base")" \
    '.ok and .item == null and (.reason | test("the 2 not done are human-only")) and .skipped == [{item: "#0-40 … #0-44", why: "2 human-only rows, the owner'"'"'s: the autopilot passes over them"}]'
queue 0-40 0-43 0-3; base=$(commit human-dependant)
expect_jq "a row that needs a human-only item waits, and stops the queue" "$($NI "$base")" \
    '.ok and .item == null and (.reason | test("#0-43 \\(row 2\\), cannot start: waits for #0-40")) and .skipped[0].item == "#0-40" and .skipped[1].item == "#0-43"'
queue 0-40; base=$(commit human-only-left)
expect_jq "only human-only rows left: nothing starts, and it says why" "$($NI "$base")" \
    '.ok and .item == null and (.reason | test("the 1 not done are human-only"))'
expect_jq "a human-only item named by the owner: not started" "$($NI "$base" 0-40)" '.ok and .item == null and (.reason | test("not ready"))'
backlog ready; queue 0-3; base=$(commit followup)
expect_jq "a ready follow-up of a done parent goes first" "$($NI "$base")" '.ok and .item == "#0-8" and .source == "follow-up" and .followUpOf == "0-9"'

echo "the High-bug lane (backlog #0-329)"
with_lane; base=$(commit followup-and-lane)
expect_jq "a ready follow-up goes before a High bug" "$($NI "$base")" '.ok and .item == "#0-8" and .source == "follow-up"'
backlog proposed; with_lane; queue 0-3; base=$(commit lane)
expect_jq "a High bug goes before the queue, the first that can start" "$($NI "$base")" \
    '.ok and .item == "#0-20" and .source == "high-bug" and .type == "bug" and .branchPrefix == "fix" and .position == null'
expect_jq "a High bug passed over is named in skipped" "$($NI "$base")" \
    '.skipped == [{item: "#0-22", why: "waits for #0-4"}]'
echo "fix/0-20-twenty" > "$WORK/open-prs"
expect_jq "a High bug with an open PR is passed over" "$($NI "$base")" '.ok and .item == "#0-21" and .source == "high-bug"'
printf 'fix/0-20-twenty\nfix/0-21-twenty-one\n' > "$WORK/open-prs"
expect_jq "no High bug can start: the queue goes on, each named" "$($NI "$base")" \
    '.ok and .item == "#0-3" and .source == "queue" and .position == 1 and ([.skipped[].item] | sort) == ["#0-20", "#0-21", "#0-22"]'
# The owner's rows and the High bugs passed over in one answer: one entry for the rows, first, then each bug its own
# (incident-platform backlog #0-414 AC2).
human_item 40 design '—' 'factory (plugins/autopilot/scripts)'; human_item 44 design '—' 'factory (plugins/autopilot/scripts)'
gqueue 4a:0-40 4a:0-44 5:0-3; base=$(commit lane-and-owner-rows)
expect_jq "the owner's rows and the High bugs passed over: one entry for the rows, each bug its own" "$($NI "$base")" \
    '.ok and .item == "#0-3" and (.skipped | length) == 4 and .skipped[0].item == "#0-40 … #0-44" and ([.skipped[1:][].item] | sort) == ["#0-20", "#0-21", "#0-22"]'
: > "$WORK/open-prs"
rm .ai/plan/queue.md; base=$(commit lane-noqueue)
expect_jq "no queue: a High bug before another High item" "$($NI "$base")" '.ok and .item == "#0-20" and .source == "high-bug"'
backlog proposed; with_lane no-bug; queue 0-3; base=$(commit lane-nobug)
expect_jq "a High tech-debt and a Medium bug stay in the queue" "$($NI "$base")" '.ok and .item == "#0-3" and .source == "queue"'
rm .ai/plan/queue.md; base=$(commit lane-nobug-noqueue)
expect_jq "no queue, no High bug: priority as before" "$($NI "$base")" '.ok and .item == "#0-23" and .source == "priority"'
backlog proposed; queue 0-2; base=$(commit badqueue)
expect_jq "invalid queue on the base: no start" "$($NI "$base")" '(.ok | not) and (.reasons[0] | test("invalid"))'
queue 0-3; base=$(commit q4); touch "$WORK/gh-fails"
expect_jq "gh failure: fail closed"             "$($NI "$base")" '(.ok | not) and (.reasons[0] | test("gh pr list"))'
rm -f "$WORK/gh-fails"
expect_jq "short sha refused"                   "$($NI "${base:0:12}")" '(.ok | not)'
expect_jq "malformed item refused"              "$($NI "$base" '0-3;x')" '(.ok | not)'
printf '\n#0-3 changed in the working tree\n' >> BACKLOG.md   # a paragraph of its own: on the line under Touches it would continue it (#0-335)
expect_jq "the working copy is ignored"         "$($NI "$base")" '.ok and .item == "#0-3"'
git rm -q .ai/rules/protected-paths.md; base=$(commit noprotected)
expect_jq "no protected-path list: fail closed"  "$($NI "$base" 0-3)" '(.ok | not) and (.reasons[0] | test("protected-paths.md"))'
expect_jq "no list: the queue check fails closed" "$($CQ)" '(.valid | not) and (.errors[0] | test("protected-paths.md"))'

echo "the product's configuration (backlog #0-344)"
mkdir -p .ai/rules && cp "$SRC"/.ai/rules/protected-paths.md .ai/rules/   # an earlier case removed it
cp .factory/autopilot.json "$WORK/cfg.keep"
jq '.branchPrefixes.bug = "bugfix"' "$WORK/cfg.keep" > .factory/autopilot.json; base=$(commit cfg-prefix)
expect_jq "the configured branch prefix is the one given" "$($NI "$base" 0-1)" '.ok and .item == "#0-1" and .branchPrefix == "bugfix"'
jq '.modules -= ["oncall-service"]' "$WORK/cfg.keep" > .factory/autopilot.json; queue 0-3; base=$(commit cfg-modules)
expect_jq "a Touches module the configuration does not name is unknown" "$($CQ --ref "$base")" \
    '(.valid | not) and (.errors | any(test("oncall-service")))'
rm -f .factory/autopilot.json; base=$(commit cfg-gone)   # the queue of 0-3 stays: with none the check has nothing to read
expect_jq "no configuration: check-queue refuses (fail closed)" "$($CQ --ref "$base")" \
    '(.valid | not) and (.errors | any(test("autopilot.json is missing")))'
expect_jq "no configuration: next-item refuses (fail closed)" "$($NI "$base")" \
    '(.ok | not) and (.reasons | any(test("on the base commit: the configuration is not usable")))'
printf '{"version":1}\n' > .factory/autopilot.json; base=$(commit cfg-bad)
expect_jq "an invalid configuration: next-item names why" "$($NI "$base")" \
    '(.ok | not) and (.reasons | any(test("missing field modules")))'
cp "$WORK/cfg.keep" .factory/autopilot.json; rm -f .ai/plan/queue.md; base=$(commit cfg-back)

echo "a backlog over one argument's limit (incident-platform backlog #0-407)"
# Linux takes at most 128 KiB in one argument (MAX_ARG_STRLEN); the items of a long BACKLOG.md went to jq as one, and
# both scripts failed with "Argument list too long" on CI's Linux, not on a Mac. 400 ready items, each with a long
# Touches, make the items far larger than that; the file's size is checked, so the case cannot shrink unseen.
backlog proposed   # with "ready", 0-8 is a follow-up and goes before the queue
long=$(printf 'the incident handling of this item, read whole by the parser %.0s' 1 2 3 4 5 6)
for n in $(seq 100 499); do extra_item "$n" "incident-service ($long)"; done
queue 0-3; base=$(commit long-backlog)
size=$(wc -c < BACKLOG.md | tr -d " ")
if [ "$size" -gt 196608 ]; then ok "the long BACKLOG.md holds $size bytes"; else fail "the long BACKLOG.md holds only $size bytes"; fi
expect_jq "a long backlog: check-queue reads it" "$($CQ --ref "$base")" '.valid and .present'
expect_jq "a long backlog: next-item chooses from it" "$($NI "$base")" '.ok and .item == "#0-3" and .source == "queue"'
rm -f .ai/plan/queue.md; backlog proposed; base=$(commit long-backlog-back)

echo "the lock rule against its cases (backlog #0-278 AC11)"
# next-item.sh's own definition (_backlog.sh, LOCKED_BY_JQ) run on every case of the fixture the dispatcher's test reads
# too (dispatcher/test/item-lock.test.mjs): the two sides of the rule agree on the same names. A case file read whole or not at all.
LOCK_CASES=$SRC/plugins/autopilot/tests/fixtures/item-lock-branches.tsv
# shellcheck source=../scripts/_backlog.sh
LOCKED_BY_JQ=$(. "$SRC/plugins/autopilot/scripts/_backlog.sh" && printf '%s' "$LOCKED_BY_JQ")
cases=0
while IFS=$'\t' read -r item branch want extra; do
    case "$item" in '#'*|'') continue ;; esac
    cases=$((cases+1))
    if [ -n "${extra:-}" ] || [ -z "$branch" ] || { [ "$want" != held ] && [ "$want" != free ]; }; then
        fail "a malformed case in item-lock-branches.tsv: $item $branch $want"; continue
    fi
    got=$(jq -n --arg id "$item" --arg b "$branch" '[$b] as $locks | '"$LOCKED_BY_JQ"' if lockedBy($id) == null then "free" else "held" end') \
        || { fail "jq could not run the lock rule on $item $branch"; continue; }
    [ "$got" = "\"$want\"" ] || fail "lock: $item by $branch is $got, the case says $want"
done < "$LOCK_CASES"
if [ "$cases" -ge 10 ]; then echo "  ok: the lock rule agrees with all $cases cases of item-lock-branches.tsv"
else fail "item-lock-branches.tsv holds $cases cases, fewer than its 10"; fi

if [ "$failures" -gt 0 ]; then echo "$failures queue test(s) failed"; exit 1; fi
echo "All queue tests passed."
