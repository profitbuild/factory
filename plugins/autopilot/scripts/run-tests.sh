#!/usr/bin/env bash
# ============================================================
# Deterministic test gate of the autopilot, run before the review panel (a reviewer never judges code
# that does not build). Prints JSON:
#   {"status":"pass|fixable|stop", "exitCode", "modules", "log", "head", "artifact", "summary": [last relevant lines]}
#   pass    — the profile's build succeeded for the affected modules (its tests and coverage check)
#   fixable — the build or a test failed: the implementer gets the summary and fixes it
#   stop    — the environment failed (no Docker, a dependency could not be downloaded): a human looks
# Usage: run-tests.sh [--working-tree] [--clean] <item-id> <round> [base-ref]
# --clean: every configured module is built, from nothing built before (its build script's `clean` argument), for the first
# gate after the workflow took the branch back (rewind-branch.sh, backlog #0-415): a build that does not clean keeps the
# dropped round's output, and a resource it added would still reach this gate's tests (measured on the build of a
# product of this plugin: the classes of a removed source are deleted, a removed resource stays in the build's output).
# Affected modules: the profile's answer (changed-paths.sh, `modules` and `allModules`). What is built and how, and what
# its reports say, is the configured profile's build script (plugins/autopilot/profiles/<profile>/, backlog #0-345): this
# script decides whether to build, keeps the
# working tree as it was and writes the answer and the artifact, for any profile. Never skip tests here: this is the gate.
#
# The gate's artifact (backlog #0-160): on a pass, .ai/runs/<item>/gate-r<round>.json (<round> as given: the
# autopilot passes <round>-<attempt>, so gate-r1-0.json; the manual /autopilot:review passes 1) says what the gate
# tested and what it produced — the HEAD, the modules asked for (`modules`) and those the numbers come
# from (`built`: with `-am` also what they depend on, shared), per module the tests run, failed, errored
# and skipped and the line coverage, as the profile's build reads them from its reports, only from files this run
# wrote — and names dependency-tree-r<round>.txt (the resolved dependencies of the same modules). The reviewers
# are read-only (no build tool), so before #0-160 they were told only "the gate passed", and every claim about
# a test, the coverage or the resolved version of a library went to their `unverified` list. A report that
# cannot be read stops the gate: an artifact with missing numbers would read as zero tests.
#
# --working-tree: for the owner's own /autopilot:review, which reviews uncommitted changes, and /autopilot:ship, which
# runs it on a clean tree, after its commit and before its push (backlog #0-397). The gate then tests the
# working tree instead of refusing it, records `dirty: true`, and checks that the build left the tree as it
# found it. Refused while an autopilot run holds the lock: the autopilot tests commits.
#
# The secret scan (backlog #0-156, ADR-0075): before the build, the configuration's secretScan.command scans the
# branch's commits, <base>..HEAD, as CI's Secret Scan will once they are pushed (this repository is public, so a secret
# on a pushed branch is published; and CI reads every commit, so a fix in a later commit does not clear it). The
# devcontainer's pre-commit hook (.githooks/pre-commit) refuses such a commit before it exists, and the implementer
# fixes its file there; so what the gate finds (exit 1: a secret-shaped string, an allow marker without its reason) is
# in a file of a commit git made without that hook, or in a commit's message, which that hook does not see (backlog
# #0-436). Only a rewrite of the branch fixes either, and no agent may rewrite one (`git rebase` is denied): the gate
# stops for the owner, with the scan's lines (commit, file, line, rule: never the value).
# A scan that cannot run (exit 2: no betterleaks of CI's version) stops it too, as a build without Docker does; with
# --working-tree, the owner's /autopilot:review on a host that may have no betterleaks, it is a line of the summary instead
# ("the secret scan did not run": /autopilot:ship reads that line and pushes nothing, so keep its words), and
# the owner's commit and push still meet the hooks they opted into, and CI. Uncommitted changes (--working-tree) are
# not scanned here: the scan reads commits, and the pre-commit hook reads them when they are committed.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
. "$FACTORY_SCRIPTS_DIR/_config.sh"

working_tree=false clean=""
while :; do
    case "${1:-}" in
        --working-tree) working_tree=true; shift ;;
        --clean) clean=clean; shift ;;
        *) break ;;
    esac
done
item=${1:?item id}; round=${2:?round}; base=${3:-$(base_ref)}
safe_item=$(printf '%s' "$item" | tr -c 'A-Za-z0-9._-' '-')
# The round names files the gate removes and writes (rm -f below): letters, digits and dashes only.
case "$round" in ''|*[!A-Za-z0-9-]*)
    jq -n --arg r "$round" '{status:"stop", exitCode:-1, modules:"", log:"", head:"", artifact:null, summary:["invalid round: " + $r]}'
    exit 0 ;;
esac
dir="$RUNS_DIR/$safe_item"; mkdir -p "$dir"
log="$dir/tests-r$round.log"
artifact="$dir/gate-r$round.json"
tree="$dir/dependency-tree-r$round.txt"
rm -f "$artifact" "$tree"

# stop <head> <reason> — the gate refuses or the environment failed
stop() {
    jq -n --arg log "$log" --arg h "$1" --arg r "$2" '{status:"stop", exitCode:-1, modules:"", log:$log, head:$h, artifact:null, summary:[$r]}'
    exit 0
}

# The state of the working tree outside .ai/runs: the status, the diff against HEAD and every untracked
# file's content. Equal before and after the build means the build changed nothing a reviewer reads.
tree_state() {
    git status --porcelain --untracked-files=normal -- . ':!.ai/runs'
    git diff HEAD --binary | git hash-object --stdin
    git ls-files -o --exclude-standard -- . ':!.ai/runs' | git hash-object --stdin-paths
}

if [ "$working_tree" = true ]; then
    # Before the configuration is read or its secret scan run (both from the working tree, which a run never reads): the
    # lock and the seed record are in the run's state directory since backlog #0-236 (review round 1 of factory#68,
    # arc-3b71: these two still named .ai/runs/, so they never fired and only changed-paths.sh's later refusal held).
    [ -f "$STATE_DIR/LOCK" ] && stop "" "--working-tree is for the owner's /autopilot:review and /autopilot:ship only; an autopilot run (it holds the lock, $STATE_DIR/LOCK) tests commits"
    # Nor during a /autopilot:seed-bugs run (review round 2 of #0-345): it reads the working tree's configuration, which a run
    # never does; changed-paths.sh --working-tree refuses the same.
    [ -f "$STATE_DIR/SEED" ] && stop "" "--working-tree is for the owner's /autopilot:review and /autopilot:ship only; a /autopilot:seed-bugs run is recorded in $STATE_DIR/SEED"
else
    # The gate tests a commit, not a working tree: uncommitted changes would be tested but never reviewed.
    [ -n "$(git status --porcelain --untracked-files=normal -- . ':!.ai/runs')" ] && \
        stop "" "the working tree is not clean: commit or remove the changes, the gate tests HEAD only"
fi
head=$(git rev-parse HEAD)
state_before=$(tree_state)
dirty=false
[ -n "$(git status --porcelain --untracked-files=normal -- . ':!.ai/runs')" ] && dirty=true

# write_artifact <modules> <tests JSON> <coverage JSON> <tree path or ""> <note>
write_artifact() {
    jq -n --arg h "$head" --argjson d "$dirty" --arg m "$1" --arg log "$log" --argjson t "$2" --argjson c "$3" \
        --arg tree "$4" --arg note "$5" \
        '{head:$h, dirty:$d, modules:$m, built:(($t + $c) | keys), log:$log, tests:$t, coverage:$c,
          totals:{tests:([$t[].tests]|add // 0), failures:([$t[].failures]|add // 0),
                  errors:([$t[].errors]|add // 0), skipped:([$t[].skipped]|add // 0)},
          dependencyTree:(if $tree == "" then null else $tree end), note:$note}' > "$artifact"
}

# The profile of the configuration on the base commit (fail closed: without one, nothing says how to build).
# With --working-tree (the owner's /autopilot:review and /autopilot:ship) the working tree's: the change under review may be the configuration itself.
cfg_ref=$base; tree_flag=(); [ "$working_tree" = true ] && { cfg_ref=""; tree_flag=(--working-tree); }
why=$(profile_load "$cfg_ref" 2>&1 >/dev/null) || stop "$head" "no usable configuration or profile on ${cfg_ref:-the working tree}: $(tr '\n' ';' <<<"$why")"
profile_load "$cfg_ref" 2>/dev/null

# The secret scan of the branch's commits (backlog #0-156; the header says why and how its answer counts).
scan_cmd=$(config_get '.secretScan.command')
scan_note='[]'
scan_out=$(bash "$scan_cmd" "$base" HEAD 2>&1); scan_rc=$?
scan_errors=$(grep '^::error' <<<"$scan_out" | head -5 | tr '\n' ' ')
case "$scan_rc" in
    0) ;;
    1)
        stop "$head" "the secret scan found, in $base..HEAD, what CI's Secret Scan will report, in a commit's message or in a file the pre-commit hook did not scan: nothing is pushed, the owner fixes that commit (backlog #0-156, #0-436): ${scan_errors:-no line of its own}" ;;
    *)
        first=${scan_errors:-$(head -1 <<<"$scan_out")}
        if [ "$working_tree" = true ]; then
            scan_note=$(jq -nc --arg l "the secret scan did not run (exit $scan_rc): ${first:0:300}" '[$l]')
        else
            stop "$head" "the secret scan could not run (exit $scan_rc): ${first:0:300}"
        fi ;;
esac
# Beside this script (_common.sh resolved it before its cd into the clone), whatever form of path ran it (#0-278).
paths=$(bash "$FACTORY_SCRIPTS_DIR/changed-paths.sh" "${tree_flag[@]+"${tree_flag[@]}"}" "$base")
if ! printf '%s' "$paths" | jq -e '(.error == null) and (.modules|type == "array")' >/dev/null 2>&1; then
    stop "$head" "changed-paths failed: $paths"
fi
all=$(printf '%s' "$paths" | jq -r '.allModules')
mods=$(printf '%s' "$paths" | jq -r '.modules | join(",")')
if [ "$working_tree" = true ]; then
    # changed-paths.sh reads commits only; the uncommitted files count too, by the same rule (_common.sh).
    local_files=$( { git diff --name-only HEAD; git ls-files -o --exclude-standard; } | grep -v '^\.ai/runs/' || true)
    local_paths=$(profile_run paths modules <<<"$local_files")
    printf '%s' "$local_paths" | jq -e '(.modules|type == "array") and (.allModules|type == "boolean")' >/dev/null 2>&1 \
        || stop "$head" "the profile's paths script failed: $local_paths"
    unknown=$(printf '%s' "$local_paths" | jq -r '(.unknownModules // []) | join(", ")')
    # A module the configuration does not name would not be built (review round 1 of #0-345): the gate stops for the owner.
    [ -z "$unknown" ] || stop "$head" "a module the configuration does not name would not be built: $unknown"
    local_mods=$(printf '%s' "$local_paths" | jq -r '.modules[]')
    [ "$(printf '%s' "$local_paths" | jq -r '.allModules')" = true ] && all=true
    mods=$(printf '%s\n%s\n' "$(printf '%s' "$mods" | tr ',' '\n')" "$local_mods" | sed '/^$/d' | sort -u | paste -sd, -)
fi
# --clean builds every configured module (review round 1 of #0-415 part b1, architecture): the dropped round may have
# left output in a module the rest of the branch does not touch, which a clean of the branch's modules alone would keep.
[ -n "$clean" ] && all=true
[ "$all" = true ] && mods=$(config_get '.modules | join(",")')
if [ -z "$mods" ]; then
    write_artifact "" '{}' '{}' "" "no module changed: nothing to build"
    jq -n --arg log "$log" --arg h "$head" --arg a "$artifact" --argjson n "$scan_note" '{status:"pass", exitCode:0, modules:"", log:$log, head:$h, artifact:$a, summary:(["no module changed: nothing to build"] + $n)}'
    exit 0
fi

marker="$dir/.gate-start-r$round"
# shellcheck disable=SC2086 # $clean is empty or the one word clean: unquoted, an empty one is no argument
built=$(profile_run build "$mods" "$log" "$tree" "$marker" $clean)
if ! printf '%s' "$built" | jq -e '(.status|IN("pass","fixable","stop")) and (.exitCode|type == "number") and (.status != "pass" or .exitCode == 0)
        and (.summary|type == "array") and (.tests|type == "object") and (.coverage|type == "object")' >/dev/null 2>&1; then
    stop "$head" "the profile's build gave no answer of its own: $(printf '%s' "$built" | head -c 300)"
fi
status=$(printf '%s' "$built" | jq -r .status)
rc=$(printf '%s' "$built" | jq -r .exitCode)
summary=$(printf '%s' "$built" | jq -c .summary)
summary=$(jq -nc --argjson b "$summary" --argjson n "$scan_note" '$b + $n')
if [ "$status" = pass ]; then
    write_artifact "$mods" "$(printf '%s' "$built" | jq -c .tests)" "$(printf '%s' "$built" | jq -c .coverage)" "$tree" ""
fi
rm -f "$marker"

# The build must not have changed what the reviewers read (a generated file, a plugin rewriting sources):
# a commit's tracked files, or with --working-tree the whole working tree as it was before the build.
if [ "$working_tree" = true ]; then changed=$([ "$(tree_state)" != "$state_before" ] && echo yes)
else changed=$([ -n "$(git status --porcelain --untracked-files=no)" ] && echo yes); fi
if [ "$(git rev-parse HEAD)" != "$head" ] || [ -n "$changed" ]; then
    status=stop; rm -f "$artifact"
    summary=$(jq -n '["the build changed the working tree or HEAD: a reviewer would not read what was tested"]')
fi
art=null; [ "$status" = pass ] && art=$(jq -n --arg a "$artifact" '$a')
jq -n --arg s "$status" --argjson rc "$rc" --arg m "$mods" --arg log "$log" --arg h "$head" --argjson a "$art" --argjson sum "$summary" \
    '{status:$s, exitCode:$rc, modules:$m, log:$log, head:$h, artifact:$a, summary:$sum}'
