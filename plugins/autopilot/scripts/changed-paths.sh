#!/usr/bin/env bash
# ============================================================
# What the current branch changes relative to its merge base with the base branch, as JSON. The
# autopilot uses it to pick the reviewers to run and to stop on changes only the owner may make, and two
# more things:
#   areas      the modules and areas the diff reaches, in the vocabulary of **Touches:**
#              (plugins/autopilot/scripts/_backlog.sh) — compared with the item's Touches and the architect's plan;
#   ruleFiles  the rule files of .ai/rules/review/ that apply to this diff: general, architecture and
#              security always, docs for a Markdown change, the others when the profile says so — the implementer
#              self-checks against those its plan did not list, before the panel sees the change.
# Stack-neutral since backlog #0-345: what a change means for the product's stack (its modules, the review dimensions
# beyond the core's, the reasons only that stack knows to stop for the owner) is the configured profile's paths script
# (plugins/autopilot/profiles/<profile>/), whose `dimensions` and `humanReasons` the workflow reads by those names.
#   changed-paths.sh [--working-tree] [base-ref] [since-sha]
# --working-tree: the configuration and profile as the working tree has them, not as the base does: for the owner's
# /autopilot:review and /autopilot:ship only (run-tests.sh --working-tree), where the change under review may be the configuration itself; refused
# while an autopilot run holds the lock, as run-tests.sh refuses it, and while a /autopilot:seed-bugs run is recorded (a run reads
# them from its base commit).
# With since-sha, "delta" lists what changed since that commit (for review rounds 2+), and "deltaOutsideTests" those
# of its files that are not a new test: a file the delta changes or deletes, adds outside the profile's `testPaths`, or
# adds as anything but a regular file (a symlink, a gitlink) (the claim-settling round, backlog #0-415); without
# since-sha it is null, never an empty list.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
# Beside this script: _common.sh resolved FACTORY_SCRIPTS_DIR before its cd into the clone (#0-278).
. "$FACTORY_SCRIPTS_DIR/_protected.sh"
. "$FACTORY_SCRIPTS_DIR/_config.sh"

config_ref=base
if [ "${1:-}" = --working-tree ]; then
    [ -f "$STATE_DIR/LOCK" ] && { jq -n '{error:"--working-tree is for /autopilot:review and /autopilot:ship only; an autopilot run holds the lock"}'; exit 1; }
    # A /autopilot:seed-bugs run holds no lock, but its record (review round 1 of #0-345): its gate reads the base's configuration.
    [ -f "$STATE_DIR/SEED" ] && { jq -n '{error:"--working-tree is for /autopilot:review and /autopilot:ship only; a /autopilot:seed-bugs run is recorded (SEED)"}'; exit 1; }
    config_ref=tree; shift
fi
base=${1:-$(base_ref)}
since=${2:-}
mb=$(git merge-base "$base" HEAD 2>/dev/null) || { jq -n --arg b "$base" '{error:("no merge base with " + $b)}'; exit 1; }
files=$(git diff --no-renames --name-only "$mb"...HEAD)
json_list() { printf '%s\n' "$1" | sed '/^$/d' | jq -R . | jq -s .; }
# One diff of the delta, for both "delta" and "deltaOutsideTests", and one way to handle its failure (review round 2 of
# backlog #0-415: the same range was diffed twice, and the first, without a check, read a failure as no change). Raw,
# so each line holds the new mode beside the status and the path: `:<old mode> <new mode> <old> <new> <status>\t<path>`.
delta='[]' raw=''
if [ -n "$since" ]; then
    raw=$(git diff --no-renames --raw "$since"..HEAD) \
        || { jq -n --arg s "$since" '{error:("cannot diff since " + $s)}'; exit 1; }
    delta=$(json_list "$(awk -F'\t' '{ print $2 }' <<<"$raw")")
fi

# The product's configuration and profile, from the base (fail closed).
ref=$base; [ "$config_ref" = tree ] && ref=""
why=$(profile_load "$ref" 2>&1 >/dev/null) || { jq -n --arg b "${ref:-the working tree}" --arg w "$(tr '\n' ';' <<<"$why")" '{error:("no usable configuration or profile on " + $b + ": " + $w)}'; exit 1; }
profile_load "$ref" 2>/dev/null
# The dimensions a profile may name are those its profile.json declares (the contract, .ai/context/migration/plugin.md).
declared=$(jq -c '.dimensions // []' "$PROFILE_DIR/profile.json" 2>/dev/null) || declared='[]'
# The delta's files that are not a new test (backlog #0-415): the workflow's claim-settling round may only add tests,
# and this says which of its files are not. A file the delta changes or deletes counts, wherever it is (review round 1:
# an edit of an existing test can weaken the tests the panel relied on, and --no-renames shows a move as a deletion
# and an addition), and so does one it adds outside `testPaths`. From the plugin's own profile, read beside these
# scripts like the rest (a branch that changes it touches a protected path, so this answer says needsHuman and the
# workflow stops before it counts); a profile with no `testPaths` (its schema requires one), or one grep cannot read,
# counts every file of the delta as outside (fail closed: a wrong "only tests" is the error that costs). Null without
# a previous commit, so that no caller reads a missing delta as one of tests only (review round 1, arc-b2c4).
outside_tests=null
if [ -n "$since" ]; then
    test_re=$(jq -r '.testPaths // empty' "$PROFILE_DIR/profile.json" 2>/dev/null) || test_re=""
    # Only a regular file the delta adds can be a new test (review round 1 of part b1, security): a symlink makes the
    # build compile what it points to, a gitlink (a nested repository) files no diff shows; any mode but 100644 or
    # 100755, and any status but A, counts as outside, wherever the file is: one comparison, not a list of bans.
    # shellcheck disable=SC2016 # an awk condition: its $1 is awk's first field, not the shell's
    new_file='$1 ~ /^:[0-7]+ 100(644|755) [0-9a-f]+ [0-9a-f]+ A$/'
    added=$(awk -F'\t' "$new_file { print \$2 }" <<<"$raw")
    outside=$(awk -F'\t' "!($new_file) { print \$2 }" <<<"$raw")
    if [ -n "$added" ]; then
        new_outside=$added
        if [ -n "$test_re" ]; then
            # grep -v: 0 some lines left, 1 none (every file is a test), 2 a pattern it cannot read (all count as outside).
            new_outside=$(grep -Ev -- "$test_re" <<<"$added" 2>/dev/null); rc=$?
            [ "$rc" -le 1 ] || new_outside=$added
        fi
        outside=$(printf '%s\n%s\n' "$outside" "$new_outside")
    fi
    outside_tests=$(json_list "$outside")
fi

match() { printf '%s\n' "$files" | grep -E "$1" || true; }

# The protected paths come from their one definition, as it is on the base (.ai/rules/protected-paths.md).
{ protected_re=$(protected_paths protected "$base" | paths_regex anchored) \
    && build_re=$(protected_paths build-config "$base" | paths_regex anchored); } \
    || { jq -n --arg b "$base" '{error:("cannot read the lists of .ai/rules/protected-paths.md on " + $b)}'; exit 1; }
protected=$(match "$protected_re")
build_config=$(match "$build_re")
# CLAUDE.md: only its agent-editable blocks are the implementer's (CLAUDE.md, "Commands").
claude_md=false
if grep -qx 'CLAUDE.md' <<<"$files"; then
    strip() { awk '/<!-- agent-editable:start/{skip=1} !skip{print} /<!-- agent-editable:end/{skip=0}'; }
    markers() { grep -n 'agent-editable:' | sed 's/^[0-9]*://'; }
    if [ "$(git show "$mb:CLAUDE.md" 2>/dev/null | strip)" != "$(git show HEAD:CLAUDE.md | strip)" ] \
       || [ "$(git show "$mb:CLAUDE.md" 2>/dev/null | markers)" != "$(git show HEAD:CLAUDE.md | markers)" ]; then claude_md=true; fi
fi
profile=$(printf '%s\n' "$files" | profile_run paths diff "$base" "$mb")
printf '%s' "$profile" | jq -e '(.modules|type == "array") and (.allModules|type == "boolean") and (.dimensions|type == "array")
        and (.ruleFiles|type == "array") and (.docs|type == "array") and (.humanReasons|type == "array") and (.details|type == "object")' \
    >/dev/null 2>&1 || { jq -n --arg p "$(printf '%s' "$profile" | head -c 300)" '{error:("the profile'"'"'s paths script gave no answer of its own: " + $p)}'; exit 1; }
undeclared=$(jq -r --argjson d "$declared" '.dimensions - $d | join(", ")' <<<"$profile")
[ -z "$undeclared" ] || { jq -n --arg u "$undeclared" '{error:("the profile'"'"'s paths script names dimensions its profile.json does not declare: " + $u)}'; exit 1; }
docs=$(match '\.md$')
# Areas: the configuration's modules by their directory (backlog #0-345: a list of its own here before); the rest by path. Process files (.ai/ except context/, the
# backlog) are not part of an item's reach.
areas=$(printf '%s\n' "$files" | sed '/^$/d' | awk -F/ -v modules=" $(config_get '.modules | join(" ")') " '
    index(modules, " " $1 " ") { print $1; next }
    $1 == "docs" { print "docs"; next }
    $1 == "k8s" { print "k8s"; next }
    $1 == "docker" { print "docker"; next }
    $1 == ".github" || $1 == "scripts" || $1 == "plugins" { print "ci"; next }
    $0 ~ /^\.ai\/context\// || $1 == "architecture-tests" { print "root"; next }
    $1 == ".ai" || $0 ~ /^BACKLOG(-DONE)?\.md$/ { next }
    NF == 1 { print "root"; next }
    { print "root" }' | sort -u)
# Rule files: the core three, the profile's, and docs for Markdown the product documents itself with (not a task's
# record or the backlog). Triggers are deliberately broad: a false trigger costs one self-check by the implementer, a
# missed one costs a review round.
rule_files="general"$'\n'"architecture"$'\n'"security"$'\n'"$(printf '%s' "$profile" | jq -r '.ruleFiles[]')"
# `[ -n "$(… | grep)" ]`, not the `grep -q` shellcheck suggests: under pipefail an early match would SIGPIPE (#0-149).
# shellcheck disable=SC2143
[ -n "$(match '\.md$' | grep -vE '^(\.ai/(work|decisions)/|BACKLOG(-DONE)?\.md$)')" ] && rule_files="$rule_files"$'\n'"docs"
rule_files=$(printf '%s\n' "$rule_files" | sed '/^$/d' | awk '!seen[$0]++')

ready_flag=$(git diff "$mb"...HEAD -- BACKLOG.md | grep -E '^\+' | grep -vE '^\+\+\+' | grep -E '\*\*Autopilot:\*\*[[:space:]]*ready([^a-z-]|$)' | head -1 || true)

jq -n --argjson files "$(json_list "$files")" --argjson protected "$(json_list "$protected")" \
      --argjson docs "$(json_list "$docs")" --arg readyFlag "$ready_flag" \
      --argjson buildConfig "$(json_list "$build_config")" --argjson claudeMd "$claude_md" \
      --argjson delta "$delta" --argjson outsideTests "$outside_tests" --arg base "$base" --arg mb "$mb" --arg head "$(git rev-parse HEAD)" \
      --argjson areas "$(json_list "$areas")" --argjson ruleFiles "$(json_list "$rule_files")" --argjson p "$profile" '
{ base:$base, mergeBase:$mb, head:$head, files:$files, delta:$delta, deltaOutsideTests:$outsideTests, modules:$p.modules,
  areas:$areas, ruleFiles:$ruleFiles,
  protectedTouched:$protected,
  allModules:$p.allModules,
  dimensions:$p.dimensions, humanReasons:$p.humanReasons, details:$p.details,
  docsTouched:((($docs|length) + ($p.docs|length)) > 0), readyFlagAdded:(($readyFlag|length)>0),
  buildConfigChanged:$buildConfig, claudeMdOutsideBlocks:$claudeMd,
  needsHuman:( ($protected|length)>0 or ($readyFlag|length)>0 or ($buildConfig|length)>0 or $claudeMd
               or ($p.humanReasons|length)>0 ) }'
