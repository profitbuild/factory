#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/rewind-branch.sh (incident-platform backlog #0-415), in a temporary repository
# with a bare origin: the run's branch goes back to a commit of its own past, and every refusal (a bad argument, no
# lock or no branch in it, HEAD not the run's branch, a commit off HEAD's line, a branch on origin past the commit or
# one this clone does not hold, an origin that does not answer) leaves HEAD and the tree as they were.
# Run: plugins/autopilot/tests/test-rewind-branch.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

git init -q --bare "$WORK/origin.git"
R=$WORK/repo
git init -q -b main "$R"
cd "$R" || exit 1
git config user.email t@t && git config user.name t
git remote add origin "$WORK/origin.git"
mkdir -p plugins/autopilot/scripts
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/rewind-branch.sh plugins/autopilot/scripts/
printf '.ai/runs/\n' > .gitignore
git add -A && git commit -qm base && BASE=$(git rev-parse HEAD)
git push -q origin main
BR=feat/0-1-settle
git switch -q -c "$BR"
echo a > a.txt && git add a.txt && git commit -qm a && A=$(git rev-parse HEAD)
echo b > b.txt && git add b.txt && git commit -qm b && B=$(git rev-parse HEAD)
echo c > c.txt && git add c.txt && git commit -qm c && C=$(git rev-parse HEAD)
# A commit off the branch's line: on main.
git switch -q main && echo s > s.txt && git add s.txt && git commit -qm side && SIDE=$(git rev-parse HEAD) && git switch -q "$BR"
mkdir -p .ai/runs .git/autopilot
lock() { printf '%s\n' "$1" > .git/autopilot/LOCK; }
lock "run-1 $BASE $BR"

run() { plugins/autopilot/scripts/rewind-branch.sh "$@"; }

# refused <name> <reason text> <args...> — ok:false naming that reason, and HEAD, the branch and the status as they were.
refused() {
    local name=$1 want=$2 out head before ref; shift 2
    head=$(git rev-parse HEAD) ref=$(git symbolic-ref --quiet --short HEAD || echo detached)
    before=$(git status --porcelain --untracked-files=all)
    out=$(run "$@")
    if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e --arg w "$want" '.reasons[0] | contains($w)' <<<"$out" >/dev/null \
       && [ "$(git rev-parse HEAD)" = "$head" ] && [ "$(git symbolic-ref --quiet --short HEAD || echo detached)" = "$ref" ] \
       && [ "$(git status --porcelain --untracked-files=all)" = "$before" ]; then ok "$name"
    else fail "$name: expected a refusal naming '$want', HEAD and the tree unchanged, got $out"; fi
}

echo "rewind-branch (incident-platform backlog #0-415)"
refused "no arguments"                       "usage: rewind-branch.sh"
refused "one argument too many"              "usage: rewind-branch.sh"      "$A" extra
refused "a short sha"                        "not a full commit sha"        "${A:0:12}"
refused "an option, not a sha"               "not a full commit sha"        --hard
refused "a sha this clone does not hold"     "no commit"                    "$(printf 'e%.0s' $(seq 40))"
rm .git/autopilot/LOCK
refused "no lock"                            "no autopilot run holds the lock" "$A"
lock "run-1 $BASE"
refused "a lock with no branch"              "recorded no branch"           "$A"
lock "run-1 $BASE feat/0-2-other"
refused "HEAD is not the run's branch"       "not the run's branch feat/0-2-other" "$A"
lock "run-1 $BASE $BR"
git switch -q --detach "$C"
refused "a detached HEAD"                    "HEAD is detached"             "$A"
git switch -q "$BR"
refused "a commit off HEAD's line"           "not an ancestor of HEAD"      "$SIDE"
# Never below the run: its base, or anything older, holds none of its commits (review round 1).
refused "the run's base"                     "holds no commit of the run"   "$BASE"
lock "run-1 $(printf 'f%.0s' $(seq 40)) $BR"
refused "a lock whose base is not here"      "is not a commit this clone holds" "$A"
lock "run-1 short $BR"
refused "a lock whose base is not a sha"     "is not a commit this clone holds" "$A"
lock "run-1 $BASE $BR"
# A git that fails on the lower bound's question refuses too (review round 2: under `!` an error read as "not an
# ancestor"): a git on PATH that answers 128 for that one call and runs the real one for every other.
REAL_GIT=$(command -v git); mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\n[ "$*" = "merge-base --is-ancestor %s %s" ] && exit 128\nexec "%s" "$@"\n' "$A" "$BASE" "$REAL_GIT" > "$WORK/bin/git"
chmod +x "$WORK/bin/git"
PATH="$WORK/bin:$PATH" refused "git fails on the lower bound" "cannot tell whether" "$A"

# origin holds the branch past the commit: the rewind would need a force-push.
git push -q origin "$BR"
refused "origin's branch past the commit"    "would need a force-push"      "$A"
# origin holds a commit this clone does not have.
G=$WORK/other && git clone -q "$WORK/origin.git" "$G" 2>/dev/null \
  && (cd "$G" && git switch -q "$BR" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m elsewhere && git push -q origin "$BR")
refused "origin's branch at a commit not here" "which this clone does not hold" "$A"
git push -q -f origin "$B:refs/heads/$BR"
# origin does not answer.
git remote set-url origin "$WORK/no-such.git"
refused "origin does not answer"             "origin did not answer"        "$B"
git remote set-url origin "$WORK/origin.git"

# The rewind: origin's branch at B, back to B; an uncommitted change goes, an untracked file stays.
echo changed >> a.txt && echo new > untracked.txt
out=$(run "$B")
if [ "$(jq -r .ok <<<"$out")" = true ] && [ "$(jq -r .head <<<"$out")" = "$B" ] && [ "$(jq -c .dropped <<<"$out")" = "[\"$C\"]" ] \
   && [ "$(git rev-parse HEAD)" = "$B" ] && [ "$(git symbolic-ref --short HEAD)" = "$BR" ] \
   && [ "$(git status --porcelain --untracked-files=all)" = "?? untracked.txt" ]; then ok "back to the pushed commit: one dropped, the tree clean but the untracked file"
else fail "rewind to the pushed commit: got $out, HEAD $(git rev-parse HEAD), status $(git status --porcelain | tr '\n' ' ')"; fi
rm -f untracked.txt
refused "origin's branch past the commit, after a rewind" "would need a force-push" "$A"

# Not on origin at all: back two commits.
git push -q origin --delete "$BR"
echo c > c.txt && git add c.txt && git commit -qm c2 && C2=$(git rev-parse HEAD)
out=$(run "$A")
if [ "$(jq -r .ok <<<"$out")" = true ] && [ "$(jq -c '.dropped | sort' <<<"$out")" = "$(jq -nc --arg b "$B" --arg c "$C2" '[$b, $c] | sort')" ] \
   && [ "$(git rev-parse HEAD)" = "$A" ]; then ok "a branch not on origin: back two commits"
else fail "a branch not on origin: got $out, HEAD $(git rev-parse HEAD)"; fi
out=$(run "$A")
if [ "$(jq -r .ok <<<"$out")" = true ] && [ "$(jq -c .dropped <<<"$out")" = "[]" ]; then ok "to HEAD itself: nothing dropped"
else fail "to HEAD itself: got $out"; fi

if [ "$failures" -gt 0 ]; then echo "rewind-branch: $failures failed"; exit 1; fi
echo "rewind-branch: all passed"
