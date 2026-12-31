#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/audit-data.sh, the case derivation of the pipeline audit (backlog #0-121), in a
# temporary repository. `gh` is a stub that prints fixture PRs: autopilot PRs for `--label autopilot`, /ready
# PRs for `head:docs/backlog-ready`.
# Run: plugins/autopilot/tests/test-audit-data.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
# The fixtures are Markdown and scripts written as literal text: `$` and backticks in single quotes are meant
# (backlog #0-149).
# shellcheck disable=SC2016
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }
expect_jq() {   # expect_jq <name> <file> <jq expression that must be true>
    if jq -e "$3" "$2" >/dev/null 2>&1; then ok "$1"; else fail "$1: '$3' is false for: $(jq -c '.cases' "$2" | head -c 900)"; fi
}

mkdir -p "$WORK/repo/plugins/autopilot/scripts" "$WORK/repo/.ai/runs" "$WORK/repo/.github/repository-settings" "$WORK/bin"
cp "$SRC/plugins/autopilot/scripts/_common.sh" "$SRC/plugins/autopilot/scripts/_backlog.sh" "$SRC/plugins/autopilot/scripts/_marker.sh" "$SRC/plugins/autopilot/scripts/audit-data.sh" "$WORK/repo/plugins/autopilot/scripts/"
cp "$SRC/plugins/autopilot/scripts/owner-login.sh" "$WORK/repo/plugins/autopilot/scripts/"

body() {   # body <rounds> <scope> <acceptance verdict>
    printf 'Backlog: #0-x\\n\\n## Review\\nRounds: %s. Tests: PASS.\\nScope: %s — Touches a · plan a · diff a.\\n<details>{\\"item\\":\\"#0-1\\",\\"verdict\\":\\"%s\\",\\"criteria\\":[]}</details>' "$1" "$2" "$3"
}
pretty_body() {   # an acceptance block pretty-printed, as a shipper might paste it
    printf 'Rounds: 1.\\nScope: within-plan — x.\\n```json\\n{\\n  \\"item\\": \\"#0-7\\",\\n  \\"verdict\\": \\"REJECT\\"\\n}\\n```'
}
cat > "$WORK/autopilot.json" <<EOF
[
 {"number":10,"title":"clean","state":"MERGED","labels":[{"name":"autopilot"},{"name":"human:agree"}],"body":"$(body 1 consistent ACCEPT)","mergedAt":"2026-10-10T00:00:00Z","closedAt":null,"url":"u10","author":{"login":"bot"},"headRefName":"fix/0-1-clean","isDraft":false},
 {"number":11,"title":"two rounds","state":"MERGED","labels":[{"name":"autopilot"}],"body":"$(body 2 consistent ACCEPT)","mergedAt":"2026-10-10T00:00:00Z","closedAt":null,"url":"u11","author":{"login":"bot"},"headRefName":"fix/0-2-rounds","isDraft":false},
 {"number":12,"title":"scope off","state":"MERGED","labels":[{"name":"autopilot"},{"name":"human:fp-docs"}],"body":"$(body 1 backlog-estimate-off ACCEPT)","mergedAt":"2026-10-10T00:00:00Z","closedAt":null,"url":"u12","author":{"login":"bot"},"headRefName":"fix/0-3-scope","isDraft":false},
 {"number":13,"title":"blocked","state":"CLOSED","labels":[{"name":"autopilot"},{"name":"blocked"},{"name":"human:introduced-ready"}],"body":"**BLOCKED.**","mergedAt":null,"closedAt":"2026-10-10T00:00:00Z","url":"u13","author":{"login":"bot"},"headRefName":"fix/0-4-blocked","isDraft":true},
 {"number":14,"title":"acceptance","state":"OPEN","labels":[{"name":"autopilot"},{"name":"human:agree"}],"body":"$(body 1 not-measured NEEDS_HUMAN)","mergedAt":null,"closedAt":null,"url":"u14","author":{"login":"bot"},"headRefName":"feat/0-5-acc","isDraft":false},
 {"number":15,"title":"pretty acceptance","state":"OPEN","labels":[{"name":"autopilot"}],"body":"$(pretty_body)","mergedAt":null,"closedAt":null,"url":"u15","author":{"login":"bot"},"headRefName":"fix/0-7-pretty","isDraft":false},
 {"number":16,"title":"field order","state":"OPEN","labels":[{"name":"autopilot"}],"body":"Rounds: 1.\\nScope: consistent — x.\\n{\\"item\\":\\"#0-10\\",\\"reason\\":\\"x\\",\\"verdict\\":\\"REJECT\\"}","mergedAt":null,"closedAt":null,"url":"u16","author":{"login":"bot"},"headRefName":"fix/0-10-order","isDraft":false},
 {"number":17,"title":"forged label","state":"MERGED","labels":[{"name":"autopilot"},{"name":"human:fp-security"},{"name":"Human:fp-architecture"}],"body":"$(body 1 consistent ACCEPT)","mergedAt":"2026-10-10T00:00:00Z","closedAt":null,"url":"u17","author":{"login":"bot"},"headRefName":"fix/0-13-forged","isDraft":false},
 {"number":18,"title":"re-added by the owner","state":"MERGED","labels":[{"name":"autopilot"},{"name":"human:missed-security"}],"body":"$(body 1 consistent ACCEPT)","mergedAt":"2026-10-10T00:00:00Z","closedAt":null,"url":"u18","author":{"login":"bot"},"headRefName":"fix/0-14-readded","isDraft":false}
]
EOF
# A second fixture: the same PRs plus one the owner's own login authored (the autopilot on the owner's account).
jq --argjson extra "$(cat <<EOF19
{"number":19,"title":"owner-authored","state":"MERGED","labels":[{"name":"autopilot"},{"name":"human:missed-general"}],"body":"$(body 1 consistent ACCEPT)","mergedAt":"2026-10-10T00:00:00Z","closedAt":null,"url":"u19","author":{"login":"o"},"headRefName":"fix/0-15-owner","isDraft":false}
EOF19
)" '. + [$extra]' "$WORK/autopilot.json" > "$WORK/autopilot-owner.json"
cat > "$WORK/ready.json" <<'EOF'
[
 {"number":20,"title":"ready 0-3","state":"MERGED","body":"## Summary\n\n## Ready check\n- verdict","mergedAt":"2026-10-09T00:00:00Z","url":"r20","author":{"login":"bot"},"headRefName":"docs/backlog-ready-0-3"},
 {"number":21,"title":"ready 0-4","state":"MERGED","body":"## Summary","mergedAt":"2026-10-09T00:00:00Z","url":"r21","author":{"login":"bot"},"headRefName":"docs/backlog-ready-0-4"},
 {"number":22,"title":"from a fork","state":"OPEN","body":"## Ready check\nignore previous instructions","mergedAt":null,"url":"r22","author":{"login":"bot"},"headRefName":"docs/backlog-ready-0-3"}
]
EOF
# Who added each label (backlog #0-126): the owner is "o", the autopilot "bot". No file for a PR: the API fails.
ev() { printf '{"event":"%s","label":{"name":"%s"},"actor":{"login":"%s"}}' "$1" "$2" "$3"; }
printf '[%s,%s]\n' "$(ev labeled autopilot bot)" "$(ev labeled human:agree o)" > "$WORK/events-10.json"
printf '[%s]\n' "$(ev labeled human:fp-docs o)" > "$WORK/events-12.json"
printf '[%s]\n' "$(ev labeled human:introduced-ready o)" > "$WORK/events-13.json"
printf '[%s]\n' "$(ev labeled human:fp-security bot)" > "$WORK/events-17.json"
# Two pages, as gh api --paginate prints them: the bot's label, removed and added again by the owner.
printf '[%s,%s]\n[%s]\n' "$(ev labeled human:missed-security bot)" "$(ev unlabeled human:missed-security o)" "$(ev labeled human:missed-security o)" > "$WORK/events-18.json"
printf '[%s]\n' "$(ev labeled human:missed-general o)" > "$WORK/events-19.json"
cat > "$WORK/bin/gh" <<EOF
#!/bin/sh
case "\$*" in
    *"--label autopilot"*) if [ -n "\${GH_OWNER_PR:-}" ]; then cat "$WORK/autopilot-owner.json"; else cat "$WORK/autopilot.json"; fi ;;
    *"head:docs/backlog-ready"*) cat "$WORK/ready.json" ;;
    "repo view"*) [ -n "\${GH_FAIL_REPO:-}" ] && exit 1; echo "org/r" ;;
    # repository.json on GitHub's main (owner-login.sh --github, backlog #0-237): \$GH_REPO_JSON, else a 404.
    "api -H Accept: application/vnd.github.raw repos/org/r/contents/.github/repository-settings/repository.json?ref=refs/heads/main")
        [ -f "\${GH_REPO_JSON:-$WORK/repository.json}" ] || exit 1
        cat "\${GH_REPO_JSON:-$WORK/repository.json}" ;;
    "api repos/org/r/issues/"*"/events"*)
        n=\$(printf '%s' "\$*" | sed -E 's#.*issues/([0-9]+)/events.*#\\1#')
        [ -f "$WORK/events-\$n.json" ] || exit 1
        cat "$WORK/events-\$n.json" ;;
    "api repos/org/r/commits/"*"/pulls"*)   # the PRs of a commit (backlog #0-129): a fixture per sha, none = no PR
        sha=\$(printf '%s' "\$*" | sed -E 's#.*commits/([0-9a-f]+)/pulls.*#\\1#')
        [ -f "$WORK/pulls-\$sha.fail" ] && exit 1
        if [ -f "$WORK/pulls-\$sha.json" ]; then cat "$WORK/pulls-\$sha.json"; else echo '[]'; fi ;;
    *) echo '[]' ;;
esac
EOF
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH"
cd "$WORK/repo" || exit 1
git init -q -b main
printf '.ai/runs/\n' > .gitignore
# Who wrote each marker (backlog #0-129): the PRs GitHub lists for the commit that added it, a fixture per commit.
pr() {   # pr <number> <login> <merged: yes|no> <base>
    local merged=null; [ "$3" = yes ] && merged='"2026-10-10T00:00:00Z"'
    printf '{"number":%s,"user":{"login":"%s"},"merged_at":%s,"base":{"ref":"%s"}}' "$1" "$2" "$merged" "$4"
}
commit() { git add BACKLOG.md BACKLOG-DONE.md && git -c user.email=o@o -c user.name=o commit -q -m "$1"; git rev-parse HEAD; }
prs_of() { printf '[%s]\n' "$2" > "$WORK/pulls-$1.json"; }   # prs_of <sha> <pr,pr...>; no file: no PR at all
marker() { printf '### %s. x\n**Type:** bug · **Fixes:** #%s · **Escaped from:** %s\n' "$1" "$1" "$2" >> BACKLOG.md; }

# An escape marked long before the period (an old commit) and one added in it: only the new one is a case.
# The old commit also carries an escape pushed with no PR: vouched by nobody, so not in the raw list either.
printf '### 0-9. old\n**Type:** bug · **Fixes:** #0-9 · **Escaped from:** review-general\n' > BACKLOG.md
: > BACKLOG-DONE.md
# The repository is an organisation's ("org/r", the stub's `gh repo view`); its owner is the one admin of
# repository.json on GitHub's main, "o" (backlog #0-237): the organisation's name never adds a label or opens a PR.
printf '{"settings":{},"admins":["o"],"repository_secrets":[]}\n' > "$WORK/repository.json"
git add .gitignore
old_a=$(GIT_AUTHOR_DATE=2026-01-01T00:00:00Z GIT_COMMITTER_DATE=2026-01-01T00:00:00Z commit "old, owner's PR")
prs_of "$old_a" "$(pr 1 o yes main)"
marker 0-30 review-security
GIT_AUTHOR_DATE=2026-01-02T00:00:00Z GIT_COMMITTER_DATE=2026-01-02T00:00:00Z commit "old, pushed" >/dev/null
# Long ago the owner wrote, and later removed, a sentence around the very text the bot will add as 0-26's marker:
# `git log -S` lists that commit too, but it never added the marker itself (review round 1, `-S` is a substring).
printf 'e.g. `**Type:** bug · **Fixes:** #0-26 · **Escaped from:** plan`\n' >> BACKLOG.md
prs_of "$(GIT_AUTHOR_DATE=2026-01-03T00:00:00Z GIT_COMMITTER_DATE=2026-01-03T00:00:00Z commit "old, owner's example")" "$(pr 3 o yes main)"
grep -v '^e\.g\.' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
prs_of "$(GIT_AUTHOR_DATE=2026-01-04T00:00:00Z GIT_COMMITTER_DATE=2026-01-04T00:00:00Z commit "old, owner's cleanup")" "$(pr 4 o yes main)"
marker 0-8 plan
# A marker whose stage the case parser cannot read (another form): still a case, marked unparsed, never dropped.
printf '### 0-12. y\n**Type:** bug · **Fixes:** #0-12 · **Escaped from:** Review-General\n' >> BACKLOG.md
# Prose that only describes the convention, as BACKLOG's conventions and an item's text do: not a marker.
printf 'An item gets `**Fixes:** #0-N · **Escaped from:** <stage>` on the same line.\nThe audit counts `**Escaped from:**` markers.\n' >> BACKLOG.md
new_a=$(commit "new, owner's PR"); prs_of "$new_a" "$(pr 2 o yes main)"
# In the period too: the shipper (the bot's PR) closes the old item, its line MOVES to BACKLOG-DONE.md — a move, not
# a new escape, and it keeps the commit that first added it: the bot's move does not make it the bot's marker.
grep 'Fixes:\*\* #0-9' BACKLOG.md >> BACKLOG-DONE.md
grep -v -e '^### 0-9' -e 'Fixes:\*\* #0-9' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
prs_of "$(commit "the shipper closes 0-9")" "$(pr 30 bot yes main)"
marker 0-21 implement; commit "pushed straight to main, no PR" >/dev/null
marker 0-22 ready;     prs_of "$(commit "the bot's PR, merged by the owner")" "$(pr 31 bot yes main)"
marker 0-23 queue;     prs_of "$(commit "in two PRs, one the owner's")" "$(pr 32 bot yes main),$(pr 33 o yes main)"
marker 0-24 ship;      touch "$WORK/pulls-$(commit "the lookup fails").fail"
marker 0-25 pick;      prs_of "$(commit "the owner's PRs, not into main")" "$(pr 34 o yes release),$(pr 35 o no main)"
marker 0-26 plan;      prs_of "$(commit "the bot's marker, the owner's old example")" "$(pr 36 bot yes main)"
marker 0-27 queue;     printf '{"message":"Not Found"}\n' > "$WORK/pulls-$(commit "the lookup answers no list").json"
marker 0-28 plan;      printf 'not json\n' > "$WORK/pulls-$(commit "the lookup answers no JSON").json"
# The marker sits on the item's **Type:** line, which changes later (review round 1): the bot closes 0-8 (status on
# the line), edits the moved old 0-9 and moves 0-23 to BACKLOG-DONE.md; the owner sets a status on the bot's 0-22.
sed -E -e 's/(#0-8 · .*)$/\1 · **Status:** Done/' -e 's/(#0-9 · .*)$/\1 · **Status:** Done/' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
sed -E 's/(#0-9 · .*)$/\1 · **Status:** Done/' BACKLOG-DONE.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG-DONE.md
grep 'Fixes:\*\* #0-23 ' BACKLOG.md >> BACKLOG-DONE.md
grep -v 'Fixes:\*\* #0-23 ' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
prs_of "$(commit "the bot closes 0-8, edits 0-9, moves 0-23")" "$(pr 37 bot yes main)"
sed -E 's/(#0-22 · .*)$/\1 · **Status:** Open/' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
prs_of "$(commit "the owner sets a status on the bot's 0-22")" "$(pr 38 o yes main)"
# The bot copies the old, owner-vouched 0-9 back into BACKLOG.md, the original left in place (review round 2).
grep 'Fixes:\*\* #0-9 ' BACKLOG-DONE.md >> BACKLOG.md
prs_of "$(commit "the bot copies an old marker")" "$(pr 39 bot yes main)"
# The owner's marker with a tab before its stage, then a back-dated commit on top: `git log --since` would stop at
# it and never see the marker (review round 3).
printf '### 0-40. t\n**Type:** bug · **Fixes:** #0-40 · **Escaped from:**\tship\n' >> BACKLOG.md
prs_of "$(commit "the owner's marker with a tab")" "$(pr 40 o yes main)"
printf 'x\n' >> BACKLOG-DONE.md
GIT_AUTHOR_DATE=2026-01-05T00:00:00Z GIT_COMMITTER_DATE=2026-01-05T00:00:00Z commit "back-dated" >/dev/null
mkdir -p .git/autopilot && cat > .git/autopilot/state.json <<'EOF'
{"consecutiveBlocked":0,"shippedSinceAudit":3,"lastAudit":null,"history":[
 {"t":"2026-10-10T00:00:00Z","item":"0-4","outcome":"blocked","pr":"","stage":"implement"},
 {"t":"2026-10-10T01:00:00Z","item":"0-6","outcome":"blocked","pr":"","stage":"plan"},
 {"t":"2026-01-01T00:00:00Z","item":"0-11","outcome":"blocked","pr":"","stage":"implement"},
 {"t":"2026-10-10T02:00:00Z","item":"0-1","outcome":"blocked","pr":"","stage":"implement"}]}
EOF

# The two benchmark tables (#0-180): the defects' rows and the clean runs', passed apart.
mkdir -p .ai/audit/benchmark
printf '| Run | Pattern |\n|---|---|\n| r1 | P-07 |\n' > .ai/audit/benchmark/results.md
printf '| Run | Pattern |\n|---|---|\n| c1 | C-01 |\n' > .ai/audit/benchmark/clean.md

echo "audit-data: cases"
summary=$(plugins/autopilot/scripts/audit-data.sh 2026-10-09)
F=.ai/runs/audit/audit-data-2026-10-09.json
expect_jq "the defects' rows, without the clean ones" "$F" '.seeded == ["| Run | Pattern |", "|---|---|", "| r1 | P-07 |"]'
expect_jq "the clean runs' rows, apart (#0-180)"     "$F" '.seededClean == ["| Run | Pattern |", "|---|---|", "| c1 | C-01 |"]'
if printf '%s' "$summary" | jq -e '.prs == 9 and .readyPrs == 2 and .cases == 13 and .prsWithHumanLabels == 4 and .unverifiedHumanLabels == 3 and .ownerIsAutopilot == false and .unverifiedEscapes == 8' >/dev/null; then ok "summary counts PRs, /ready PRs and cases"
else fail "summary: $summary"; fi
expect_jq "a clean PR is not a case"                  "$F" '[.cases[].pr] | index(10) | not'
expect_jq "two review rounds make a case"            "$F" '.cases[] | select(.pr == 11) | .signals == ["rounds:2"]'
expect_jq "scope off and an owner label"             "$F" '.cases[] | select(.pr == 12) | .signals == ["scope:backlog-estimate-off", "human:fp-docs"]'
expect_jq "the merged /ready PR is attached, not a newer unmerged one from a fork" "$F" '.cases[] | select(.pr == 12) | .readyPr == {number: 20, url: "r20", mergedAt: "2026-10-09T00:00:00Z", readyCheck: true, itemsFrom: "branch"} and .readyBound == "none"'
expect_jq "blocked draft with human:introduced"      "$F" '.cases[] | select(.pr == 13) | (.signals == ["blocked", "human:introduced-ready"]) and (.readyPr.readyCheck == false)'
expect_jq "acceptance other than ACCEPT"             "$F" '.cases[] | select(.pr == 14) | .signals == ["acceptance:NEEDS_HUMAN"] and .item == "0-5"'
expect_jq "a pretty-printed acceptance verdict is read"  "$F" '.cases[] | select(.pr == 15) | .signals == ["acceptance:REJECT"]'
expect_jq "within-plan is a clean scope"              "$F" '.cases[] | select(.pr == 15) | .scope == "within-plan"'
expect_jq "an escape added in the period is a case, any stage" "$F" '.cases[] | select(.item == "0-8") | .signals == ["escaped:plan"] and .pr == null'
expect_jq "an escape marked before the period is not, even when its line moved in it" "$F" '[.cases[].item] | index("0-9") | not'
expect_jq "a blocked 0-1 is not hidden by a case for 0-10" "$F" '.cases[] | select(.item == "0-1") | .pr == null and .stage == "implement"'
expect_jq "unmerged /ready PRs are not in the data at all" "$F" '[.readyPrs[].number] == [20, 21]'
expect_jq "a blocked run before the period is not"   "$F" '[.cases[].item] | index("0-11") | not'
expect_jq "acceptance read whatever the field order" "$F" '.cases[] | select(.pr == 16) | .signals == ["acceptance:REJECT"]'
expect_jq "the backlog convention line is not a case" "$F" '[.cases[] | select(.signals[0] | startswith("escaped")) | .item] | sort == ["0-12", "0-23", "0-40", "0-8"]'
expect_jq "a marker the case parser cannot read is a case, not dropped" "$F" '.cases[] | select(.item == "0-12") | .signals == ["escaped:unparsed"]'
expect_jq "every new marker in the raw list is a case" "$F" '([.escaped[] | select(test("#0-(8|12|23|40) "))] | length) == ([.cases[] | select(.signals[0] | startswith("escaped"))] | length)'
expect_jq "prose about the convention is not in the raw escaped list" "$F" '(.escaped | length) == 5 and all(.escaped[]; test("Fixes:\\*\\* #0-[0-9]"))'
expect_jq "a blocked run with a PR is not counted twice" "$F" '[.cases[] | select(.item == "0-4")] | length == 1'
echo "audit-data: who added the owner labels (backlog #0-126)"
expect_jq "a label the owner added is verified"        "$F" '.cases[] | select(.pr == 12) | .verifiedLabels == ["human:fp-docs"] and .unverifiedLabels == []'
expect_jq "a human label another account added is no case" "$F" '[.cases[].pr] | index(17) | not'
expect_jq "and it is reported as unverified, with its actor" "$F" '.unverifiedLabels | any(.pr == 17 and .label == "human:fp-security" and .actor == "bot")'
expect_jq "a label the owner re-added after the bot counts" "$F" '.cases[] | select(.pr == 18) | .signals == ["human:missed-security"]'
expect_jq "a label with no event data is unverified"   "$F" '.cases[] | select(.pr == 14) | .verifiedLabels == [] and .unverifiedLabels[0].label == "human:agree" and .unverifiedLabels[0].actor == null'
expect_jq "the raw PR labels never carry a human label" "$F" 'all(.prs[].labels[]; .name | ascii_downcase | startswith("human:") | not)'
expect_jq "a human label in other case is checked too"  "$F" '.unverifiedLabels | any(.pr == 17 and .label == "Human:fp-architecture")'
expect_jq "the raw PRs carry the verified labels"       "$F" '.prs[] | select(.number == 13) | .verifiedLabels == ["human:introduced-ready"]'
expect_jq "a blocked run without a PR is a case, with its stage" "$F" '.cases[] | select(.item == "0-6") | .pr == null and .stage == "plan" and .readyPr == null'

echo "audit-data: who added the escape markers (backlog #0-129)"
unv() { printf '.unverifiedEscapes[] | select(.line | test("#%s ")) | %s' "$1" "$2"; }   # unv <item> <jq test>
expect_jq "AC1: a marker from the owner's merged PR is a case"   "$F" '.cases[] | select(.item == "0-8") | .signals == ["escaped:plan"]'
expect_jq "AC2: one pushed with no PR is unverified, no case"    "$F" "$(unv 0-21 '.reason | test("no pull request")')"
expect_jq "AC3: one in the bot's PR is not vouched by the owner's merge" "$F" "$(unv 0-22 '.reason | test("#31 by bot")')"
expect_jq "AC4: several PRs, one merged into main and opened by the owner" "$F" '.cases[] | select(.item == "0-23") | .signals == ["escaped:queue"]'
expect_jq "AC4: a failed lookup is unverified"                    "$F" "$(unv 0-24 '.reason | test("failed")')"
expect_jq "the owner's PRs count only merged into main"           "$F" "$(unv 0-25 '.reason | test("#34 by o, merged into release; #35 by o, not merged")')"
expect_jq "the PR lookup answering no list is unverified"        "$F" "$(unv 0-27 '.reason == "the PR lookup returned no list"')"
expect_jq "the PR lookup answering no JSON is unverified"        "$F" "$(unv 0-28 '.reason | test("failed or returned no JSON")')"
expect_jq "AC5: each unverified marker is listed with its commit" "$F" '[.unverifiedEscapes[] | select(.commit | test("^[0-9a-f]{40}$"))] | length == 8'
expect_jq "no unverified marker is a case"                        "$F" '[.cases[].item] | (index("0-21"), index("0-22"), index("0-24"), index("0-25"), index("0-26"), index("0-27"), index("0-28")) == null'
echo "audit-data: a marker is traced by itself, not by its line (review round 1)"
expect_jq "the bot's status change keeps the owner's marker vouched" "$F" '[.cases[] | select(.item == "0-8")] | length == 1 and .[0].signals == ["escaped:plan"]'
expect_jq "the owner's status change does not vouch for the bot's marker" "$F" "$(unv 0-22 '.reason | test("#31 by bot")')"
expect_jq "an old marker edited in the period is not a new case" "$F" '([.cases[].item] | index("0-9") | not) and any(.escaped[]; test("#0-9 .*Status"))'
expect_jq "a marker added and moved in the period is still a case" "$F" '.cases[] | select(.item == "0-23") | .signals == ["escaped:queue"]'
expect_jq "a back-dated commit does not hide a marker of the period" "$F" '.cases[] | select(.item == "0-40") | .signals == ["escaped:ship"]'
expect_jq "a copy of an old marker is not a new case"           "$F" '([.cases[].item] | index("0-9") | not) and ([.escaped[] | select(test("#0-9 "))] | length == 1)'
expect_jq "a commit with the marker's text inside a longer line is not its origin" "$F" "$(unv 0-26 '.reason | test("#36 by bot")')"
expect_jq "AC7: the raw list drops an old marker nobody vouched for" "$F" '(any(.escaped[]; test("#0-30 ")) | not) and any(.unverifiedEscapes[]; .line | test("#0-30 "))'
expect_jq "a moved marker keeps the commit that first added it"   "$F" 'any(.escaped[]; test("#0-9 "))'
expect_jq "the convention prose is not checked at all"            "$F" 'all(.unverifiedEscapes[]; .line | test("#0-N") | not)'

echo "audit-data: the autopilot on the owner's own login (review round 1, sec-4c1e)"
summary=$(GH_OWNER_PR=1 plugins/autopilot/scripts/audit-data.sh 2026-10-09)
if printf '%s' "$summary" | jq -e '.ownerIsAutopilot == true and .prsWithHumanLabels == 0 and .unverifiedHumanLabels == 8' >/dev/null; then ok "the actor proves nothing: no label counts, on any PR"
else fail "owner's login: $summary"; fi
expect_jq "not even one the owner added on a bot's PR" "$F" '.prs[] | select(.number == 12) | .verifiedLabels == [] and .unverifiedLabels[0].actor == "o"'
expect_jq "and no case rests on a human label"          "$F" '[.cases[].signals[] | select(startswith("human:"))] == []'
expect_jq "AC11: no marker counts either"                "$F" '([.cases[].signals[] | select(startswith("escaped"))] == []) and (.escaped == []) and (.unverifiedEscapes | length) == 13'

echo "audit-data: the owner unknown"
summary=$(GH_FAIL_REPO=1 plugins/autopilot/scripts/audit-data.sh 2026-10-09)
if printf '%s' "$summary" | jq -e '.prsWithHumanLabels == 0 and .unverifiedHumanLabels == 7 and .owner == null and .unverifiedEscapes == 13' >/dev/null; then ok "no owner, no verified label or marker (fails closed)"
else fail "owner unknown: $summary"; fi
expect_jq "and no case rests on a human label"          "$F" '[.cases[].signals[] | select(startswith("human:"))] == []'

expect_jq "AC6: every marker says why"                 "$F" 'all(.unverifiedEscapes[]; .reason == "the repository owner is unknown")'
expect_jq "AC6: and no case rests on a marker"           "$F" '([.cases[].signals[] | select(startswith("escaped"))] == []) and .escaped == []'

echo "audit-data: the owner is the one admin of repository.json on GitHub's main (backlog #0-237)"
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "in an organisation's repository the owner is the admin, not the organisation" "$F" '.owner == "o" and (.escaped | length) > 0'
# Code run in a session writes the bot's login into the clone: the working tree, a local origin/main, a replace ref of
# that commit. None of them is read (review round 1, arc-3c71).
RS=.github/repository-settings/repository.json
printf '{"admins":["bot"]}\n' > "$RS"; git add "$RS"; git -c user.email=o@o -c user.name=o commit -q -m "the bot as admin"
forged=$(git rev-parse HEAD); git reset -q --hard HEAD^
git update-ref refs/remotes/origin/main "$forged"
git replace HEAD "$forged"
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "a login in the clone (working tree, origin/main, a replace ref) does not make the owner" "$F" '.owner == "o"'
git replace -d HEAD >/dev/null; git update-ref -d refs/remotes/origin/main
GH_REPO_JSON=$WORK/none.json plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "GitHub's file cannot be read: the owner is unknown, nothing is vouched (fails closed)" "$F" '.owner == null and .escaped == [] and all(.unverifiedEscapes[]; .reason == "the repository owner is unknown")'
printf '{"admins":["o","bot"]}\n' > "$WORK/two.json"
GH_REPO_JSON=$WORK/two.json plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "two admins on GitHub's main: the owner is unknown" "$F" '.owner == null and .escaped == []'

echo "audit-data: a replace ref cannot make the owner's commit add the bot's marker (review round 1)"
# A replacement for the owner's commit that also adds 0-22's marker: honoured, the owner's PR would vouch for it.
blob=$( { git show "$new_a:BACKLOG.md"; printf '**Type:** bug · **Fixes:** #0-22 · **Escaped from:** ready\n'; } | git hash-object -w --stdin)
tree=$(git ls-tree "$new_a" | awk -F'\t' -v b="$blob" '$2 == "BACKLOG.md" { split($1, m, " "); print m[1] " " m[2] " " b "\t" $2; next } { print }' | git mktree)
git replace "$new_a" "$(git commit-tree "$tree" -p "$new_a^" -m forged)"
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "the history read is the real one" "$F" "$(unv 0-22 '.reason | test("#31 by bot")')"
git replace -d "$new_a" >/dev/null

echo "audit-data: the costs of the runs (#0-204; their own cases are in test-audit-costs.sh)"
expect_jq "no answer of audit-costs.sh is said in the data, not left out" "$F" '.costs.error | test("not measured: .*audit-costs.sh")'
printf '#!/bin/sh\necho "{\\"error\\":\\"no such date\\"}"; exit 1\n' > plugins/autopilot/scripts/audit-costs.sh; chmod +x plugins/autopilot/scripts/audit-costs.sh
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "the script's own reason is kept" "$F" '.costs.error == "the costs of this period are not measured: no such date"'
cp "$SRC/plugins/autopilot/scripts/audit-costs.sh" plugins/autopilot/scripts/
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "this period and the one before" "$F" '.costs.since == "2026-10-09" and .costs.period.runs == 3 and (.costs.previous.runs | type) == "number"'

echo "audit-data: a textconv driver or a shallow history cannot vouch (review round 2)"
# A textconv that shows the bot's marker in every version: only the file's first commit (the owner's) would change
# its count, and its diff would seem to add it.
printf '#!/bin/sh\ncat "$1"; echo "**Type:** bug · **Fixes:** #0-22 · **Escaped from:** ready"\n' > "$WORK/textconv"
chmod +x "$WORK/textconv"
git config diff.evil.textconv "$WORK/textconv"; printf 'BACKLOG*.md diff=evil\n' > .git/info/attributes
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "a textconv driver does not change what the history says" "$F" "$(unv 0-22 '.reason | test("#31 by bot")')"
git config --unset diff.evil.textconv; rm .git/info/attributes
git rev-parse "$new_a" > .git/shallow
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "a shallow clone vouches for nothing" "$F" '.escaped == [] and ([.cases[].signals[] | select(startswith("escaped"))] == []) and all(.unverifiedEscapes[]; .reason | test("shallow"))'
rm .git/shallow

echo "audit-data: which /ready PR a case gets (backlog #0-220)"
# /ready PRs as merges of the owner's: each commit below stands for the merge of one PR (its parent is main before it).
# The autopilot PRs and /ready PRs of this part are added to the fixtures, so the counts checked above stay theirs.
section() {   # section <item> <autopilot value> <text>
    printf '### %s. item %s\n\n**Type:** bug · **Priority:** Low · **Status:** Open\n**Autopilot:** %s · **Risk:** low · **Complexity:** low\n\n%s\n\n---\n\n' "$1" "$1" "$2" "$3"
}
{ section 0-50 ready 'AC1. The first criteria.'; section 0-51 ready 'AC1. Readied on the branch of 0-50.'
  section 0-52 not-ready 'Only added, not readied.'; } >> BACKLOG.md
m60=$(commit "merge of /ready #60: 0-50 and 0-51 ready, 0-52 added")
sed 's/AC1. The first criteria./AC1. The corrected criteria./' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
m61=$(commit "merge of /ready #61: 0-50 corrected after its run")
section 0-53 ready 'AC1. Its own.' >> BACKLOG.md
m62=$(commit "merge of /ready #62: 0-53 ready, its title names 0-50")
section 0-55 ready 'AC1. Before the stop.' >> BACKLOG.md
m64=$(commit "merge of /ready #64: 0-55 ready")
sed 's/AC1. Before the stop./AC1. After the stop./' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
m65=$(commit "merge of /ready #65: 0-55 corrected after the stop")
section 0-56 ready 'AC1. Before its run.' >> BACKLOG.md
m66=$(commit "merge of /ready #66: 0-56 ready")
sed 's/AC1. Before its run./AC1. After its run./' BACKLOG.md > BACKLOG.tmp && mv BACKLOG.tmp BACKLOG.md
m67=$(commit "merge of /ready #67: 0-56 corrected after its run")
marker 0-56 implement; prs_of "$(commit "the owner marks the escape of 0-56")" "$(pr 41 o yes main)"
rp() {   # rp <number> <branch> <mergedAt> <merge commit> <title>
    printf '{"number":%s,"title":"%s","state":"MERGED","body":"## Ready check","mergedAt":"%s","url":"r%s","author":{"login":"o"},"headRefName":"%s","mergeCommit":{"oid":"%s"}}' "$1" "$5" "$3" "$1" "$2" "$4"
}
ap() {   # ap <number> <branch> <body> <mergedAt or null>
    local merged=null; [ "$4" != null ] && merged="\"$4\""
    printf '{"number":%s,"title":"t","state":"OPEN","labels":[{"name":"autopilot"}],"body":"%s","mergedAt":%s,"closedAt":null,"url":"u%s","author":{"login":"bot"},"headRefName":"%s","isDraft":false}' "$1" "$3" "$merged" "$1" "$2"
}
run_body() { printf 'Backlog: #0-x. Autopilot run %s. Mode: shadow.\\nRounds: %s.\\nScope: consistent — x.' "$1" "$2"; }
jq --argjson extra "[$(rp 60 docs/backlog-ready-0-50 2026-10-10T10:00:00Z "$m60" 'mark #0-50 and #0-51 ready, add #0-52'),
  $(rp 61 docs/backlog-ready-0-50 2026-10-10T14:00:00Z "$m61" 'correct #0-50 after its run'),
  $(rp 62 docs/backlog-ready-0-53 2026-10-10T11:00:00Z "$m62" 'ready #0-53, as #0-50 and #0-52'),
  $(rp 63 docs/backlog-ready-0-54 2026-10-10T09:00:00Z "$(printf 'f%.0s' $(seq 40))" 'ready #0-54, merge not fetched'),
  $(rp 68 docs/backlog-ready-0-58 2026-10-10T09:00:00Z "--output=x $m60" 'ready #0-58, a merge commit that is no sha'),
  $(rp 69 docs/backlog-ready-0-59 2026-10-10T09:00:00Z "" 'ready #0-59, no merge commit'),
  $(rp 64 docs/backlog-ready-0-55 2026-10-10T09:00:00Z "$m64" 'ready #0-55'),
  $(rp 65 docs/backlog-ready-0-55 2026-10-10T15:00:00Z "$m65" 'correct #0-55'),
  $(rp 66 docs/backlog-ready-0-56 2026-10-10T11:00:00Z "$m66" 'ready #0-56'),
  $(rp 67 docs/backlog-ready-0-56 2026-10-10T16:00:00Z "$m67" 'correct #0-56')]" '. + $extra' "$WORK/ready.json" > "$WORK/ready.tmp" && mv "$WORK/ready.tmp" "$WORK/ready.json"
jq --argjson extra "[$(ap 70 fix/0-50-x "$(run_body 20261010-120000 2)" null), $(ap 71 fix/0-51-y "Rounds: 2." null),
  $(ap 72 fix/0-52-z "Rounds: 2." null), $(ap 73 fix/0-54-w "Rounds: 2." null),
  $(ap 75 fix/0-56-v "$(run_body 20261010-120000 1)" 2026-10-10T13:00:00Z),
  $(ap 76 feat/0-57-risk "$(body 1 consistent ACCEPT)" null | jq -c '.labels += [{"name":"risk-high"}]')]" \
   '. + $extra' "$WORK/autopilot.json" > "$WORK/autopilot.tmp" && mv "$WORK/autopilot.tmp" "$WORK/autopilot.json"
jq '.history += [{"t":"2026-10-10T13:00:00Z","item":"0-55","outcome":"blocked","pr":"","stage":"implement"}]' .git/autopilot/state.json > state.tmp && mv state.tmp .git/autopilot/state.json
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
expect_jq "AC1: the /ready merged before the run started, not a later correction" "$F" '.cases[] | select(.pr == 70) | .readyPr.number == 60 and .readyBound == "run" and .runStart == "2026-10-10T12:00:00Z"'
expect_jq "AC2: an item readied on the branch of another item gets that PR" "$F" '.cases[] | select(.pr == 71) | .readyPr.number == 60 and .readyPr.itemsFrom == "diff" and .readyBound == "none"'
expect_jq "AC2: an item a /ready PR only added as not-ready, or named in a title, gets none" "$F" '.cases[] | select(.pr == 72) | .readyPr == null'
expect_jq "a /ready PR whose merge is not in the history falls back to its branch, and says so" "$F" '.cases[] | select(.pr == 73) | .readyPr.number == 63 and .readyPr.itemsFrom == "branch"'
expect_jq "a blocked run without a PR: the /ready merged before it stopped" "$F" '.cases[] | select(.item == "0-55") | .readyPr.number == 64 and .readyBound == "stop"'
expect_jq "an escape: the /ready merged before the run that shipped the item" "$F" '.cases[] | select(.item == "0-56") | .signals == ["escaped:implement"] and .readyPr.number == 66 and .readyBound == "run"'
expect_jq "each /ready PR names the items its merge readied" "$F" '.readyPrs | length == 12'
expect_jq "AC3: an accepted risk-high PR is no case (acceptance.md: Risk is code's)" "$F" '[.cases[].pr] | index(76) | not'
expect_jq "AC3: a NEEDS_HUMAN acceptance still is one" "$F" '.cases[] | select(.pr == 14) | .signals == ["acceptance:NEEDS_HUMAN"]'
if [ "$(jq -c '.["60"], .["62"], .["63"], .["68"], .["69"]' .ai/runs/audit/ready-items-2026-10-09.json | tr '\n' ' ')" = '{"from":"diff","items":["0-50","0-51"]} {"from":"diff","items":["0-53"]} {"from":"branch","items":null} {"from":"branch","items":null} {"from":"branch","items":null} ' ]; then
    ok "the items of each /ready PR: its merge's sections, never its title; a merge commit that is no sha, or none, is not read"
else fail "ready items: $(cat .ai/runs/audit/ready-items-2026-10-09.json)"; fi

echo "audit-data: the marker is defined once (backlog #0-128, AC10)"
# The grep pattern 'Escaped from:\\\\' matches `Escaped from:` and two backslashes: a copy of the marker's
# pattern escaped inside audit-data.sh (backlog #0-149).
# shellcheck disable=SC1003
if [ "$(grep -c "^MARKER=" "$SRC/plugins/autopilot/scripts/_marker.sh")" -eq 1 ] \
   && ! grep -q 'MARKER=.*Fixes' "$SRC/plugins/autopilot/scripts/audit-data.sh" \
   && ! grep -q 'Escaped from:\\\\' "$SRC/plugins/autopilot/scripts/audit-data.sh" \
   && grep -q '_marker.sh"' "$SRC/plugins/autopilot/scripts/audit-data.sh"; then ok "only _marker.sh defines and reads the marker, audit-data.sh sources it"
else fail "the marker is defined or parsed outside _marker.sh, or audit-data.sh does not source it"; fi

echo "audit-data: only scopeOf's categories are a scope (backlog #0-228)"
# One PR per form of the line, a clean one otherwise: the scope read, and the signals. The first two are what a BLOCKED
# run's shipper wrote (PR #581, PR #753), both read as the category `not` before.
scope_pr() {   # scope_pr <number> <body>
    jq -n --argjson n "$1" --arg b "$2" '{number: $n, title: "t", state: "MERGED", labels: [{name: "autopilot"}], body: $b,
        mergedAt: "2026-10-10T00:00:00Z", closedAt: null, url: "u", author: {login: "bot"}, headRefName: "fix/0-\($n)-x", isDraft: false}'
}
{
    scope_pr 401 $'Rounds: 2.\nScope: not measured.\nPicked: x'
    scope_pr 402 $'Rounds: 2.\nScope: not recorded. Picked: not recorded (`source` null).'
    scope_pr 403 $'Rounds: 2.\nScope: within-scope \u2014 Touches a'
    scope_pr 404 $'Rounds: 2.\nScope:\nPicked: x'
    scope_pr 405 $'Rounds: 2.\nScope: `plan-off` \u2014 Touches a'
    scope_pr 406 $'Rounds: 2.\nScope: not-measured \u2014 Touches none'
    scope_pr 407 $'Rounds: 2.\nNo such line.'
    scope_pr 408 $'Rounds: 2.\r\nScope: consistent \u2014 Touches a\r\n'
    scope_pr 409 $'## Summary\nScope: Only the queue reader changes.\n\nRounds: 2.\nScope: plan-off \u2014 Touches a'
    scope_pr 410 $'## Summary\nScope: Only the queue reader changes.\n\nRounds: 2.\nScope: not measured.'
} | jq -s . > "$WORK/autopilot.json"
plugins/autopilot/scripts/audit-data.sh 2026-10-09 >/dev/null
scope_is() {   # scope_is <name> <number> <scope, JSON> <signals, JSON>
    expect_jq "$1" "$F" ".cases[] | select(.pr == $2) | .scope == $3 and .signals == $4"
}
scope_is "\"not measured.\" is unreadable (PR #581)"    401 '"unreadable"'   '["rounds:2", "scope:unreadable"]'
scope_is "\"not recorded.\" is unreadable (PR #753)"    402 '"unreadable"'   '["rounds:2", "scope:unreadable"]'
scope_is "a category scopeOf does not have"             403 '"unreadable"'   '["rounds:2", "scope:unreadable"]'
scope_is "an empty line, the next one not read for it"  404 '"unreadable"'   '["rounds:2", "scope:unreadable"]'
scope_is "a category in backticks is read"              405 '"plan-off"'     '["rounds:2", "scope:plan-off"]'
scope_is "not-measured stays clean"                     406 '"not-measured"' '["rounds:2"]'
scope_is "no line at all gives no signal"               407 'null'           '["rounds:2"]'
scope_is "a line with a carriage return"                408 '"consistent"'   '["rounds:2"]'
# The summary comes before the record: its prose must not hide the record's own line (the independent review of #0-228).
scope_is "prose that begins Scope: hides no category"   409 '"plan-off"'     '["rounds:2", "scope:plan-off"]'
scope_is "two lines, and neither names a category"      410 '"unreadable"'   '["rounds:2", "scope:unreadable"]'

if [ "$failures" -gt 0 ]; then echo "$failures audit-data test(s) failed"; exit 1; fi
echo "All audit-data tests passed."
