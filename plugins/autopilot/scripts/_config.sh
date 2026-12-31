#!/usr/bin/env bash
# ============================================================
# The product's configuration for the autopilot, .factory/autopilot.json (ADR-0070 decision 3, backlog #0-344).
# Sourced, not run.
#
#   config_load [<ref>]   reads the file from <ref> (git show; a run's base commit) or, with no ref, from the
#                         working tree (/autopilot:plan-backlog's check-queue.sh, the owner's own checks); validates it; sets
#                         AUTOPILOT_CONFIG (the JSON), BRANCH_PREFIX_OF and KNOWN_MODULES for _backlog.sh's callers.
#                         Returns 1 with the reasons on stderr, one per line, when the file is missing or invalid:
#                         every caller stops then (fail closed), as a run without its product's rules must not start.
#   config_get <jq filter> the value from AUTOPILOT_CONFIG, raw (jq -r)
#   profile_load [<ref>]  config_load, then PROFILE_DIR: the directory of the configured profile's scripts
#                         (plugins/autopilot/profiles/<profile>/, backlog #0-345), read beside plugins/autopilot/scripts (the
#                         trusted copy in the dispatcher's task container); exports AUTOPILOT_CONFIG for its scripts.
#                         Returns 1 with the reason on stderr when there is no such profile.
#   profile_run <script> [args...]  runs the profile's script (bash, from the repository's root) with the configuration
#
# Why: the scripts held this product's modules, branch prefixes, labels, CI workflow and base branch in their code, so
# a second product meant editing them. A run reads the file from its base commit, never from a branch an agent wrote
# (.factory/ is an Owner-only path besides), as _protected.sh reads the protected paths. Two reads of the working tree
# remain, both not a run's decision: config_load with no ref (check-queue.sh on /autopilot:plan-backlog's proposal, the owner's
# checks), and preflight.sh's read of the base branch's name, validated, to know what to fetch (review round 1).
# CONFIG_REQUIRED is the schema's `required` (plugins/autopilot/schemas/autopilot.schema.json):
# .github/scripts/check-autopilot-config.sh fails when the two differ, so the validator and the schema cannot drift.
# ============================================================

CONFIG_FILE=.factory/autopilot.json
# A branch name the scripts pass to git: no leading `-` (git would read an option) or `/`, no `..` (review round 1 of
# #0-344). The schema's baseBranch pattern is the same; preflight.sh checks the working tree's value with it before git.
BRANCH_RE='^[A-Za-z0-9._][A-Za-z0-9._/-]*$'
# shellcheck disable=SC2034 # read by check-autopilot-config.sh, which sources this file
CONFIG_REQUIRED='["version","profile","baseBranch","modules","sharedModules","areas","branchPrefixes","labels","ciWorkflow","queue","protectedPaths","gate","verifierDomains","secretScan"]'

# The validation: a list of reasons, empty when the file holds. Every field of the schema is checked for its shape,
# and no field beyond the schema's is allowed.
# shellcheck disable=SC2016 # a jq program: its $required and $re are jq's variables, not the shell's
CONFIG_CHECK_JQ='
  # No value holds a control character (backlog #0-427). A line break: `$` in jq also matches before a final one, so
  # "main\n" passed as a branch name, which the schema and the workflow refuse. A NUL: bash drops it from what it reads, so
  # a label "\u0000human:agree" passed the ban below and was human:agree to every script and hook. Not `contains`: in jq
  # 1.6 it stops at a NUL and misses what comes after it.
  def str($re): type == "string" and (test("[[:cntrl:]]") | not) and test($re);
  def strs($re): type == "array" and all(.[]; str($re));
  if type != "object" then ["the file is not a JSON object"] else
  ($required - keys | map("missing field " + .))
  + (keys - $required | map("unknown field " + .))
  + (if has("version") and .version != 1 then ["version is not 1"] else [] end)
  + (if has("profile") and (.profile | str("^[a-z][a-z0-9-]*$") | not) then ["profile is not a profile name"] else [] end)
  + (if has("baseBranch") and ((.baseBranch | str($branchRe)) and (.baseBranch | test("\\.\\.") | not) | not) then ["baseBranch is not a branch name (letters, digits, . _ / -; not starting with - or /; no ..)"] else [] end)
  + (if has("modules") and ((.modules | strs("^[a-z0-9][a-z0-9-]*$") and length > 0 and (unique | length) == length) | not)
     then ["modules is not a non-empty list of distinct module names"] else [] end)
  + (if has("sharedModules") and ((.sharedModules | type == "array" and all(.[]; type == "string") and (unique | length) == length)
        and ((.modules | type) == "array") and (.sharedModules - .modules | length) == 0 | not)
     then ["sharedModules is not a list of distinct names of modules"] else [] end)
  + (if has("areas") and ((.areas | strs("^[a-z][a-z0-9-]*$") and (unique | length) == length) | not)
     then ["areas is not a list of distinct area names"] else [] end)
  + (if has("modules") and has("areas") and ((.modules | type) == "array") and ((.areas | type) == "array")
        and ((.modules - (.modules - .areas)) | length) > 0 then ["a name is both a module and an area"] else [] end)
  + (if has("branchPrefixes") and ((.branchPrefixes | type == "object" and length > 0
        and all(keys[]; str("^[a-z][a-z0-9-]*$")) and all(.[]; str("^[a-z]+$"))) | not)
     then ["branchPrefixes is not a map of a lower-case type to a lower-case prefix"] else [] end)
  + (if has("labels") and ((.labels | type == "object" and (keys | sort) == (["autopilot","blocked","needsDecision","riskHigh","shadow","stop"])
        and all(.[]; str("^[^\\s].*$"))) | not)
     then ["labels does not name exactly autopilot, shadow, blocked, riskHigh, needsDecision, stop"] else [] end)
  # A name of the kind the owner labels with, or one gh would split (backlog #0-372 AC10): a `human:` name would let the
  # shipper set the word of the owner to the audits past the allow-list of the hook, and a comma makes one name two.
  + (if has("labels") and (.labels | type == "object") and ([.labels[] | strings | select(test("^human:"; "i") or test(","))] | length > 0)
     then ["labels names one that starts with human: or holds a comma"] else [] end)
  + (if has("ciWorkflow") and (.ciWorkflow | str("^[A-Za-z0-9._-]+\\.ya?ml$") | not) then ["ciWorkflow is not a workflow file name"] else [] end)
  + (if has("queue") and ((.queue | type == "object" and (keys | sort) == ["files","kind"] and .kind == "backlog-md"
        and (.files | strs(".") and length > 0)) | not)
     then ["queue is not {kind: backlog-md, files: [...]}"] else [] end)
  + (if has("protectedPaths") and ((.protectedPaths | type == "object" and keys == ["file"] and .file == ".ai/rules/protected-paths.md") | not)
     then ["protectedPaths is not {file: .ai/rules/protected-paths.md}"] else [] end)
  + (if has("gate") and ((.gate | type == "object" and keys == ["contract"] and .contract == "gate.schema.json") | not)
     then ["gate is not {contract: gate.schema.json}"] else [] end)
  # A host and the start of a path, never a whole host (FAC-S02, backlog #0-358): the first part of the path holds a letter
  # or a digit, so `github.com/`, `github.com//x` and `github.com/./` are refused, in the characters the WebFetch hook lets
  # through. An entry with `..` or `//` further on is accepted and matches nothing, as the hook refuses such a URL.
  # Who else can write under the prefix is not readable from it: that stays the review of the entry.
  + (if has("verifierDomains") and ((.verifierDomains | strs("^[a-z0-9][a-z0-9.-]*\\.[a-z]+/[A-Za-z0-9._~+-]*[A-Za-z0-9][A-Za-z0-9._~/+-]*$") and (unique | length) == length) | not)
     then ["verifierDomains is not a list of distinct host/path prefixes (each a host and the start of a path, never a whole host)"] else [] end)
  + (if has("secretScan") and ((.secretScan | type == "object" and keys == ["command"]
        and (.command | str("^[A-Za-z0-9._][A-Za-z0-9._/-]*$")) and (.command | test("\\.\\.") | not)) | not)
     then ["secretScan is not {command: <a path in the repository>}"] else [] end)
  end'

config_load() {
    local ref=${1:-} raw reasons
    if [ -n "$ref" ]; then
        raw=$(git show "$ref:$CONFIG_FILE" 2>/dev/null) || { echo "$CONFIG_FILE is missing on $ref" >&2; return 1; }
    else
        raw=$(cat "$CONFIG_FILE" 2>/dev/null) || { echo "$CONFIG_FILE is missing" >&2; return 1; }
    fi
    # One JSON object, nothing else (review round 1: an empty file gave jq no input, so no reason, and passed; a file of
    # two objects passed both). -s reads the whole file as one array.
    reasons=$(printf '%s' "$raw" | jq -rs --argjson required "$CONFIG_REQUIRED" --arg branchRe "$BRANCH_RE" \
        "if length != 1 then [\"the file must hold exactly one JSON object, it holds \" + (length | tostring)] else .[0] | $CONFIG_CHECK_JQ end | .[]" 2>/dev/null) \
        || { echo "$CONFIG_FILE is not valid JSON" >&2; return 1; }
    if [ -n "$reasons" ]; then printf '%s: %s\n' "$CONFIG_FILE" "$reasons" | sed "2,\$s|^|$CONFIG_FILE: |" >&2; return 1; fi
    AUTOPILOT_CONFIG=$(printf '%s' "$raw" | jq -c .)
    [ -n "$AUTOPILOT_CONFIG" ] || { echo "$CONFIG_FILE: empty" >&2; return 1; }
    # shellcheck disable=SC2034 # read by _backlog.sh's functions and their callers
    BRANCH_PREFIX_OF=$(jq -c '.branchPrefixes' <<<"$AUTOPILOT_CONFIG")
    # shellcheck disable=SC2034 # read by check-queue.sh
    KNOWN_MODULES=$(jq -c '.modules + .areas' <<<"$AUTOPILOT_CONFIG")
    return 0
}

config_get() { jq -r "$1" <<<"${AUTOPILOT_CONFIG:?config_load first}"; }

# The plugin is the directory above its scripts (FACTORY_SCRIPTS_DIR, _common.sh; backlog #0-346 moved them into it),
# never a path relative to the clone, so that in the dispatcher's task container it is the base's copy (adapter.json's
# trustedPaths name it).
profile_load() {
    config_load "${1:-}" || return 1
    local name plugin
    name=$(config_get .profile)
    plugin=$(cd -P "${FACTORY_SCRIPTS_DIR:?_common.sh first}/.." 2>/dev/null && pwd) \
        || { echo "cannot resolve the plugin's directory above its scripts" >&2; return 1; }
    PROFILE_DIR="$plugin/profiles/$name"
    [ -f "$PROFILE_DIR/profile.json" ] || { echo "no profile $name (plugins/autopilot/profiles/$name/profile.json)" >&2; return 1; }
    export AUTOPILOT_CONFIG
}
# profile_run <script> [args...] — the profile's script, as profile.json names it, with the configuration
profile_run() {
    local script
    script=$(jq -r --arg s "$1" '.scripts[$s] // empty' "${PROFILE_DIR:?profile_load first}/profile.json")
    [ -n "$script" ] && [ -f "$PROFILE_DIR/$script" ] || { echo "{\"error\":\"the profile has no $1 script\"}"; return 1; }
    shift
    AUTOPILOT_CONFIG=$AUTOPILOT_CONFIG bash "$PROFILE_DIR/$script" "$@"
}
