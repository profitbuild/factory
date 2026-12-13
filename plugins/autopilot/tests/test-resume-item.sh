#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/resume-item.sh (backlog #0-215), in a temporary repository: a run resumes on the item's
# existing branch, and every refusal (a bad argument, a tree that is not a clean main at the base, a branch that does
# not exist or that no run started, one whose plugins/autopilot/scripts is not the base's, #0-253) leaves the tree on a clean main.
# Run: plugins/autopilot/tests/test-resume-item.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

R=$WORK/repo
git init -q -b main "$R"
cd "$R" || exit 1
git config user.email t@t && git config user.name t
mkdir -p plugins/autopilot/scripts
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/resume-item.sh plugins/autopilot/scripts/
printf '.ai/runs/\n' > .gitignore
printf '# Backlog\n' > BACKLOG.md
git add -A && git commit -qm base
base=$(git rev-parse HEAD)
# A branch an earlier run started (its work directory), and one that holds none.
git switch -q -c fix/0-25-queue-version
mkdir -p .ai/work/0-25 && printf '# #0-25 x\n' > .ai/work/0-25/progress.md
git add -A && git commit -qm start
started=$(git rev-parse HEAD)
git switch -q main
git branch fix/0-26-no-work-dir

run() { plugins/autopilot/scripts/resume-item.sh "$@"; }

# refused <name> <reason text> <args...> — answers ok:false with that reason, and the tree is as it was: on main at base,
# with the same status (a dirty tree stays as dirty as it was).
refused() {
    local name=$1 want=$2 out before; shift 2
    before=$(git status --porcelain --untracked-files=all)
    out=$(run "$@")
    if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e --arg w "$want" '.reasons[0] | contains($w)' <<<"$out" >/dev/null \
       && [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ "$(git rev-parse HEAD)" = "$base" ] \
       && [ "$(git status --porcelain --untracked-files=all)" = "$before" ]; then ok "$name"
    else fail "$name: expected a refusal naming '$want', the tree unchanged on main, got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
}

echo "resume-item (backlog #0-215)"
refused "no arguments"                     "usage: resume-item.sh"
refused "one argument too many"            "usage: resume-item.sh"         "$base" fix/0-25-queue-version extra
refused "a short sha"                      "not a commit sha"              "${base:0:12}" fix/0-25-queue-version
refused "main is not an item's branch"     "not an item's branch"          "$base" main
refused "an option, not a branch"          "not an item's branch"          "$base" -c
refused "a branch without an item"         "not an item's branch"          "$base" fix/queue-version
refused "a branch that does not exist"     "no local branch fix/0-27-x"    "$base" fix/0-27-x
refused "a branch no run started"          "holds no .ai/work/0-26/progress.md" "$base" fix/0-26-no-work-dir

printf 'x\n' > untracked.txt
refused "an untracked file"                "not clean"                     "$base" fix/0-25-queue-version
rm untracked.txt
printf 'changed\n' >> BACKLOG.md
refused "a changed tracked file"           "not clean"                     "$base" fix/0-25-queue-version
git checkout -q -- BACKLOG.md

other=$(git commit-tree "$base^{tree}" -p "$base" -m other)
refused "main not at the base"             "not at the base commit"        "$other" fix/0-25-queue-version

git switch -q fix/0-26-no-work-dir
out=$(run "$base" fix/0-25-queue-version)
if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e '.reasons[0] | contains("not on main")' <<<"$out" >/dev/null \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = fix/0-26-no-work-dir ]; then ok "not on main: refused, the tree stays"
else fail "not on main: got $out"; fi
git switch -q main

out=$(run "$base" fix/0-25-queue-version)
if [ "$(jq -c . <<<"$out")" = "$(jq -nc --arg h "$started" '{ok: true, branch: "fix/0-25-queue-version", item: "0-25", head: $h}')" ] \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = fix/0-25-queue-version ] && [ -z "$(git status --porcelain --untracked-files=all)" ]; then
    ok "the run's branch: switched, item and head answered"
else fail "the run's branch: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi

echo "resume-item: a branch whose factory scripts are not the base's (backlog #0-253)"
# A branch an earlier run started, then main changes a factory script: the branch's copy is the old one.
git switch -q -c fix/0-28-stale-scripts
mkdir -p .ai/work/0-28 && printf '# #0-28 x\n' > .ai/work/0-28/progress.md
git add -A && git commit -qm start-0-28
git switch -q main
printf '# a newer factory script\n' > plugins/autopilot/scripts/newer.sh
git add -A && git commit -qm newer-script
moved=$(git rev-parse HEAD)
out=$(run "$moved" fix/0-28-stale-scripts)
if [ "$(jq -r .ok <<<"$out")" = false ] \
   && jq -e '.reasons[0] | contains("plugins differs from the base commit") and contains("merge main into it, then resume")' <<<"$out" >/dev/null \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ "$(git rev-parse HEAD)" = "$moved" ] \
   && [ -z "$(git status --porcelain --untracked-files=all)" ]; then
    ok "a branch with the old factory scripts: refused before the switch, naming the fix, the tree a clean main"
else fail "a branch with the old factory scripts: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
# The fix the reason names: main merged into the branch, then the resume goes through.
git switch -q fix/0-28-stale-scripts && git merge -q --no-edit main && git switch -q main
out=$(run "$moved" fix/0-28-stale-scripts)
if [ "$(jq -r .ok <<<"$out")" = true ] && [ "$(git rev-parse --abbrev-ref HEAD)" = fix/0-28-stale-scripts ]; then
    ok "the same branch with main merged into it: resumed"
else fail "the same branch with main merged into it: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
git switch -q main

# Backlog #0-345: the plugin's directory is compared as plugins/autopilot/scripts is (the gate runs its profile's scripts).
git switch -q -c fix/0-29-stale-plugin
mkdir -p .ai/work/0-29 && printf '# #0-29 x\n' > .ai/work/0-29/progress.md
git add -A && git commit -qm start-0-29
git switch -q main
mkdir -p plugins/autopilot/profiles/p && printf '# a newer profile script\n' > plugins/autopilot/profiles/p/build.sh
git add -A && git commit -qm newer-profile
moved=$(git rev-parse HEAD)
out=$(run "$moved" fix/0-29-stale-plugin)
if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e '.reasons[0] | contains("plugins differs from the base commit")' <<<"$out" >/dev/null \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = main ]; then
    ok "a branch with the old plugin: refused before the switch"
else fail "a branch with the old plugin: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi

if [ "$failures" -gt 0 ]; then echo "$failures resume-item test(s) failed."; exit 1; fi
echo "All resume-item tests passed."
