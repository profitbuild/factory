#!/usr/bin/env bash
# ============================================================
# Every test of the plugin, at the same time (incident-platform backlog #0-393, #0-413; tests/_run.sh): hooks/test-hooks.sh, and each
# test-*.sh and test-*.mjs of this directory, found by its name, so a new test needs no change of a workflow. Each runs to
# its end, whatever another did; the last lines name the ones that failed. Exit 0: all passed; 1: one did not, or none
# was found.
#
#   plugins/autopilot/tests/run.sh
#
# Needs bash, git, jq, python3 and node. FACTORY_CHECKOUT, when set, reaches test-run-tests.sh (its header), and
# GUARDS_CHECK test-changed-paths.sh. Run by profitbuild/factory's CI; a product runs a commit that passed there.
# ============================================================
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd) || exit 1
# shellcheck source=_run.sh
. "$here/_run.sh" || exit 1
run_files "The plugin's tests" git jq python3 node -- \
    "$here/../hooks/test-hooks.sh" "$here"/test-*.sh "$here"/test-*.mjs
