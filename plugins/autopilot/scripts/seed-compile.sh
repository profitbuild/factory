#!/usr/bin/env bash
# ============================================================
# Compiles the planted module of a /autopilot:seed-bugs run, after seed-fold.sh and before the panel (backlog #0-181). Prints one
# JSON object:
#   {"ok": true, "compiled": true|false, "modules", "reason"?}   or   {"ok": false, "reason"}
#
#   seed-compile.sh <branch> <change-head> <folded-head>
#
# Nothing compiled a plant before: in docs-after-p17 (2026-10-27) the seeder's `private static` method read the instance
# field `id`, so the planted module did not build. Security and architecture said so, and the panel was measured on a
# defect easier to see than the pattern's, a reviewer free to block for the build and not for the rule. What to compile,
# how, and how to read a failure is the configured profile's compile script (backlog #0-345: the modules the seeder's edit
# reaches, offline, `compiled: false` when the edit holds no source the build compiles, the compiler's first error
# named). This script holds what is the run's:
#   - refused, with nothing built: a tree that is not on <branch> at <folded-head>, a <folded-head> whose parent is not
#     <change-head>'s (not the fold of this change), a tree that is not clean; and a build that changed HEAD or a
#     tracked file (a reviewer would not read what was compiled).
# Not the full test gate (minutes and Docker per run, and a defect the tests catch would never reach the panel in the
# autopilot), and no retry by the seeder. ADR-0044 decision 9.
# Run by the seed-bugs workflow through factory-ops. Tested by plugins/autopilot/tests/test-seed-branch.sh.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
. "$FACTORY_SCRIPTS_DIR/_config.sh"

refuse() { jq -n --arg r "$1" '{ok: false, reason: $r}'; exit 0; }

[ $# -eq 3 ] || refuse "usage: seed-compile.sh <branch> <change-head> <folded-head>"
branch=$1 change=$2 folded=$3
[[ $branch =~ $SEED_BRANCH_RE ]] || refuse "not a seed branch name (review/<8 hex>): ${branch:0:40}"
for c in "$change" "$folded"; do [[ $c =~ ^[0-9a-f]{40}$ ]] || refuse "not a commit: ${c:0:40}"; done

on=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || refuse "cannot read HEAD"
[ "$on" = "$branch" ] || refuse "the tree is on $on, not on $branch"
[ "$(git rev-parse HEAD)" = "$folded" ] || refuse "HEAD is not the folded commit $folded"
parent=$(git rev-parse --verify --quiet "$change^1") || refuse "$change has no parent"
[ "$(git rev-parse --verify --quiet "$folded^1")" = "$parent" ] || refuse "$folded is not the fold of $change: their parents differ"
clean() { [ -z "$(git status --porcelain --untracked-files=normal -- . ':!.ai/runs')" ]; }
clean || refuse "the working tree is not clean: the fold left the seeder's edit committed and nothing else"

# The profile of main's configuration (base_ref), not of the merged change's parent: a change merged before the
# configuration existed is planted too. Fail closed.
cfg_base=$(base_ref)
why=$(profile_load "$cfg_base" 2>&1 >/dev/null) || refuse "no usable configuration or profile on $cfg_base: $(tr '\n' ';' <<<"$why")"
profile_load "$cfg_base" 2>/dev/null
log="$RUNS_DIR/seed-compile-${branch#review/}.log"
answer=$(profile_run compile "$change" "$folded" "$log")

if [ "$(git rev-parse HEAD)" != "$folded" ] || ! clean; then
    refuse "the build changed the working tree or HEAD: a reviewer would not read what was compiled"
fi
printf '%s' "$answer" | jq -e '(.ok|type == "boolean") and (if .ok then (.compiled|type == "boolean") else (.reason|type == "string") end)' >/dev/null 2>&1 \
    || refuse "the profile's compile gave no answer of its own: $(printf '%s' "$answer" | head -c 300)"
printf '%s\n' "$answer"
