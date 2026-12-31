#!/usr/bin/env bash
# ============================================================
# Switches an autopilot run to the existing branch it resumes (backlog #0-215). Prints one JSON object:
#   {"ok": true, "branch", "item", "head", "modules", "touchesUnread", "risk", "complexity", "autopilot"}
#   or   {"ok": false, "reasons": [...]}
#
#   resume-item.sh <base sha> <branch>      e.g. resume-item.sh <40 hex> fix/0-25-queue-version
#
# On a clean main at <base sha> (the commit the preflight recorded), and only for a branch named as an item's branch
# (`<type>/0-<n>-<slug>`, the item `0-<n>` read from it) that exists locally and holds that item's
# .ai/work/0-<n>/progress.md (a branch an earlier run started): `git switch <branch>`, nothing else. A refusal changes
# nothing: the tree stays on main.
#
# Fixed (backlog #0-215): on resume the picker ran this `git switch` itself, so its Bash had to hold the autopilot's
# git write rules (`git switch *`, until #0-391, matches `git switch -c` too, and `git commit *`, `git push -u origin *` came with it)
# while it reads text an outsider can write (PR titles); a guard of its own could only check the branch's shape, never
# that it is the branch the owner gave (args.branch). The switch has one right result, so it is code, as the start of
# an item is (start-item.sh, #0-209), and the picker's Bash is read-only (readonly-bash.sh --picker).
# Fixed (backlog #0-253): a branch whose plugins/autopilot/scripts differs from the base (made before main changed them) was
# switched to, and guard-factory-scripts.sh then refused every factory script of the run, its cleanup included
# (`state.sh unlock` and `record`, `return-to-main.sh`, `notify.sh`): the run ended with the lock held, the tree on the
# branch and no notification (run wf_24c48844-aa4). The cleanup cannot go back to main first, as return-to-main.sh is
# behind the same guard, so the branch is refused here, before the switch: the tree stays on main, where the workflow's
# stop releases the lock and tells the owner, and the reason says what to do (merge main into the branch).
# `modules` are those of the item's **Touches:** on the base commit, as next-item.sh reads them for a fresh run; null when
# they cannot be read, with the reason in `touchesUnread` (null otherwise). That never refuses the resume: they feed the
# scope the run records, a measurement. Fixed (backlog #0-226): a resume skips next-item.sh, whose lock check would
# refuse the item's own draft PR, so its scope was `not-measured` whatever its Touches said (PR #576, #583, #639, #761).
# check-queue.sh does not run on a resume, so a Touches it would refuse can reach this script.
# `risk` and `complexity` are the item's on the base commit too, null when the item cannot be read there: the workflow takes
# anything but `low` as high, so an unreadable item is never merged by the autopilot, nor given the light implementer. Fixed
# (backlog #0-226): on a resume both came from the picker's answer alone, where a fresh run needs next-item.sh's copy as well.
# `autopilot` is that field of the item there: anything but `ready` is high risk to the workflow as well. Its status, its type
# and its dependencies stay the picker's to check on a resume (SF-2026-05).
# Run by the backlog-autopilot workflow through factory-ops, before the picker, in resume mode only.
# Tested by plugins/autopilot/tests/test-resume-item.sh.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
. "$(dirname "$0")/_backlog.sh"
. "$(dirname "$0")/_protected.sh"
. "$(dirname "$0")/_config.sh"

refuse() { jq -n --arg r "$1" '{ok: false, reasons: [$r]}'; exit 0; }

[ $# -eq 2 ] || refuse "usage: resume-item.sh <base sha> <branch>"
base=$1 branch=$2
[[ $base =~ ^[0-9a-f]{40}$ ]] || refuse "not a commit sha (40 hex): ${base:0:48}"
# The rule of an item's branch (_common.sh's ITEM_BRANCH_RE, backlog #0-216), with the item read from the name.
[[ $branch =~ $ITEM_BRANCH_RE ]] || refuse "not an item's branch (<type>/0-<n>-<slug>): ${branch:0:80}"
item=${BASH_REMATCH[1]}

why=$(clean_main_at "$base") || refuse "$why"
git show-ref --verify --quiet "refs/heads/$branch" || refuse "no local branch $branch to resume"
git cat-file -e "refs/heads/$branch:.ai/work/$item/progress.md" 2>/dev/null \
    || refuse "the branch $branch holds no .ai/work/$item/progress.md: not a branch an autopilot run started"
# The guard's own comparison (factory_scripts_intact), on the branch before it is checked out. Exit 1 is a difference;
# any other failure refuses too (fail closed).
# The whole plugin, as the guard compares it: its scripts (scripts/factory/ before backlog #0-346) and its profiles.
git diff --quiet "$base" "refs/heads/$branch" -- plugins 2>/dev/null; rc=$?
[ "$rc" -eq 0 ] || [ "$rc" -eq 1 ] || refuse "cannot compare plugins of $branch with the base commit"
[ "$rc" -eq 0 ] || refuse "the branch $branch's plugins differs from the base commit, so the guard would refuse the run's factory scripts after the switch: merge main into it, then resume"
# The rest of what steers a running session from its working tree (backlog #0-398): every agent the workflow starts
# reads CLAUDE.md as it starts, Claude Code applies a change of .claude/skills/ within the running session (its docs),
# and the agents read the human-owned rules of .ai/rules/. A branch made before main changed one of them would run the
# rest of its item by the older text. Not .ai/plan/ (it moves on main between a start and a resume, and no agent of a
# run is steered by it), nor the state (git's directory, untracked); CLAUDE.md outside its agent-editable blocks only,
# which are the implementer's. The session's own --settings file is read once at its start (measured on Claude Code
# 2.1.358, ADR-0052), so .claude/ is compared for its skills and for the next session. factory_scripts_intact
# (hooks/_lib.sh) compares plugins/ alone on purpose: during a run no agent can change these (the path gate), so they
# differ from the base only on a resumed branch, which this refuses before the switch.
git diff --quiet "$base" "refs/heads/$branch" -- .ai/rules .claude 2>/dev/null; rc=$?
[ "$rc" -eq 0 ] || [ "$rc" -eq 1 ] || refuse "cannot compare .ai/rules and .claude of $branch with the base commit"
[ "$rc" -eq 0 ] || refuse "the branch $branch's .ai/rules or .claude differs from the base commit, so its agents would follow older rules after the switch: merge main into it, then resume"
claude_md_outside_blocks_differ "$base" "refs/heads/$branch" \
    && refuse "the branch $branch's CLAUDE.md differs from the base commit outside its agent-editable blocks, so its agents would follow older instructions after the switch: merge main into it, then resume"

# facts_of <item>: {modules, touchesUnread, risk, complexity, autopilot} from the base commit, read as start-item.sh reads the item
# (one parser of the backlog), never from the branch, whose BACKLOG.md an agent may have edited.
facts_of() {
    local cfg_err item_re entries
    unread() { jq -nc --arg r "${1:0:300}" '{modules: null, touchesUnread: $r, risk: null, complexity: null, autopilot: null}'; }
    cfg_err=$(config_load "$base" 2>&1 >/dev/null) \
        || { unread "the configuration on the base commit is missing or invalid: $(tr '\n' ';' <<<"$cfg_err")"; return; }
    config_load "$base" 2>/dev/null
    item_re=$({ protected_paths protected "$base" && protected_paths build-config "$base"; } | paths_regex free) \
        || { unread "cannot read the lists of .ai/rules/protected-paths.md on the base commit"; return; }
    entries=$(git show "$base:BACKLOG.md" 2>/dev/null | backlog_json "$item_re" | jq -c --arg id "$1" '[.[] | select(.id == $id)]') \
        || { unread "cannot read BACKLOG.md on the base commit"; return; }
    [ "$(jq length <<<"$entries")" = 1 ] \
        || { unread "BACKLOG.md has $(jq length <<<"$entries") sections ### $1. on the base commit, not one"; return; }
    jq -c '.[0] | . as $it
        | (if .touches == "" then "#\(.id) has no **Touches:** on the base commit"
           elif (.touchesErrors | length) > 0 then .touchesErrors | join("; ")
           elif (.modules | length) == 0 then "the **Touches:** of #\(.id) names no module"
           else null end) as $why
        | {modules: (if $why == null then $it.modules else null end), touchesUnread: (if $why == null then null else $why[0:300] end),
           risk: $it.risk, complexity: $it.complexity, autopilot: $it.autopilot}' <<<"$entries" \
        || unread "cannot read #$1 on the base commit"
}
facts=$(facts_of "$item")
# No answer at all (jq itself failed) is no reason to stop either, and must not break the answer after the switch.
jq -e 'type == "object"' <<<"$facts" >/dev/null 2>&1 \
    || facts='{"modules": null, "touchesUnread": "the item could not be read on the base commit", "risk": null, "complexity": null, "autopilot": null}'

git switch --quiet "$branch" 2>/dev/null || refuse "cannot switch to the branch $branch"
head=$(git rev-parse HEAD) || refuse "cannot read the head of $branch"
jq -n --arg b "$branch" --arg i "$item" --arg h "$head" --argjson f "$facts" \
    '{ok: true, branch: $b, item: $i, head: $h, modules: $f.modules, touchesUnread: $f.touchesUnread,
      risk: $f.risk, complexity: $f.complexity, autopilot: $f.autopilot}'
