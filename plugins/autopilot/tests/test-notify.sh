#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/notify.sh (backlog #0-283): no topic sends nothing; a topic without FACTORY_NTFY_SERVER
# sends nothing either and says why (no default server since #0-283: the devcontainer's firewall opens only the server
# the image was built with); with both, one POST to <server>/<topic>; a failed curl is reported. Every answer is the
# JSON the autopilot's workflow reads (NOTIFIED: `sent` a boolean, `reason` a string). curl is a stub on PATH that
# records its arguments, so nothing is sent.
# Backlog #0-328: a priority and a tag per event; a pull request of this repository (its origin) as the Click header and
# any other URL dropped, another repository's included, the message still sent; the message holds the event, the detail, the stage and the repository's name only,
# and the call with two arguments works as before.
# Backlog #0-336: the topic is read from a file, never from the environment; a file that is missing, empty or holds no
# topic sends nothing, and the answer names the file and never its text.
# Run: plugins/autopilot/tests/test-notify.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

mkdir -p "$WORK/bin"
# curl: appends its arguments, one per line, to $WORK/calls, then exits $CURL_EXIT (0 when unset).
cat > "$WORK/bin/curl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$WORK/calls"
exit "\${CURL_EXIT:-0}"
STUB
chmod +x "$WORK/bin/curl"

# The script under test is a copy whose one constant, the topic's file, names a file of this test: the script takes the
# path from nobody, so the test must not either (backlog #0-336).
TOPIC_LINE='TOPIC_FILE=/run/factory-token/ntfy-topic'
NOTIFY=$WORK/notify.sh TOPIC=$WORK/ntfy-topic
if [ "$(grep -cxF "$TOPIC_LINE" "$SRC/plugins/autopilot/scripts/notify.sh")" != 1 ]; then
    echo "::error::notify.sh has no single line '$TOPIC_LINE': this test would read the real file"; exit 1
fi
sed "s#^TOPIC_FILE=.*#TOPIC_FILE=$TOPIC#" "$SRC/plugins/autopilot/scripts/notify.sh" > "$NOTIFY"
chmod +x "$NOTIFY"

# run <name> <jq expression true of the answer> [VAR=value ...] — runs notify.sh blocked 0-1 with only those variables.
run() {
    local name=$1 want=$2 out; shift 2
    rm -f "$WORK/calls"
    out=$(env -u FACTORY_NTFY_TOPIC -u FACTORY_NTFY_SERVER "$@" PATH="$WORK/bin:$PATH" "$NOTIFY" blocked 0-1)
    if printf '%s' "$out" | jq -e "(.sent | type) == \"boolean\" and ((.reason // \"\") | type) == \"string\" and ($want)" >/dev/null 2>&1
    then ok "$name"; else fail "$name: '$want' is false for: $out"; fi
}
no_call() { if [ ! -e "$WORK/calls" ]; then ok "... and curl was not called"; else fail "curl was called: $(tr '\n' ' ' < "$WORK/calls")"; fi; }

echo "notify.sh"
SERVER=FACTORY_NTFY_SERVER=https://ntfy.example.test
# refused <name> [VAR=value ...]: nothing sent, the answer names the topic's file and holds none of its text.
refused() { run "$1" ".sent == false and (.reason | contains(\"$TOPIC\")) and (.reason | contains(\"s3cret\") | not)" "${@:2}"; no_call; }
refused "no file sends nothing, and the answer names it" "$SERVER"
refused "the old variable is not read" "$SERVER" FACTORY_NTFY_TOPIC=s3cret
: > "$TOPIC"
refused "an empty file is no topic" "$SERVER"
mkdir "$WORK/dir" && rm "$TOPIC" && ln -s "$WORK/dir" "$TOPIC"
refused "a directory is no topic" "$SERVER"
rm "$TOPIC"
for bad in 's3cret/x' 's3cret x' $'s3cret\r\n' $'s3cret\nx' 's3cret?a=b' "s3cret$(printf '%060d' 0)"; do
    printf '%s' "$bad" > "$TOPIC"
    refused "a file with no topic in it is refused, its text not shown: $(printf '%q' "$bad")" "$SERVER"
done
printf 't0p1c\n' > "$TOPIC"
run "a topic without a server sends nothing and says what to set" \
    '.sent == false and (.reason | startswith("FACTORY_NTFY_SERVER not set"))'
no_call
run "an empty server is no server" '.sent == false and (.reason | startswith("FACTORY_NTFY_SERVER not set"))' \
    FACTORY_NTFY_SERVER=
no_call
run "a topic and a server send" '.sent == true' "$SERVER"
if [ -e "$WORK/calls" ] && grep -qx 'https://ntfy.example.test/t0p1c' "$WORK/calls" && grep -qx 'Title: Autopilot: blocked' "$WORK/calls"; then
    ok "... one POST to <server>/<topic>, titled by the event"
else fail "curl's arguments: $(tr '\n' ' ' < "$WORK/calls" 2>/dev/null)"; fi
run "a failed curl is reported" '.sent == false and .reason == "curl failed"' \
    "$SERVER" CURL_EXIT=7

# A repository of its own for the link's tests: notify.sh keeps a link only to a pull request of the repository its
# origin names (review round 1 of #0-328), so the tests set that origin themselves.
REPO=$WORK/repo
git init -q "$REPO"
origin() { git -C "$REPO" remote remove origin 2>/dev/null; [ -z "${1:-}" ] || git -C "$REPO" remote add origin "$1"; }
origin https://github.com/profitbuild/demo-product.git
# send <args...>: runs notify.sh in that repository, with a topic and a server and those arguments; curl's arguments
# land in $WORK/calls.
send() {
    rm -f "$WORK/calls"
    (cd "$REPO" && env "$SERVER" PATH="$WORK/bin:$PATH" "$NOTIFY" "$@" >/dev/null)
}
# has <name> <exact line of curl's arguments> / lacks <name> <regex>
has()   { if grep -qxF -- "$2" "$WORK/calls" 2>/dev/null; then ok "$1"; else fail "$1: no '$2' in: $(tr '\n' ' ' < "$WORK/calls" 2>/dev/null)"; fi; }
lacks() { if ! grep -qE -- "$2" "$WORK/calls" 2>/dev/null; then ok "$1"; else fail "$1: '$2' found in: $(tr '\n' ' ' < "$WORK/calls")"; fi; }

echo "notify.sh: priorities and tags (backlog #0-328)"
# expect_priority <event> <priority> <tag>
expect_priority() {
    send "$1" 0-1
    has "$1 has priority $2" "Priority: $2"
    has "$1 has tag $3" "Tags: $3"
}
expect_priority needs-human        5 raising_hand
expect_priority blocked            4 no_entry
expect_priority pr-ready           4 white_check_mark
expect_priority ship-error         4 warning
expect_priority stopped            3 stop_sign
expect_priority audit-report       3 stop_sign
expect_priority pr-auto-merge      2 information_source
expect_priority merged             2 information_source   # backlog #0-326
expect_priority follow-up-proposed 2 information_source

echo "notify.sh: the link (backlog #0-328)"
send pr-ready 713 - https://github.com/profitbuild/demo-product/pull/713
has "a pull request's URL becomes the Click header" "Click: https://github.com/profitbuild/demo-product/pull/713"
for bad in https://evil.example/profitbuild/demo-product/pull/713 http://github.com/o/r/pull/1 \
           https://github.com/o/r/issues/1 'https://github.com/o/r/pull/1;x' https://github.com/o/r/pull/; do
    send pr-ready 713 - "$bad"
    lacks "a URL that is no pull request of github.com is dropped: $bad" '^Click:'
    has "... and the message is still sent" "https://ntfy.example.test/t0p1c"
done
send pr-ready 1 - https://github.com/attacker/demo-product/pull/1
lacks "a pull request of another repository is dropped" '^Click:'
has "... and the message is still sent" "https://ntfy.example.test/t0p1c"
origin git@github.com:profitbuild/demo-product.git
send pr-ready 713 - https://github.com/profitbuild/demo-product/pull/713
has "an origin in scp-like form names the same repository" "Click: https://github.com/profitbuild/demo-product/pull/713"
origin ssh://git@github.com/profitbuild/demo-product
send pr-ready 713 - https://github.com/profitbuild/demo-product/pull/713
has "an origin in ssh:// form, with no .git, too" "Click: https://github.com/profitbuild/demo-product/pull/713"
origin https://gitlab.example/profitbuild/demo-product.git
send pr-ready 713 - https://github.com/profitbuild/demo-product/pull/713
lacks "an origin off github.com keeps no link" '^Click:'
origin
send pr-ready 713 - https://github.com/profitbuild/demo-product/pull/713
lacks "no origin keeps no link" '^Click:'
has "... and the message is still sent" "https://ntfy.example.test/t0p1c"
origin https://github.com/profitbuild/demo-product.git

echo "notify.sh: the message (backlog #0-328)"
send needs-human 0-25 review https://github.com/o/r/pull/9
has "event, detail and stage in the message" "needs-human 0-25 (review) - repo"
send stopped nothing-to-do
has "no stage, no link: the message without them" "stopped nothing-to-do - repo"
lacks "... and no Click header" '^Click:'
send blocked 0-1
has "two arguments, as before #0-328" "blocked 0-1 - repo"
send blocked 0-1 - -
has "a '-' stage and link are none" "blocked 0-1 - repo"

if [ "$failures" -ne 0 ]; then echo "$failures notify.sh test(s) failed."; exit 1; fi
echo "All notify.sh tests passed."
