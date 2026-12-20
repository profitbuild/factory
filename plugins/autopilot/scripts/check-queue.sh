#!/usr/bin/env bash
# ============================================================
# Validates the execution queue (.ai/plan/queue.md) against BACKLOG.md and BACKLOG-DONE.md. The planner
# proposes the queue, the owner approves it by merging it; this script is what makes "approved" mean
# "consistent": an agent proposes, code rejects an inconsistent proposal (plugins/autopilot/rules/planning.md).
# The autopilot works strictly one item at a time, in row order.
#
#   check-queue.sh               the working tree (/autopilot:plan-backlog, before the owner sees the proposal)
#   check-queue.sh --ref <ref>   the files as they are on a commit (next-item.sh, on the run's base)
#
# One queue for the owner's sessions and the autopilot (backlog #0-402): a `human-only` row is the owner's work, queued
# where it belongs in the order; next-item.sh passes over it and never chooses it. Its Touches is a forecast nobody runs
# on, so it is not read for errors (an item of the factory's own work names another repository there).
# Errors (exit 1): markers missing; a row without an item id; an item that is neither open nor done; an
# item twice; a row other than the table's first that names a column Item (only the header may), a header that names a
# column twice, a row whose cells are not as many as the header's, a line that holds an escaped pipe, or one between
# the markers that is neither blank nor a table row; a row of a group (the
# optional Group column) apart from the group's other rows; a queued item that is
# not human-only and is of type design, or whose type has no branch prefix, or whose **Touches:** names a path of
# .ai/rules/protected-paths.md; a dependency of any queued item that is neither done nor
# queued before its dependant; a Touches that backlog_json cannot read (an unknown module, parentheses that do not
# balance: its touchesErrors) of a queued item that is not human-only or of any `ready` item, queued or not (backlog
# #0-201): next-item.sh runs this script first on every path of its choice, so such an item never starts, and Factory
# guards runs it on every pull request, so the /autopilot:ready PR that writes it fails there.
# Warnings: a queued item that is neither `ready` nor `human-only` (the queue stops there until the owner marks it); a
# queued item that is not human-only and has no **Touches:** (no scope measurement for it).
# No queue file: "present": false, and only the ready items' Touches is checked (the autopilot then falls back to
# priority order).
# Output: {"valid", "present", "errors", "warnings", "rows", "openRows"}
# ============================================================
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$(git rev-parse --show-toplevel 2>/dev/null)" || { echo '{"valid":false,"errors":["not inside the repository"]}'; exit 1; }
command -v jq >/dev/null 2>&1 || { echo '{"valid":false,"errors":["jq is not installed"]}'; exit 1; }
. "$HERE/_backlog.sh"
. "$HERE/_protected.sh"
. "$HERE/_config.sh"

ref=""
if [ "${1:-}" = "--ref" ]; then
    ref=${2:-}
    git rev-parse --verify --quiet "$ref^{commit}" >/dev/null || { jq -n --arg r "$ref" '{valid:false, errors:["unknown ref " + $r]}'; exit 1; }
fi
read_file() {   # read_file <path> — from the ref, or from the working tree
    if [ -n "$ref" ]; then git show "$ref:$1" 2>/dev/null; else cat "$1" 2>/dev/null; fi
}
has_file() {
    if [ -n "$ref" ]; then git cat-file -e "$ref:$1" 2>/dev/null; else [ -f "$1" ]; fi
}

# The product's configuration (backlog #0-344): its modules and areas are the values a Touches line may name, its
# branch prefixes what backlog_json reads; from the same ref as the files, or the working tree.
cfg_err=$(config_load "$ref" 2>&1 >/dev/null) \
    || { jq -n --arg r "$cfg_err" '{valid:false, errors:["the configuration is not usable: " + ($r | gsub("\n"; "; "))]}'; exit 1; }
config_load "$ref" 2>/dev/null
item_re=$({ protected_paths protected "$ref" && protected_paths build-config "$ref"; } | paths_regex free) \
    || { echo '{"valid":false,"errors":["cannot read the lists of .ai/rules/protected-paths.md"]}'; exit 1; }
backlog=$(read_file BACKLOG.md | backlog_json "$item_re") || { echo '{"valid":false,"errors":["cannot read BACKLOG.md"]}'; exit 1; }
done_ids=$(read_file BACKLOG-DONE.md | done_json) || done_ids='[]'
present=false
queue='{"markers":true,"rows":[]}'
if has_file .ai/plan/queue.md; then
    present=true
    queue=$(read_file .ai/plan/queue.md | queue_json) || { echo '{"valid":false,"errors":["cannot parse .ai/plan/queue.md"]}'; exit 1; }
fi

# The items go through stdin, not --argjson: Linux takes at most 128 KiB in one argument (MAX_ARG_STRLEN), and the
# items of a long BACKLOG.md pass it ("Argument list too long", which failed Factory guards and would have refused
# every run, backlog #0-407). The other values stay small.
# 'done' quoted: bare, shellcheck reads jq's variable name as the shell keyword (SC1010, backlog #0-149).
result=$(printf '%s' "$backlog" | jq --argjson 'done' "$done_ids" --argjson q "$queue" --argjson known "$KNOWN_MODULES" \
      --argjson present "$present" '
  . as $items
  | ($items | map({key: .id, value: .}) | from_entries) as $byId
  | def isDone($id): ($done | index($id)) != null;
    $q.rows as $rows
  | ($rows | map(select(.item != "")) | map({key: .item, value: .index}) | from_entries) as $posOf
  | ($rows | map(select(.item != "" and (isDone(.item) | not) and $byId[.item] != null)
             | . + {it: $byId[.item]})) as $open
  | ($open | map(select(.it.autopilot != "human-only"))) as $auto
  | [
      (if $q.markers then empty else "the queue table must sit between <!-- queue:start --> and <!-- queue:end -->" end),
      (($q.lateHeaders // [])[] | "row \(.) names a column Item, as only the header may: the scripts would read the rows after it from other columns than the rendered table shows"),
      (($q.escapedPipes // [])[] | "line \(.) of the file holds an escaped pipe (\\|), one cell where the table is rendered and two to the scripts: no queue row may hold one"),
      (($q.notRows // [])[] | "line \(.) of the file, between the markers, does not start with |: the rendered table may show it as a row, the scripts do not read it"),
      (($q.twiceNamed // [])[] | "the header names the column \(.) twice: the scripts would read the last, the rendered table shows both"),
      (($q.badRows // [])[] | "row \(.row) has \(.cells) cells, the header \(.header): an escaped pipe (\\|) is one cell where the table is rendered and two to the scripts, which would read the cells after it one column off"),
      ($rows[] | select(.item == "") | "row \(.row) (\(.pos)): no backlog item id: its Item cell must be exactly #0-N, nothing else (what the rendered table hides, a comment or a link, could name another item)"),
      ($rows | map(select(.item != "")) | group_by(.item)[] | select(length > 1) | "#\(.[0].item) is queued \(length) times"),
      ($rows | map(select(.group != "")) | group_by(.group)[]
         | select((map(.index) | max) - (map(.index) | min) + 1 != length)
         | "group \(.[0].group) is split: its rows (\(map(.row) | join(", "))) are not next to each other"),
      ($rows[] | select(.item != "" and $byId[.item] == null and (isDone(.item) | not))
               | "#\(.item) is neither an open item in BACKLOG.md nor done in BACKLOG-DONE.md"),
      ($auto[] | select(.it.type == "design") | "#\(.item) is a design item: decide it (ADR) and queue its implementation item instead, or make it human-only"),
      ($auto[] | select(.it.type != "design" and .it.branchPrefix == null)
         | "#\(.item): its type (Type: \(if .it.type == "" then "none" else .it.type[0:40] end)) has no branch prefix: next-item.sh would never start it (.factory/autopilot.json branchPrefixes; backlog #0-195, #0-344)"),
      ($auto[] | select(.it.protected | length > 0)
         | "#\(.item) names \(.it.protected | join(", ")) in Touches, a path the autopilot may not write (.ai/rules/protected-paths.md): make it human-only or split it"),
      ($open[] as $r | $r.it.dependsOn[] as $d
         | select(isDone($d) | not)
         | if $posOf[$d] == null then "#\($r.item) depends on #\($d), which is neither done nor queued"
           elif $posOf[$d] > $r.index then "#\($r.item) depends on #\($d), which is queued after it"
           else empty end),
      (([$auto[].it] + [$items[] | select(.autopilot == "ready")]) | unique_by(.id)[] | select(.touchesErrors | length > 0)
         | "#\(.id): \(.touchesErrors | join("; ")) (modules allowed: \($known | join(", ")); an impact goes in the parentheses of its module or in the criteria)")
    ] as $errors
  | [
      ($open[] | select(.it.autopilot != "ready" and .it.autopilot != "human-only")
         | "#\(.item) is \(if .it.autopilot == "" then "without an Autopilot line" else .it.autopilot end): the queue stops at it until the owner marks it ready (/autopilot:ready)"),
      ($auto[] | select(.it.modules | length == 0)
         | "#\(.item) has no **Touches:** line: its scope will not be measured (plugins/autopilot/rules/planning.md, \"Touches\")")
    ] as $warnings
  | {valid: ($errors | length == 0), present: $present, errors: $errors, warnings: $warnings,
     rows: ($rows | length), openRows: ($open | length)}')
echo "$result"
[ "$(printf '%s' "$result" | jq -r .valid)" = true ]
