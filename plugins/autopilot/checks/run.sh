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
for tool in git jq python3 ruby; do
    command -v "$tool" >/dev/null || { echo "::error::the plugin's checks need $tool"; exit 1; }
done
failed=() ran=0
for file in "$here"/test-*.sh; do
    [ -f "$file" ] || { echo "::error::no test file $file"; exit 1; }
    name=$(basename "$file") start=$SECONDS
    echo "=== $name"
    "$file" </dev/null
    rc=$?
    ran=$((ran+1))
    echo "=== $name: exit $rc, $((SECONDS - start)) s"
    [ "$rc" -eq 0 ] || failed+=("$name (exit $rc)")
done
if [ "${#failed[@]}" -gt 0 ]; then
    printf '::error::failed: %s\n' "${failed[@]}"
    echo "${#failed[@]} of $ran test file(s) of the plugin's checks failed."
    exit 1
fi
echo "All $ran test files of the plugin's checks passed."
