#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/bin/autopilot-vendor (backlog #0-349 step 5b): it copies the pinned commit's
# plugins/autopilot/ into a product, file modes kept and files the source dropped gone, and nothing else (the product's
# marketplace stays its own); --check passes on that copy committed and fails on one changed byte, an added file, a
# removed one, a copy left uncommitted and a moved pin; a missing pin, a malformed source or commit, a commit the
# source does not have and a commit without plugins/autopilot/ fail; an unknown argument fails; --check runs from a
# copy of the script on stdin; an archive that is not the pinned tree fails, the old copy kept. Local file://
# repositories only: no network.
# Run: plugins/autopilot/tests/test-autopilot-vendor.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
VENDOR="$SRC/plugins/autopilot/bin/autopilot-vendor"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok() { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# The source: a repository with plugins/autopilot/ (an executable, a file) and a commit without it.
source=$WORK/source
mkdir -p "$source/plugins/autopilot/bin" "$source/plugins/.claude-plugin"
printf '#!/bin/sh\necho hi\n' > "$source/plugins/autopilot/bin/tool" && chmod +x "$source/plugins/autopilot/bin/tool"
echo 'v1' > "$source/plugins/autopilot/README.md"
echo 'old' > "$source/plugins/autopilot/dropped.txt"
echo '{"name": "source-marketplace"}' > "$source/plugins/.claude-plugin/marketplace.json"
g -C "$source" init -q && g -C "$source" config uploadpack.allowAnySHA1InWant true
g -C "$source" add -A && g -C "$source" commit -q -m one
c1=$(git -C "$source" rev-parse HEAD)
g -C "$source" rm -q plugins/autopilot/dropped.txt && echo 'v2' > "$source/plugins/autopilot/README.md"
g -C "$source" commit -q -am two
c2=$(git -C "$source" rev-parse HEAD)
bare=$WORK/bare && mkdir -p "$bare/x" && g -C "$bare" init -q && echo x > "$bare/x/y" && g -C "$bare" add -A && g -C "$bare" commit -q -m none
c_none=$(git -C "$bare" rev-parse HEAD)

# A product: its own marketplace, a pin, an old copy holding a file the source dropped.
fresh() {
    product=$WORK/product
    rm -rf "$product" && mkdir -p "$product/.factory" "$product/plugins/.claude-plugin" "$product/plugins/autopilot"
    echo '{"name": "product-marketplace"}' > "$product/plugins/.claude-plugin/marketplace.json"
    echo 'stale' > "$product/plugins/autopilot/stale.txt"
    printf '# the pin\nPLUGIN_SOURCE=file://%s\nPLUGIN_COMMIT=%s\n' "$source" "${1:-$c2}" > "$product/.factory/plugin.pin"
    g -C "$product" init -q && g -C "$product" add -A && g -C "$product" commit -q -m base
}
run() { (cd "$product" && "$VENDOR" "$@" 2>&1); }
commit_all() { g -C "$product" add -A && g -C "$product" commit -q -m vendor; }

echo "what it writes"
fresh; run >/dev/null; commit_all
if [ "$(cat "$product/plugins/autopilot/README.md")" = v2 ]; then ok "the pinned commit's files are written"; else fail "the pinned commit's files are not written"; fi
if [ -x "$product/plugins/autopilot/bin/tool" ]; then ok "a file mode is kept (an executable stays one)"; else fail "the executable lost its mode"; fi
if [ ! -e "$product/plugins/autopilot/dropped.txt" ] && [ ! -e "$product/plugins/autopilot/stale.txt" ]; then ok "files the source does not hold are gone"; else fail "a file the source does not hold stayed"; fi
if grep -q product-marketplace "$product/plugins/.claude-plugin/marketplace.json"; then ok "the product's own marketplace is left as it is"; else fail "the product's marketplace was overwritten"; fi
if run --check >/dev/null; then ok "--check passes on the copy committed"; else fail "--check failed on the copy committed: $(run --check)"; fi

echo "--check fails a copy that is not the pinned commit's"
for case in "one changed byte|echo v3 > plugins/autopilot/README.md" \
            "an added file|echo x > plugins/autopilot/extra.txt" \
            "a removed file|rm plugins/autopilot/README.md" \
            "a changed file mode|chmod -x plugins/autopilot/bin/tool"; do
    name=${case%%|*}; cmd=${case#*|}
    fresh; run >/dev/null; commit_all; (cd "$product" && eval "$cmd"); commit_all
    if o=$(run --check); then fail "$name: passed"
    elif grep -q "is not file://" <<<"$o"; then ok "$name: fails, naming the pin"
    else fail "$name: unexpected message: $o"; fi
done
fresh; run >/dev/null
if run --check >/dev/null; then fail "a copy left uncommitted passed (the check reads HEAD)"; else ok "a copy left uncommitted fails (the check reads HEAD, as CI does)"; fi
fresh; run >/dev/null; commit_all; sed -i.bak "s/^PLUGIN_COMMIT=.*/PLUGIN_COMMIT=$c1/" "$product/.factory/plugin.pin"
if run --check >/dev/null; then fail "a moved pin passed"; else ok "a pin moved to another commit fails until the copy follows"; fi

echo "bad pins fail, writing nothing"
for case in "no pin|rm .factory/plugin.pin|no .factory/plugin.pin" \
            "a source that is not https or file|sed -i.bak 's#^PLUGIN_SOURCE=.*#PLUGIN_SOURCE=--upload-pack=x#' .factory/plugin.pin|must be an https://" \
            "a short commit|sed -i.bak 's#^PLUGIN_COMMIT=.*#PLUGIN_COMMIT=abc123#' .factory/plugin.pin|must be a full commit id" \
            "a commit the source does not have|sed -i.bak 's#^PLUGIN_COMMIT=.*#PLUGIN_COMMIT=0000000000000000000000000000000000000001#' .factory/plugin.pin|cannot fetch" \
            "a commit without plugins/autopilot|sed -i.bak \"s#^PLUGIN_SOURCE=.*#PLUGIN_SOURCE=file://$bare#; s#^PLUGIN_COMMIT=.*#PLUGIN_COMMIT=$c_none#\" .factory/plugin.pin|has no plugins/autopilot/"; do
    IFS='|' read -r name cmd msg <<<"$case"
    fresh; (cd "$product" && eval "$cmd")
    if o=$(run); then fail "$name: passed"
    elif ! grep -q -- "$msg" <<<"$o"; then fail "$name: unexpected message: $o"
    elif [ -e "$product/plugins/autopilot/stale.txt" ]; then ok "$name: fails, naming it, writes nothing"
    else fail "$name: changed the copy"; fi
done

echo "the rest"
fresh
if o=$(run --bogus); then fail "an unknown argument passed"; elif grep -q usage <<<"$o"; then ok "an unknown argument fails with the usage"; else fail "unexpected message: $o"; fi
fresh; run >/dev/null; commit_all
if (cd "$product" && bash -s -- --check < "$VENDOR" >/dev/null 2>&1); then ok "--check run from another copy of the script, on stdin (as a product's CI runs its base branch's), passes"
else fail "--check on stdin failed"; fi
# A source whose .gitattributes makes git archive leave a file out: the written tree would not be the pinned one.
echo 'skipped.txt export-ignore' > "$source/plugins/autopilot/.gitattributes" && echo s > "$source/plugins/autopilot/skipped.txt"
g -C "$source" add -A && g -C "$source" commit -q -m three
c3=$(git -C "$source" rev-parse HEAD)
fresh "$c3"
if o=$(run); then fail "an export-ignore in the source passed"
elif grep -q "nothing changed" <<<"$o" && [ -e "$product/plugins/autopilot/stale.txt" ]; then ok "an archive that is not the pinned tree (export-ignore) fails, the old copy left in place"
else fail "export-ignore: unexpected: $o"; fi

if [ "$failures" -gt 0 ]; then echo "$failures autopilot-vendor case(s) failed."; exit 1; fi
echo "All autopilot-vendor cases passed."
