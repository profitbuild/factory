#!/usr/bin/env bash
# ============================================================
# Takes the run's own branch back to a commit of its own past (backlog #0-415): the claim-settling
# round of the workflow, when it fails, drops what it committed and the run ships as it would have without it.
#   rewind-branch.sh <full sha>
#   {"ok":true,"head":"<sha>","dropped":["<sha>",...]}   or   {"ok":false,"reasons":["..."]}
# Refused, the tree as it was, unless every one of these holds:
#   - an autopilot run holds the lock and recorded its branch (state.sh branch), and HEAD is that branch;
#   - <sha> is a full commit sha and an ancestor of HEAD: only commits made on top of it are dropped, never another
#     line of history;
#   - <sha> holds a commit of the run: it is not the run's base (the lock's sha) nor one of its ancestors, so the
#     implementer's work under review is never dropped with the round's (review round 1: any ancestor of HEAD was
#     accepted, main's history included);
#   - the branch on origin, if it is there (a resumed item's draft), is <sha> or an ancestor of it, and this clone
#     holds it: what was pushed stays, so the next push is a fast-forward (no session may force-push). origin not
#     answering refuses too (fail closed: unknown is not "not pushed").
# Uncommitted changes go with the reset (`git reset --hard`); untracked files stay, as git leaves them, and are not
# part of any commit the run makes.
# Run by factory-ops for the workflow, like every script here, so no agent's Bash rule grants it.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"

refuse() { jq -n --arg r "$1" '{ok: false, reasons: [$r]}'; exit 0; }

[ "$#" -eq 1 ] || refuse "usage: rewind-branch.sh <full sha>"
target=$1
[[ $target =~ ^[0-9a-f]{40}$ ]] || refuse "not a full commit sha: ${target:0:80}"
git cat-file -e "$target^{commit}" 2>/dev/null || refuse "no commit $target in this clone"

[ -f "$STATE_DIR/LOCK" ] || refuse "no autopilot run holds the lock"
branch=$(lock_field 3) base=$(lock_field 2)
[ -n "$branch" ] || refuse "the run recorded no branch in the lock (state.sh branch)"
current=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) || refuse "HEAD is detached, not the run's branch $branch"
[ "$current" = "$branch" ] || refuse "HEAD is $current, not the run's branch $branch"

head=$(git rev-parse HEAD)
git merge-base --is-ancestor "$target" "$head" || refuse "$target is not an ancestor of HEAD ($head)"
if ! [[ $base =~ ^[0-9a-f]{40}$ ]] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
    refuse "the lock's base (${base:0:40}) is not a commit this clone holds"
fi
# Exit 1 is "not an ancestor", the one answer that lets the rewind on; 0 refuses, and so does any error (review round
# 2: under `!` an error read as "not an ancestor").
git merge-base --is-ancestor "$target" "$base"; rc=$?
[ "$rc" -ne 0 ] || refuse "$target holds no commit of the run: it is the run's base $base or older"
[ "$rc" -eq 1 ] || refuse "cannot tell whether $target is older than the run's base $base (git merge-base exit $rc)"

remote=$(git ls-remote --heads origin "refs/heads/$branch" 2>/dev/null) || refuse "origin did not answer for $branch"
pushed=$(awk 'NR == 1 { print $1 }' <<<"$remote")
if [ -n "$pushed" ]; then
    git cat-file -e "$pushed^{commit}" 2>/dev/null || refuse "origin's $branch is at $pushed, which this clone does not hold"
    git merge-base --is-ancestor "$pushed" "$target" \
        || refuse "origin's $branch is at $pushed, not $target or an ancestor of it: the rewind would need a force-push"
fi

dropped=$(git rev-list "$target..$head") || refuse "git rev-list $target..$head failed"
git reset --quiet --hard "$target" || refuse "git reset --hard $target failed"
[ "$(git rev-parse HEAD)" = "$target" ] || refuse "HEAD is not $target after the reset"
jq -n --arg h "$target" --argjson d "$(printf '%s\n' "$dropped" | sed '/^$/d' | jq -R . | jq -s .)" '{ok: true, head: $h, dropped: $d}'
