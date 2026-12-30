#!/usr/bin/env bash
# ============================================================
# Removes the local branch of an item whose pull request the owner merged, and checks that GitHub removed it from
# origin (backlog #0-326, CLAUDE.md "Delete the branch after every merge"). Prints one JSON object:
#   {"ok": true, "pr", "branch", "item", "deletedLocal": bool, "remoteLeft": bool}   or   {"ok": false, "reasons": [...]}
#
#   cleanup-merged.sh <pr number>      e.g. cleanup-merged.sh 718
#
# Run by the backlog-autopilot workflow through factory-ops, on a run started with `after <pr>`, after the preflight
# (the lock held, main fast-forwarded and clean), before the pick. Only a pull request GitHub says is MERGED, and only
# its head branch when it is an item's branch (`<type>/0-<n>-<slug>`, _common.sh's ITEM_BRANCH_RE): never main, never
# another shape, never a branch the tree is on. A refusal deletes nothing.
# The local branch goes with -D: after a squash or rebase merge (the owner's to choose; the autopilot's is a merge
# commit, backlog #0-396) its commits are not on main, so -d would refuse a branch whose change is merged. So it goes only when its tip is the pull request's head or an ancestor of it: a commit the PR does
# not hold (the owner's, not pushed) keeps the branch, for the owner (refused, nothing deleted).
# The remote one is GitHub's to delete (delete_branch_on_merge, ADR-0034); one left there is reported (remoteLeft), not
# deleted: the bot pushes only its run's own branch (guard-git-push.sh), and a delete is a push.
# Tested by plugins/autopilot/tests/test-cleanup-merged.sh.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"

refuse() { jq -n --arg r "$1" '{ok: false, reasons: [$r]}'; exit 0; }

[ $# -eq 1 ] || refuse "usage: cleanup-merged.sh <pr number>"
pr=$1
[[ $pr =~ ^[0-9]{1,7}$ ]] || refuse "not a pull request number: ${pr:0:40}"

view=$(gh pr view "$pr" --json state,headRefName,headRefOid 2>/dev/null) || refuse "gh pr view $pr failed"
state=$(jq -r '.state // empty' <<<"$view" 2>/dev/null) || refuse "gh pr view $pr gave no JSON"
branch=$(jq -r '.headRefName // empty' <<<"$view" 2>/dev/null) || refuse "gh pr view $pr gave no JSON"
[ "$state" = MERGED ] || refuse "pull request $pr is ${state:-of no known state}, not MERGED: nothing removed"
# The name is the PR author's text: a refusal says only its length (review round 1, security).
[[ $branch =~ $ITEM_BRANCH_RE ]] || refuse "pull request $pr's branch is not an item's branch (<type>/0-<n>-<slug>; a name of ${#branch} characters)"
item=${BASH_REMATCH[1]}
head=$(jq -r '.headRefOid // empty' <<<"$view" 2>/dev/null)
[[ $head =~ ^[0-9a-f]{40}$ ]] || refuse "gh pr view $pr gave no head commit"
[ "$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" = main ] || refuse "not on main: a merged branch is removed from main"

# Origin first (review round 1): every refusal comes before the deletion, so a refusal deletes nothing.
remote=$(git ls-remote --heads origin "refs/heads/$branch" 2>/dev/null) || refuse "cannot read origin's branches"
left=false
[ -z "$remote" ] || left=true

deleted=false
if git show-ref --verify --quiet "refs/heads/$branch"; then
    tip=$(git rev-parse --verify --quiet "refs/heads/$branch") || refuse "cannot read the local branch $branch"
    if [ "$tip" != "$head" ] && ! git merge-base --is-ancestor "$tip" "$head" 2>/dev/null; then
        refuse "the local branch $branch holds commits pull request $pr does not (its tip ${tip:0:12} is not the PR's head ${head:0:12} or before it): left for the owner"
    fi
    git branch -D --quiet -- "$branch" 2>/dev/null || refuse "cannot delete the local branch $branch"
    deleted=true
fi

jq -n --arg p "$pr" --arg b "$branch" --arg i "$item" --argjson d "$deleted" --argjson l "$left" \
    '{ok: true, pr: ($p | tonumber), branch: $b, item: $i, deletedLocal: $d, remoteLeft: $l}'
