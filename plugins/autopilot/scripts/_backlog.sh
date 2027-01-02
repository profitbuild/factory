#!/usr/bin/env bash
# ============================================================
# Parsing of BACKLOG.md, BACKLOG-DONE.md and .ai/plan/queue.md for the factory scripts. Sourced, not run.
# Text in, JSON out (jq). Portable: awk + jq, no bash 4 features, so the owner can run the checks on macOS.
#
#   backlog_json <protected-re> < BACKLOG.md
#                                      → [{id, title, type, branchPrefix, priority, status, autopilot, risk,
#                                           complexity, dependsOn:[ids], followUpOf, touches, modules:[...],
#                                           protected:[paths], touchesErrors:[...], files:[paths], order}]
#     The **Autopilot:** and **Touches:** lines are read with the lines that continue them (backlog #0-335): every
#     next line up to a blank one, a heading (`#`s and a space, so `#0-4` is text, as in Markdown) or a
#     line that starts with another `**` field; the Autopilot line's own fields (Risk, Complexity, Depends on,
#     Follow-up of) continue it on a line of their own, joined with ` · ` as on one line, so that a line without its
#     closing ` · ` does not run one value into the next (review round 2 of #0-335). Under Touches such a line is
#     joined with a space: joined with ` · `, field() would cut Touches there and drop it with what follows, a
#     protected path or a misplaced Depends on (review round 3 of #0-335); with a space it reads as an unknown module
#     and the item is refused. A tab is read as a space: the fields travel to jq as
#     tab-separated columns, and a tab inside one moved Touches into another column (review round 1 of #0-335).
#     Fixed: only the first line was read, so a wrapped Touches hid the protected path on its second line from the
#     gates, and a wrapped Autopilot line lost its Risk, Complexity and Depends on (an item could start before its
#     dependency). Reading too much can only add a module the configuration does not know, or a protected path:
#     both refuse the item, the safe side. The **Type:** line is read alone, as start-item.sh reads it: its status
#     on a second line would let next-item.sh choose an item that start-item.sh then refuses on every run (review
#     round 1 of #0-335).
#     modules: the parts of Touches between its top-level commas, what is in parentheses dropped, nested parentheses
#     included (backlog #0-201: `root (README.md (a section), CLAUDE.md)` gave the module "CLAUDE.md)").
#     touchesErrors: what is wrong with Touches, as text: parentheses that do not balance, a module that is not one of
#     KNOWN_MODULES (impact written after a `;` instead of in parentheses reads as one). check-queue.sh refuses every
#     ready or queued item that has one (backlog #0-201).
#     branchPrefix: the prefix of the item's branch, from its **Type:** (BRANCH_PREFIX_OF below), or null for a type
#     that has none (design, a misspelt one): next-item.sh does not choose such an item.
#     protected: the paths of .ai/rules/protected-paths.md that the item's **Touches:** names
#     (<protected-re> from _protected.sh: paths_regex free). Touches is what the change writes; a criterion
#     may name a protected path only to refer to it (an existing check), so the criteria are not read.
#     A bare `ci` (no parentheses) counts too: `ci` is .github/ and scripts/, and everything tracked under
#     both is protected today — a Touches line must name the path for the gate to judge it.
#     files: the paths inside Touches' parentheses, as they are written (backlog #0-403 AC9): a word with a slash, or
#     a name with an extension (`README.md`), its backticks already gone (field() drops them); a repository named
#     before its paths (`factory (owner/name: …)`) is not one (AC10). No form is required of Touches and none is
#     checked, so the field is only as good as the text: a bare name (`_lib.sh`) meets only the same bare name, never
#     a path that ends in it, and two items naming two different README.md files meet; a word with a dot (`R2.7`)
#     passes as a name, and two parts and a colon (`k8s/overlays: …`) read as a repository and are dropped
#     (the independent review of factory#55). Read only by autopilot-backlog, to warn of two items that would write one
#     file; no gate rests on it.
#   done_json      < BACKLOG-DONE.md   → ["0-1", "0-18", …]
#   readied_items <before> <after>     → ["0-50", …]: the items whose section the change from <before> to <after>
#                                        (two BACKLOG.md files) made or changed, and that are `ready` or `human-only`
#                                        after it: the items a /autopilot:ready PR readied (backlog #0-220, audit-data.sh)
#   done_rows_json < BACKLOG-DONE.md   → [{id, title, delivered}]
#   ids_at, closed_since, direction_last, queue_target, not_queued_json: what changed since a commit, and the last
#                                        report of /autopilot:direction (backlog #0-429; described where they stand)
#   queue_json     < queue.md          → {markers: bool, lateHeaders: [n], twiceNamed: [name], badRows: [{row, cells, header}],
#                                          escapedPipes: [line], notRows: [line],
#                                          rows: [{index, pos, item, why, group, row}]}: the columns by their
#                                        header's names, so the optional `Group` column may stand anywhere (backlog
#                                        #0-402); without a header, or without a Group column, as before (group "")
#
# Ids are bare ("0-25"), without "#". The order of an item is its row in the open-items table.
# ============================================================

# Values allowed in **Touches:** (and in the architect's planned modules) — the product's modules, plus areas outside
# them (.factory/autopilot.json `modules` and `areas`, KNOWN_MODULES below). plugins/autopilot/scripts/changed-paths.sh maps a diff
# onto the same configuration's modules since backlog #0-345 (it held a list of its own before). The names below are
# those both use
# (plugins/autopilot/rules/planning.md, "Touches"):
#   root   files at the repository root (the build file, README.md, CLAUDE.md, Makefile), .ai/context/,
#          architecture-tests/
#   docs   docs/          k8s   k8s/          docker   docker/          ci   .github/, scripts/, plugins/ (the factory's plugin, #0-346)
# Read by the scripts that source this file (check-queue.sh), not here (backlog #0-149).
# shellcheck disable=SC2034
# The prefix of an item's branch, by its **Type:** (backlog #0-195): the one table, BRANCH_PREFIX_OF, set by
# config_load (_config.sh) from the product's .factory/autopilot.json `branchPrefixes` (backlog #0-344; it was this
# file's literal before). next-item.sh hands it to the workflow, which names the branch `<prefix>/<item>-<slug>` with the
# picker's slug, and start-item.sh refuses a branch with another prefix. Fixed: the picker chose the prefix from a table
# in its own definition, and four runs gave a `security` item `feat/` (one shipped as PR #587, one ended the run when
# the picker tried to rename the branch). `design` has none on purpose: next-item.sh never chooses a design item. A
# type not listed has none either, so a misspelt one stops the item before it starts instead of getting a guessed
# prefix. backlog_json needs it set: a caller runs config_load first.

# The lock of an item by a branch's name (backlog #0-278 AC11, ADR-0060 D8 as amended): item 0-N is held by a branch
# that names it right after a slash, a dash after it, alone or in a run of items: `fix/0-226-0-228-scope` holds #0-226 and
# #0-228, and numbers further on (`fix/0-9-to-5-0-14-x`) are none. A jq definition, put in front of next-item.sh's
# program; its cases are plugins/autopilot/tests/fixtures/item-lock-branches.tsv, which test-queue.sh runs through this very
# definition and profitbuild/factory's dispatcher (src/github/item-lock.mjs) through its own, from the same file (backlog
# #0-393; it was a copy before): one rule, two implementations, the same cases. Fixed: the rule lived only
# inside next-item.sh's program, and the dispatcher's copy of it was checked against nothing of the product's. Fixed
# (backlog #0-422, review round 1 of factory#66): only the first item of a run was held, so the autopilot could start one
# that a session's branch named second.
# shellcheck disable=SC2016 # $locks and $id are jq's variables, not the shell's
LOCKED_BY_JQ='
    def branchItems: [scan("/(0-[0-9]+(?:-0-[0-9]+)*)-") | .[0] | scan("0-[0-9]+")];
    def lockedBy($id): [$locks[] | select(any(branchItems[]; . == $id))] | first // null;
'

# locks_json [<branch>]: what $locks holds for next-item.sh and resume-item.sh, the branches of the open PRs (draft or
# not) and the local ones, but for <branch>, the one a resume is of. Fails when GitHub does not answer or git or jq fails:
# a caller then refuses (fail closed). Needs the caller's `set -o pipefail`.
locks_json() {
    local prs
    prs=$(gh pr list --state open --json headRefName --limit 300 --jq '.[].headRefName' 2>/dev/null) || return 1
    { printf '%s\n' "$prs"; git for-each-ref --format='%(refname:short)' refs/heads/; } \
        | jq -R . | jq -s --arg own "${1:-}" 'map(select(. != "" and . != $own))'
}

# Whether a ready item can start, and if not why (backlog #0-403 AC4): next-item.sh's rule, moved here so that
# autopilot-backlog says "can start" by the very rule the autopilot chooses by, as LOCKED_BY_JQ is shared. A jq
# definition, put after LOCKED_BY_JQ in front of a program that has bound $byId (the items by id), $done (the done ids),
# $locks and $prefixOf (the configuration's branchPrefixes). null: it can start. Only check-queue.sh's checks, run
# first by next-item.sh, are not repeated here (its header).
# shellcheck disable=SC2016 # jq's variables, not the shell's
WHY_JQ='
    def isDone($id): ($done | index($id)) != null;
    def why($id):
      ($byId[$id]) as $it
      | if $it == null then (if isDone($id) then "done" else "not in BACKLOG.md on main" end)
        elif $it.autopilot != "ready" then "not ready (Autopilot: \(if $it.autopilot == "" then "none" else $it.autopilot end))"
        elif ($it.status | startswith("Open") | not)
          then "its status is not Open (Status: \(if $it.status == "" then "none" else $it.status[0:60] end)): start-item.sh starts only an Open item"
        elif $it.type == "design" then "a design item"
        elif $it.branchPrefix == null
          then "its type (Type: \(if $it.type == "" then "none" else $it.type[0:40] end)) has no branch prefix: one of \($prefixOf | keys | join(", ")) (.factory/autopilot.json, branchPrefixes)"
        elif ($it.protected | length) > 0
          then "Touches names \($it.protected | join(", ")), a path the autopilot may not write (.ai/rules/protected-paths.md): make it human-only or split it"
        elif ([$it.dependsOn[] | select(isDone(.) | not)] | length) > 0
          then "waits for \([$it.dependsOn[] | select(isDone(.) | not) | "#" + .] | join(", "))"
        elif lockedBy($id) != null then "in progress or blocked (branch \(lockedBy($id)))"
        else null end;
'

# The items a pull request's title names (backlog #0-403 AC6, AC7): the plugin's repository is not the product's, so
# its branches are not read, and its CONTRIBUTING.md has the title name a product's items, as "(<product> backlog #0-N)" or
# "(<product> backlog #0-N, #0-M)". Every `#0-N` after the first "backlog #0-" is one, compared whole, so #0-4 is never
# #0-40; "backlog" in any case, since "Backlog" is the slip a title most often has, and no other form ("backlog: #0-N",
# "backlog item #0-N"): a title not in the form shows no work in progress (the independent review of factory#55). Its
# cases are plugins/autopilot/tests/fixtures/item-pr-titles.tsv. Read only by autopilot-backlog: next-item.sh's
# lock stays the branch's name alone (LOCKED_BY_JQ).
# shellcheck disable=SC2016 # jq's code, not the shell's
TITLE_ITEMS_JQ='def titleItems: if test("backlog #0-[0-9]"; "i") then (sub("^.*?backlog (?=#0-[0-9])"; ""; "i") | [scan("#(0-[0-9]+)") | .[0]]) else [] end;'

# The items a clone's directory names (backlog #0-422), for autopilot-backlog alone, when the clone's branch names none: the
# run its name ends with (`tool-0-226`, `tool-0-226-0-228`). Cases: plugins/autopilot/tests/fixtures/item-directory-names.tsv.
# shellcheck disable=SC2016 # jq's code, not the shell's
DIRECTORY_ITEMS_JQ='def directoryItems: [scan("(?:^|-)(0-[0-9]+(?:-0-[0-9]+)*)$") | .[0] | scan("0-[0-9]+")];'

# KNOWN_MODULES, the values above, is the configuration's `modules` plus `areas`, set by config_load (backlog #0-344).

# trim() and field(<line>, <name>): the value of `**<name>:**` on a line, up to the next ` · `, without backticks.
# Defined once, and put in front of every awk program below that reads a field (review round 2 of #0-220: backlog_json
# and readied_items held two copies of it, which could drift).
AWK_FIELDS='
        function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
        function field(line, name,    key, i, rest, j) {
            key = "**" name ":**"; i = index(line, key); if (!i) return ""
            rest = substr(line, i + length(key)); j = index(rest, " \302\267 "); if (j) rest = substr(rest, 1, j - 1)
            gsub(/`/, "", rest); return trim(rest)
        }
'

# backlog_read [<ref>]: the product's backlog as every script reads it (backlog #0-428; four scripts and autopilot-backlog
# each held these lines): the configuration, the protected paths, the items and the ids that are done, from the commit
# <ref> (a run's base), or from the working tree without one. Sets BACKLOG_ITEMS and DONE_IDS, and what config_load sets.
# Returns 1 with the reason in BACKLOG_WHY when one of the first three cannot be read, and every caller stops then. A
# BACKLOG-DONE.md that cannot be read is an empty list: every dependency then counts as open (autopilot-backlog, which
# shows what is done, asks for the file itself). Needs _protected.sh and _config.sh, sourced by the caller, and its
# `set -o pipefail`: without it a file that cannot be read passes for an empty one. Call it plainly, never in $(...): it answers in variables.
# shellcheck disable=SC2034 # read by the callers
backlog_read() {
    local ref=${1:-} err re
    BACKLOG_ITEMS='' DONE_IDS='[]' BACKLOG_WHY=''
    err=$(config_load "$ref" 2>&1 >/dev/null) \
        || { BACKLOG_WHY="the configuration is not usable: $(printf '%s' "$err" | tr '\n' ';')"; return 1; }
    config_load "$ref" 2>/dev/null
    re=$({ protected_paths protected "$ref" && protected_paths build-config "$ref"; } | paths_regex free) \
        || { BACKLOG_WHY="cannot read the lists of .ai/rules/protected-paths.md"; return 1; }
    if ! BACKLOG_ITEMS=$(backlog_file "$ref" BACKLOG.md | backlog_json "$re") || [ -z "$BACKLOG_ITEMS" ]; then
        BACKLOG_WHY="cannot read BACKLOG.md"; return 1
    fi
    DONE_IDS=$(backlog_file "$ref" BACKLOG-DONE.md | done_json) || DONE_IDS='[]'
}
# backlog_file <ref or empty> <path>: a file of that commit, or of the working tree.
backlog_file() { if [ -n "$1" ]; then git show "$1:$2" 2>/dev/null; else cat "$2" 2>/dev/null; fi; }

backlog_json() {
    local protected_re=${1:?backlog_json needs the protected-path regex (_protected.sh)}
    LC_ALL=C awk "$AWK_FIELDS"'
        function endfield() {
            if (fk == "Autopilot") {
                auto = field(fl, "Autopilot"); risk = field(fl, "Risk"); cx = field(fl, "Complexity")
                deps = field(fl, "Depends on"); fup = field(fl, "Follow-up of")
            }
            else if (fk == "Touches") touches = field(fl, "Touches")
            fk = ""
        }
        function flush() {
            endfield()
            if (id != "") printf "I\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", id, title, type, prio, status, auto, risk, cx, deps, fup, touches
            id = ""
        }
        { gsub(/\t/, " ") }
        fk != "" && !/^ *$/ && !/^#+( |$)/ &&
            (!/^\*\*/ || /^\*\*(Risk|Complexity|Depends on|Follow-up of):\*\*/) { fl = fl ((fk == "Autopilot" && /^\*\*/) ? " \302\267 " : " ") $0; next }
        fk != "" { endfield() }
        /^\| *\[0-[0-9]+\]/ {
            split($0, c, "|"); tid = c[2]; sub(/^ *\[/, "", tid); sub(/\].*/, "", tid)
            printf "T\t%s\t%s\n", tid, trim(c[5]); next
        }
        /^### 0-[0-9]+\./ {
            flush(); id = $2; sub(/\.$/, "", id); title = $0; sub(/^### 0-[0-9]+\. */, "", title)
            type = prio = status = auto = risk = cx = deps = fup = touches = ""; next
        }
        /^## / { flush(); next }
        id != "" && /^\*\*Type:\*\*/ && type == "" { type = field($0, "Type"); prio = field($0, "Priority"); status = field($0, "Status") }
        id != "" && /^\*\*Autopilot:\*\*/ && auto == "" { fk = "Autopilot"; fl = $0; next }
        id != "" && /^\*\*Touches:\*\*/ && touches == "" { fk = "Touches"; fl = $0; next }
        END { flush() }
    ' | jq -R -s --arg protected "$protected_re" --argjson prefixOf "$BRANCH_PREFIX_OF" --argjson known "$KNOWN_MODULES" '
        # The parts of a Touches value between its top-level commas, and whether its parentheses balance.
        def topLevel:
          reduce explode[] as $c ({depth: 0, part: [], parts: [], unbalanced: false};
            if $c == 40 then .depth += 1
            elif $c == 41 then (if .depth == 0 then .unbalanced = true else .depth -= 1 end)
            elif .depth > 0 then .
            elif $c == 44 then .parts += [.part | implode] | .part = []
            else .part += [$c] end)
          | {parts: (.parts + [.part | implode]), unbalanced: (.unbalanced or .depth > 0)};
        # The paths inside the parentheses of a Touches value (#0-403 AC9, AC10; the header, "files"): the text
        # inside them, a repository named before its paths dropped (owner/name and a colon, no dot), cut at spaces,
        # commas and semicolons, a closing colon or full stop dropped; a word with a slash, or a name of two
        # characters or more with an extension (so "e.g." is none).
        def touchesFiles:
          reduce explode[] as $c ({depth: 0, out: []};
            if $c == 40 then .depth += 1 | .out += [32]
            elif $c == 41 then .depth = ([.depth - 1, 0] | max) | .out += [32]
            elif .depth > 0 then .out += [$c] else .out += [32] end)
          | .out | implode
          | gsub("(^|\\s)[A-Za-z0-9_-]+/[A-Za-z0-9_-]+:"; " ")
          | [splits("[\\s,;]+") | sub("[:.]+$"; "")
             | select(test("^[A-Za-z0-9_.*-]+(/[A-Za-z0-9_.*-]*)*$") and (test("^[0-9.]+$") | not)
                      and (test("/") or test("^[^/]{2,}\\.[A-Za-z0-9]{1,5}$")))]
          | unique;
        split("\n") | map(select(length > 0) | split("\t")) as $rows
        | ($rows | map(select(.[0] == "T")) | to_entries
            | map({key: .value[1], value: {order: .key, priority: .value[2]}}) | from_entries) as $table
        | $rows | map(select(.[0] == "I") | {
            id: .[1], title: .[2], type: (.[3] | ascii_downcase), branchPrefix: ($prefixOf[.[3] | ascii_downcase] // null),
            priority: .[4], status: .[5],
            autopilot: (.[6] | ascii_downcase), risk: (.[7] | ascii_downcase), complexity: (.[8] | ascii_downcase),
            dependsOn: ([.[9] | scan("0-[0-9]+")] | unique),
            followUpOf: ([.[10] | scan("0-[0-9]+")] | first // null),
            touches: .[11],
            files: (.[11] | touchesFiles),
            unbalanced: (.[11] | topLevel | .unbalanced),
            modules: (.[11] | topLevel | .parts | map(gsub("^\\s+|\\s+$"; ""))
                      | map(select(length > 0 and . != "—" and . != "-")) | unique),
            protected: ([.[11] | scan($protected)]
                        + (if (.[11] | test("(^|,)\\s*ci\\s*(,|$)")) then ["ci (no path given)"] else [] end)
                        | unique)
          } | . + {touchesErrors: ((if .unbalanced then ["its parentheses do not balance in Touches"] else [] end)
                                   + [.modules[] | select(. as $m | $known | index($m) | not)
                                      | "unknown module \"\(.)\" in Touches"])}
            | del(.unbalanced)
            | . + {order: ($table[.id].order // 9999),
                   priority: (if .priority == "" then ($table[.id].priority // "") else .priority end)})'
}

# The sections end where backlog_json's do (the next `### 0-N.` or `## ` heading), so both read the same item. An
# item counts when its section differs at all, not only its **Autopilot:** line: a /autopilot:ready PR that corrects the criteria
# of an item already ready (#582 for #0-199) readied it again. An item the change only adds as not-ready, or splits off
# (#568 added #0-193, not-ready), does not count: its title may name it, but it was not readied.
readied_items() {
    LC_ALL=C awk "$AWK_FIELDS"'
        { f = (FILENAME == ARGV[1]) ? 1 : 2 }
        /^### 0-[0-9]+\./ { id = $2; sub(/\.$/, "", id); seen[f, id] = 1 }
        /^## / { id = ""; next }
        FNR == 1 && !/^### 0-[0-9]+\./ { id = "" }
        id != "" { body[f, id] = body[f, id] $0 "\n" }
        id != "" && /^\*\*Autopilot:\*\*/ && !((f, id) in auto) {
            auto[f, id] = tolower(field($0, "Autopilot"))
        }
        END {
            for (k in seen) {
                split(k, p, SUBSEP); if (p[1] != 2) continue
                i = p[2]; if ((auto[2, i] == "ready" || auto[2, i] == "human-only") && body[1, i] != body[2, i]) print i
            }
        }
    ' "$1" "$2" | jq -R . | jq -s 'unique'
}

# Only the table above `## Details`: below it are finished items' whole sections (moved there from BACKLOG.md), free
# text that may one day hold a table of its own, and a `| 0-N |` row of an open item there would make it "done" and let
# a `**Depends on:**` through. The picker's own `git grep` re-check
# (plugins/autopilot/agents/picker.md) still reads the whole file: it only repeats what next-item.sh decided from this.
done_json() { done_rows_json | jq 'map(.id) | unique'; }

# The rows of that table, for a reader (backlog #0-429, direction-facts.sh): [{id, title, delivered}], the last cell being
# where the item was delivered. A title may hold an escaped pipe, so the last cell is taken from the end. An item with two
# rows is one item, by its first: counted twice, the facts and autopilot-backlog's line would differ.
done_rows_json() {
    # awk reads to the end and stops printing, not `exit`: an early exit closes the pipe on the writer (`git show`,
    # `cat` of a 3000-line file), which then dies of SIGPIPE, and under pipefail the caller's `|| done_ids='[]'` would
    # read no item as done (seen in check-queue.sh on the real file, not on the test's small one).
    LC_ALL=C awk "$AWK_FIELDS"'
        /^## Details/ { stop = 1 }
        { gsub(/\t/, " ") }
        !stop && /^\| *0-[0-9]+ *\|/ {
            n = split($0, c, "|"); if (seen[trim(c[2])]++) next
            title = c[3]
            for (i = 4; i < n - 1; i++) title = title "|" c[i]
            gsub(/\\\|/, "|", title); printf "%s\t%s\t%s\n", trim(c[2]), trim(title), trim(c[n - 1])
        }
    ' | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], title: .[1], delivered: .[2]})'
}

# What changed in the backlog between two commits, and since when (backlog #0-429): read by direction-facts.sh and, for
# its one line, by autopilot-backlog, so both count the same. The older commit is read for its ids alone, never through
# backlog_read: its configuration may be of a form this plugin no longer reads, or not be there yet.
# ids_at <open|done> <commit>: the ids of BACKLOG.md's sections, or of BACKLOG-DONE.md's table. Fails when the file is
# not on that commit, or when BACKLOG.md there has no item in the form read here: an empty list would make every item of
# today new, or none closed. A table of done items with no row yet is a real answer, [].
ids_at() {
    local file=BACKLOG.md ids
    [ "$1" = open ] || file=BACKLOG-DONE.md
    git cat-file -e "$2:$file" 2>/dev/null || return 1
    if [ "$1" = open ]; then
        ids=$(git show "$2:$file" | LC_ALL=C sed -nE 's/^### (0-[0-9]+)\..*/\1/p' | jq -R . | jq -cs 'unique') \
            && [ "$ids" != '[]' ] || return 1
    else
        ids=$(git show "$2:$file" | done_json) || return 1
    fi
    printf '%s\n' "$ids"
}
# closed_since <since> <base>: the ids done on <base> and not yet on <since>.
closed_since() {
    local old new
    old=$(ids_at 'done' "$1") && new=$(ids_at 'done' "$2") || return 1
    jq -cn --argjson old "$old" --argjson new "$new" '$new - $old'
}
# direction_last <base>: the newest report of /autopilot:direction on that commit, `.ai/audit/<date>[-<n>]-direction.md`, the
# second of a day being its -2. Sets DIRECTION_REPORT (its path) and DIRECTION_BASE (the commit its line `Base: <sha>`
# names, where the next period starts). 0: found; 2: there is none; 1: it cannot be used, with why in DIRECTION_WHY.
# Call it plainly, never in $(...): it answers in variables.
# shellcheck disable=SC2034 # read by the callers
direction_last() {
    local files
    DIRECTION_REPORT='' DIRECTION_BASE='' DIRECTION_WHY=''
    files=$(git ls-tree --name-only "$1" .ai/audit/ 2>/dev/null) || { DIRECTION_WHY="cannot list .ai/audit/"; return 1; }
    # <date> <n> <path>, so that the tenth report of a day comes after its second.
    DIRECTION_REPORT=$(sed -nE 's#^(\.ai/audit/([0-9]{4}-[0-9]{2}-[0-9]{2})(-([0-9]+))?-direction\.md)$#\2 0\4 \1#p' <<<"$files" \
        | LC_ALL=C sort -k1,1 -k2,2n | tail -1 | cut -d' ' -f3)
    [ -n "$DIRECTION_REPORT" ] || return 2
    DIRECTION_BASE=$(git show "$1:$DIRECTION_REPORT" 2>/dev/null | LC_ALL=C awk '/^Base: [0-9a-f]+$/ && !n++ { print $2 }')
    if [ "${#DIRECTION_BASE}" -ne 40 ] || ! git merge-base --is-ancestor "$DIRECTION_BASE" "$1" 2>/dev/null; then
        DIRECTION_WHY="$DIRECTION_REPORT has no line \"Base: <sha>\" naming a commit of the base branch"
        return 1
    fi
}

# Two parts of queue.md beside its table (backlog #0-429). queue_target: the text of its section `## Target`, what the
# owner steers by, up to the next section or the table's first marker; empty without one, or with blank lines alone.
# not_queued_json: the ids its section `## Not queued` gives a reason for, those
# before the first colon of each bullet (`- #0-N, #0-M: <why>`), since an id after it is part of a reason.
queue_target() {
    LC_ALL=C awk '/^## / { on = ($0 ~ /^## Target *$/); next } /<!-- queue:start -->/ { on = 0 }
        on && (seen || !/^[ \t]*$/) { seen = 1; print }'
}
not_queued_json() {
    LC_ALL=C awk '
        function flush() { if (b != "") { sub(/:.*/, "", b); print b }; b = "" }
        /^## / { flush(); on = ($0 ~ /^## Not queued *$/); next }
        on && /^- / { flush(); b = $0; next }
        on && /^ *$/ { flush(); next }
        on && b != "" { b = b " " $0 }
        END { flush() }
    ' | jq -R -s '[scan("#(0-[0-9]+)") | .[0]] | unique'
}

queue_json() {
    # The header row names the columns (`#`, `Item`, `Why here`, and the optional `Group` of backlog #0-402): a queue
    # without a Group column keeps its three, in the order it always had, which is also the default with no header.
    # Only the table's first row may be its header: a later row with an `Item` cell would change which column every row
    # after it is read from, while the rendered table shows it as an ordinary row, so the owner would approve one order
    # and the scripts read another (review round 1 of #0-402). Such a row is reported (H) and check-queue.sh refuses it.
    # For the same reason (the independent review of #0-402) a header that names a column twice is reported (D: the
    # scripts would read the last, a reader the first), and so is a row whose cells are not as many as the header's
    # (C): an escaped `\|` is one cell where the table is rendered and two here, so every cell after it would be read
    # one column off. Rows are numbered as the owner counts them, the header aside, in every report (`row`).
    # The count alone does not close it (review round 3 of #0-402): an escaped pipe with one cell fewer keeps it, and
    # GitHub shows the cell after the pipe in the next column. So no line between the markers may hold `\|` at all, and
    # every line that is not blank starts with `|` (GitHub shows a row without it, which these scripts would not read):
    # both are reported (E, P) with the line of the file, and refused.
    LC_ALL=C awk "$AWK_FIELDS"'
        BEGIN { posC = 2; itemC = 3; whyC = 4; groupC = 0; rows = 0; hn = 0 }
        /<!-- queue:start -->/ { on = 1; seen++; next }
        /<!-- queue:end -->/   { on = 0; seen++; next }
        on && !/^\|/ && !/^[ \t]*$/ { printf "P\t%d\n", NR; next }
        on && index($0, "\\|") { printf "E\t%d\n", NR; next }
        on && /^\|/ {
            n = split($0, c, "|")
            if ($0 ~ /^[|: -]+$/) next
            rows++
            header = 0
            for (i = 2; i < n; i++) if (trim(c[i]) == "Item") header = 1
            row = rows - (hn ? 1 : 0)
            if (header && rows > 1) { printf "H\t%d\n", row; next }
            if (header) {
                hn = n
                for (i = 2; i < n; i++) {
                    h = trim(c[i])
                    if (named[h]++ == 1) printf "D\t%s\n", h
                    if (h == "#") posC = i; else if (h == "Item") itemC = i
                    else if (h == "Why here") whyC = i; else if (h == "Group") groupC = i
                }
                next
            }
            if (hn && n != hn) { printf "C\t%d\t%d\t%d\n", row, n - 2, hn - 2; next }
            # The Item cell is the id and nothing else (review round 4 of #0-402): an id taken from anywhere in the
            # cell let an HTML comment or a link the rendered table hides (`<!-- #0-99 --> #0-40` shows #0-40) name
            # the item the scripts read. Any other cell reads as no id, which check-queue.sh refuses.
            item = trim(c[itemC]); id = ""; if (item ~ /^#?0-[0-9]+$/) id = substr(item, index(item, "0-"))
            printf "Q\t%s\t%s\t%s\t%s\t%d\n", trim(c[posC]), id, trim(c[whyC]), (groupC ? trim(c[groupC]) : ""), row
        }
        END { printf "M\t%d\n", seen }
    ' | jq -R -s '
        split("\n") | map(select(length > 0) | split("\t")) as $rows
        | { markers: (($rows | map(select(.[0] == "M")) | first | .[1] | tonumber) == 2),
            lateHeaders: ($rows | map(select(.[0] == "H") | .[1] | tonumber)),
            twiceNamed: ($rows | map(select(.[0] == "D") | .[1])),
            escapedPipes: ($rows | map(select(.[0] == "E") | .[1] | tonumber)),
            notRows: ($rows | map(select(.[0] == "P") | .[1] | tonumber)),
            badRows: ($rows | map(select(.[0] == "C") | {row: (.[1] | tonumber), cells: (.[2] | tonumber),
                                                         header: (.[3] | tonumber)})),
            rows: ($rows | map(select(.[0] == "Q")) | to_entries
                   | map({index: .key, pos: .value[1], item: .value[2], why: (.value[3] // ""),
                          group: (.value[4] // ""), row: (.value[5] | tonumber)})) }'
}
