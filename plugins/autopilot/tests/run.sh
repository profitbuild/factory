#!/usr/bin/env bash
# ============================================================
# Every test of the plugin, one after another (incident-platform backlog #0-393): hooks/test-hooks.sh, and each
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
for tool in git jq python3 node; do
    command -v "$tool" >/dev/null || { echo "::error::the plugin's tests need $tool"; exit 1; }
done
failed=() ran=0
for file in "$here/../hooks/test-hooks.sh" "$here"/test-*.sh "$here"/test-*.mjs; do
    [ -f "$file" ] || { echo "::error::no test file $file"; exit 1; }
    name=$(basename "$file") start=$SECONDS
    echo "=== $name"
    case "$name" in
        *.mjs) node "$file" ;;
        *) "$file" ;;
    esac </dev/null
    rc=$?
    ran=$((ran+1))
    echo "=== $name: exit $rc, $((SECONDS - start)) s"
    [ "$rc" -eq 0 ] || failed+=("$name (exit $rc)")
done
if [ "${#failed[@]}" -gt 0 ]; then
    printf '::error::failed: %s\n' "${failed[@]}"
    echo "${#failed[@]} of $ran test file(s) of the plugin failed."
    exit 1
fi
echo "All $ran test files of the plugin passed."
