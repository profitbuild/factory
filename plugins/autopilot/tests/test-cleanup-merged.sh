#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/cleanup-merged.sh (backlog #0-326), in a temporary repository with a bare origin and a
# fake gh on PATH: a merged item's local branch goes and origin is checked; anything else (a PR not merged, a branch
# that is not an item's, a local commit the PR does not hold, a bad argument, not on main) deletes nothing.
# Run: plugins/autopilot/tests/test-cleanup-merged.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

git init -q --bare -b main "$WORK/origin.git"
R=$WORK/repo
git init -q -b main "$R"
cd "$R" || exit 1
git config user.email t@t && git config user.name t
git remote add origin "$WORK/origin.git"
mkdir -p plugins/autopilot/scripts
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/cleanup-merged.sh plugins/autopilot/scripts/
printf '.ai/runs/\n' > .gitignore
git add -A && git commit -qm base && git push -q origin main

# The fake gh: `gh pr view <n> --json …` prints $FAKE/pr-<n>.json, or fails when there is none.
FAKE=$WORK/fake
mkdir -p "$FAKE/bin"
cat > "$FAKE/bin/gh" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2" = "pr view" ] && [ -f "$FAKE/pr-\$3.json" ] && cat "$FAKE/pr-\$3.json" && exit 0
exit 1
EOF
chmod +x "$FAKE/bin/gh"
export PATH="$FAKE/bin:$PATH"
pr() { jq -n --arg s "$2" --arg b "$3" --arg h "$4" '{state: $s, headRefName: $b, headRefOid: $h}' > "$FAKE/pr-$1.json"; }

# branch <name>: an item's branch with one commit, pushed; prints its tip.
branch() {
    git switch -q -c "$1" main
    printf '%s\n' "$1" > "work-${1//\//-}.txt" && git add -A && git commit -qm "$1"
    git push -q origin "$1"
    git rev-parse HEAD
    git switch -q main
}
run() { plugins/autopilot/scripts/cleanup-merged.sh "$@"; }
has_local()  { git show-ref --verify --quiet "refs/heads/$1"; }
has_remote() { [ -n "$(git ls-remote --heads origin "refs/heads/$1")" ]; }

echo "cleanup-merged (backlog #0-326)"
tip=$(branch fix/0-1-a)
pr 11 MERGED fix/0-1-a "$tip"
git push -q origin --delete fix/0-1-a        # as GitHub does on merge
out=$(run 11)
if [ "$(jq -c . <<<"$out")" = '{"ok":true,"pr":11,"branch":"fix/0-1-a","item":"0-1","deletedLocal":true,"remoteLeft":false}' ] \
   && ! has_local fix/0-1-a; then ok "a merged item's branch: deleted locally, gone from origin"
else fail "a merged item's branch: got $out"; fi

out=$(run 11)
if [ "$(jq -c '[.ok, .deletedLocal, .remoteLeft]' <<<"$out")" = '[true,false,false]' ]; then ok "run again: nothing left to delete, ok"
else fail "run again: got $out"; fi

tip=$(branch fix/0-2-b)
pr 12 MERGED fix/0-2-b "$tip"
out=$(run 12)
if [ "$(jq -c '[.ok, .deletedLocal, .remoteLeft]' <<<"$out")" = '[true,true,true]' ] && has_remote fix/0-2-b; then
    ok "origin still holds it: reported (remoteLeft), not deleted"
else fail "origin still holds it: got $out"; fi

# refused <name> <reason text> <args...>: ok:false with that reason, and every branch as it was.
refused() {
    local name=$1 want=$2 out before; shift 2
    before=$(git for-each-ref --format='%(refname) %(objectname)' refs/heads; git ls-remote --heads origin)
    out=$(run "$@")
    if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e --arg w "$want" '.reasons[0] | contains($w)' <<<"$out" >/dev/null \
       && [ "$(git for-each-ref --format='%(refname) %(objectname)' refs/heads; git ls-remote --heads origin)" = "$before" ]; then ok "$name"
    else fail "$name: expected a refusal naming '$want', nothing deleted, got $out"; fi
}
tip=$(branch fix/0-3-c)
pr 13 OPEN fix/0-3-c "$tip";   refused "a PR still open"              "is OPEN, not MERGED" 13
pr 14 CLOSED fix/0-3-c "$tip"; refused "a PR closed without a merge"  "is CLOSED, not MERGED" 14
pr 15 MERGED main "$tip";      refused "a PR from main"               "not an item's branch" 15
pr 16 MERGED feature/x "$tip"; refused "a branch of another shape"    "not an item's branch" 16
pr 17 MERGED fix/0-3-c nothex; refused "no head commit"               "gave no head commit" 17
refused "no such PR"                       "gh pr view 99 failed"     99
refused "not a number"                     "not a pull request number" 'x;rm'
refused "no argument"                      "usage: cleanup-merged.sh"
refused "two arguments"                    "usage: cleanup-merged.sh" 13 14

# The owner's commit on the branch, not in the PR: the branch stays.
git switch -q fix/0-3-c && printf 'mine\n' > mine.txt && git add -A && git commit -qm mine && git switch -q main
pr 18 MERGED fix/0-3-c "$tip"
refused "a local commit the PR does not hold"  "holds commits pull request 18 does not" 18

git switch -q fix/0-3-c
pr 19 MERGED fix/0-1-a "$tip"
refused "not on main"                      "not on main" 19
git switch -q main

# Review round 1: origin is read before the deletion, so an unreadable origin deletes nothing.
tip=$(branch fix/0-4-d)
pr 20 MERGED fix/0-4-d "$tip"
git remote set-url origin "$WORK/no-such-origin.git"
out=$(run 20)
if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e '.reasons[0] | contains("cannot read origin")' <<<"$out" >/dev/null && has_local fix/0-4-d; then
    ok "origin unreadable: refused before the deletion, the branch stays"
else fail "origin unreadable: got $out"; fi
git remote set-url origin "$WORK/origin.git"
# The PR author's branch name is not quoted back, only its length.
pr 21 MERGED 'feature/<script>' "$tip"
out=$(run 21)
if jq -e '.reasons[0] | (contains("a name of 16 characters") and (contains("<script>") | not))' <<<"$out" >/dev/null; then
    ok "a refused branch name is not quoted, only its length"
else fail "a refused branch name: got $out"; fi

if [ "$failures" -gt 0 ]; then echo "$failures cleanup-merged test(s) failed."; exit 1; fi
echo "All cleanup-merged tests passed."
