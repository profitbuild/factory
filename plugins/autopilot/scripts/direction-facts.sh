#!/usr/bin/env bash
# ============================================================
# The facts /autopilot:direction judges from (backlog #0-429): which items were closed and added in a period, and which
# open ones have no place in the queue. Counted by a script, so that no agent counts them.
#
#   direction-facts.sh [<YYYY-MM-DD>]
#
# The period starts at the last commit of the base branch before that day (the day's start in this machine's time zone),
# or, without a date, at the commit the newest report names (direction_last, _backlog.sh); it ends at the base branch as
# origin has it (refs/remotes/origin/HEAD). Run `git fetch` first. Everything is read from commits, never from the working
# tree, and nothing is written.
#
# Output: {"ok": true, "base", "since": {"commit", "from"}, "target", "counts": {closed, added, addedStillOpen, open,
#   openWithoutPlace},
#   "closed": [{id, title, delivered, addedInPeriod}],
#   "added": [{id, title, type, priority, status, autopilot, dependsOn, followUpOf, place}]   the ones still open,
#   "openWithoutPlace": [{id, priority}]}
# place: {"row", "group"} of the queue's table, "not queued" when its section "Not queued" gives a reason, or null.
# An open item whose place is null may still be covered by a line that names no item ("every other …"): the reader's to
# judge. Titles are cut at 200 characters, statuses at 300.
#
# Anything that cannot be read is {"ok": false, "reason"} and exit 1, never an empty list: no target in the queue, a queue
# check-queue.sh refuses, a period that starts before the history or the backlog does, or one that holds no commit.
# ============================================================
set -uo pipefail
fail() { jq -cn --arg r "$1" '{ok: false, reason: $r}'; exit 1; }
here=$(cd -P "$(dirname "$0")" && pwd) || exit 1
command -v jq >/dev/null 2>&1 || { echo '{"ok":false,"reason":"jq is not installed"}'; exit 1; }
[ $# -le 1 ] || fail "usage: direction-facts.sh [<YYYY-MM-DD>]"
root=$(git rev-parse --show-toplevel 2>/dev/null) || fail "not inside a git clone"
cd "$root" || fail "cannot enter $root"
# Not _common.sh: it makes .ai/runs/, and this script writes nothing.
# shellcheck source=_backlog.sh
. "$here/_backlog.sh"
# shellcheck source=_protected.sh
. "$here/_protected.sh"
# shellcheck source=_config.sh
. "$here/_config.sh"

head=$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null) \
    || fail "no refs/remotes/origin/HEAD: run git remote set-head origin <the base branch>"
base=$(git rev-parse --verify --quiet "$head^{commit}") || fail "$head names no commit"

# The target first: without one there is nothing to judge against, whatever the numbers say.
queue_text=$(git show "$base:.ai/plan/queue.md" 2>/dev/null) || fail "no .ai/plan/queue.md on $head"
target=$(queue_target <<<"$queue_text")
[ -n "$target" ] || fail "no target: .ai/plan/queue.md on $head has no section \"## Target\" with text (plugins/autopilot/rules/planning.md, \"The queue file\")"
check=$("$here/check-queue.sh" --ref "$base" 2>/dev/null)
[ "$(jq -r '.valid' <<<"$check" 2>/dev/null)" = true ] \
    || fail "check-queue.sh refuses the queue or the backlog on $head: $(jq -r '.errors // ["it gave no answer"] | join("; ")' <<<"$check" 2>/dev/null)"

if [ $# -eq 1 ]; then
    # git reads any text as some date ("2026-13-40" too), so the day must be one, in this form.
    jq -en --arg d "$1" '$d | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") and (strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d")) == $d' >/dev/null 2>&1 \
        || fail "not a day in the form YYYY-MM-DD: ${1:0:40}"
    since=$(git rev-list -1 --first-parent --before="$1 00:00:00" "$base" 2>/dev/null)
    [ -n "$since" ] || fail "the history of $head here does not reach before $1"
    from=$1
else
    direction_last "$base"
    case $? in
        0) since=$DIRECTION_BASE from=$DIRECTION_REPORT ;;
        2) fail "no direction report on $head yet: give the day to start from (direction-facts.sh <YYYY-MM-DD>)" ;;
        *) fail "$DIRECTION_WHY: give the day to start from (direction-facts.sh <YYYY-MM-DD>)" ;;
    esac
fi
[ "$since" != "$base" ] || fail "nothing landed on $head since $from"

if ! open_then=$(ids_at open "$since") || ! done_then=$(ids_at 'done' "$since"); then
    fail "BACKLOG.md (or an item in it) or BACKLOG-DONE.md cannot be read at ${since:0:12}, where the period starts ($from)"
fi
backlog_read "$base" || fail "on $head: $BACKLOG_WHY"
closed=$(closed_since "$since" "$base") || fail "cannot read BACKLOG-DONE.md on $head"
queue=$(queue_json <<<"$queue_text") || fail "cannot read the table of .ai/plan/queue.md on $head"
not_queued=$(not_queued_json <<<"$queue_text") || fail "cannot read \"Not queued\" of .ai/plan/queue.md on $head"
# The closed rows alone: the whole table is longer than one argument may be on Linux (128 KiB).
closed_rows=$(git show "$base:BACKLOG-DONE.md" | done_rows_json \
    | jq -c --argjson closed "$closed" 'map(select(.id as $i | $closed | index($i)) | .title |= .[0:200])') \
    || fail "cannot read the table of BACKLOG-DONE.md on $head"

# shellcheck disable=SC2016 # jq's variables, not the shell's
printf '%s' "$BACKLOG_ITEMS" | jq --arg base "$base" --arg since "$since" --arg from "$from" --arg target "$target" \
    --argjson before "$(jq -cn --argjson a "$open_then" --argjson b "$done_then" '$a + $b')" --argjson closed "$closed_rows" \
    --argjson q "$queue" --argjson notQueued "$not_queued" '
  ($q.rows | map({key: .item, value: {row, group}}) | from_entries) as $rowOf
  | def new: . as $i | $before | index($i) == null;
    map(. + {place: ($rowOf[.id] // (.id as $i | if ($notQueued | index($i)) != null then "not queued" else null end))}) as $open
  | ($open | map(select(.id | new) | {id, title: .title[0:200], type, priority, status: .status[0:300], autopilot, dependsOn,
                                      followUpOf, place})) as $added
  | ($closed | map(. + {addedInPeriod: (.id | new)})) as $closed
  | ($open | map(select(.place == null) | {id, priority})) as $none
  | {ok: true, base: $base, since: {commit: $since, from: $from}, target: $target,
     counts: {closed: ($closed | length), added: (($added | length) + ($closed | map(select(.addedInPeriod)) | length)),
              addedStillOpen: ($added | length), open: ($open | length), openWithoutPlace: ($none | length)},
     closed: $closed, added: $added, openWithoutPlace: $none}' || fail "cannot work out the facts"
