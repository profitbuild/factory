#!/usr/bin/env bash
# ============================================================
# The checks of the plugin's structure, on their cases and on the plugin itself in a made-up product (incident-platform
# backlog #0-393): each test-*.sh of this directory, found by its name, runs its check on tests/_product.sh's product as
# it is and on a changed copy per case, so a new check needs no change of a workflow. Each runs to its end, whatever
# another did; the last lines name the ones that failed. Exit 0: all passed; 1: one did not, or none was found.
#
#   plugins/autopilot/checks/run.sh
#
# Needs bash, git, jq, python3 and ruby (the pinned one: ADR-0040). Apart from tests/run.sh, which also runs on git 2.43,
# in a job without Ruby: a check here reads files, and the hooks it starts are tested there. A product runs two of the
# checks on itself, check-hook-entries.rb and check-agent-commands.rb (README, "Starting a new product").
# ============================================================
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd) || exit 1
# shellcheck source=../tests/_run.sh
. "$here/../tests/_run.sh" || exit 1
# A check runs here only through its cases, so one whose file of cases is gone, or never was, would leave CI green without
# it. A file that names the check and tests nothing is not seen: its diff is the reviewer's to read.
for check in "$here"/check-*.rb; do
    grep -qE "^[^#]*/$(basename "$check" .rb)\.rb" "$here"/test-*.sh \
        || { echo "::error::no test-*.sh of checks/ runs $(basename "$check")"; exit 1; }
done
run_files "The checks of the plugin's structure" git jq python3 ruby -- "$here"/test-*.sh
