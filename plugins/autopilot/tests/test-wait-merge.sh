#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/wait-merge.sh (backlog #0-326), in a temporary repository: a fake gh answers a sequence of
# PR states (one per call), a stub notify.sh records its arguments, and the waits take no time (FACTORY_WAIT_SECONDS=0).
# Run: plugins/autopilot/tests/test-wait-merge.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

SRC=$(cd "$(dirname "$0")/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

R=$WORK/repo
git init -q -b main "$R"
cd "$R" || exit 1
mkdir -p plugins/autopilot/scripts
cp "$SRC"/plugins/autopilot/scripts/wait-merge.sh plugins/autopilot/scripts/
NOTIFIED=$WORK/notified
cat > plugins/autopilot/scripts/notify.sh <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$NOTIFIED"
EOF
chmod +x plugins/autopilot/scripts/notify.sh

# The fake gh: each `gh pr view` takes the next line of $WORK/states: a state, or `fail` (gh fails).
FAKE=$WORK/bin
mkdir -p "$FAKE"
cat > "$FAKE/gh" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2" = "pr view" ] || exit 1
line=\$(head -1 "$WORK/states"); sed -i.bak 1d "$WORK/states"
[ -n "\$line" ] && [ "\$line" != fail ] || exit 1
printf '{"state":"%s","url":"https://github.com/o/r/pull/%s"}\n' "\$line" "\$3"
EOF
chmod +x "$FAKE/gh"
export PATH="$FAKE:$PATH" FACTORY_WAIT_SECONDS=0

# case <name> <states, space-separated> <want JSON> <want notify args or -> <args...>
case_() {
    local name=$1 states=$2 want=$3 note=$4 out got; shift 4
    # shellcheck disable=SC2086  # the states are space-separated words, split on purpose
    printf '%s\n' $states > "$WORK/states"; rm -f "$NOTIFIED"
    out=$(plugins/autopilot/scripts/wait-merge.sh "$@")
    got=$(cat "$NOTIFIED" 2>/dev/null || echo -)
    if [ "$out" = "$want" ] && [ "$got" = "$note" ]; then ok "$name"
    else fail "$name: got $out, notified '$got' (wanted $want, '$note')"; fi
}

echo "wait-merge (backlog #0-326)"
case_ "open, then merged: no push (the next run sends merged)" "OPEN OPEN MERGED" '{"state":"MERGED","pr":719}' - 719
case_ "merged at once with --last: stopped item-limit, with the link" "MERGED" '{"state":"MERGED","pr":719}' \
    "stopped item-limit - https://github.com/o/r/pull/719" 719 --last
case_ "closed without a merge: stopped pr-closed" "OPEN CLOSED" '{"state":"CLOSED","pr":719}' \
    "stopped pr-closed - https://github.com/o/r/pull/719" 719
case_ "gh failing now and then: the wait goes on" "fail OPEN fail fail MERGED" '{"state":"MERGED","pr":719}' - 719
case_ "gh failing ten times in a row: stopped wait-error" "fail fail fail fail fail fail fail fail fail fail OPEN" \
    '{"state":"ERROR","pr":719}' "stopped wait-error - -" 719
FACTORY_WAIT_HOURS=0 case_ "past the limit: stopped wait-timeout" "OPEN OPEN" '{"state":"TIMEOUT","pr":719}' \
    "stopped wait-timeout - https://github.com/o/r/pull/719" 719

# Killed while it waits (review round 1): it still pushes `stopped wait-error`, at once, and answers ERROR.
printf 'OPEN\nOPEN\nOPEN\n' > "$WORK/states"; rm -f "$NOTIFIED"
FACTORY_WAIT_SECONDS=30 plugins/autopilot/scripts/wait-merge.sh 719 > "$WORK/killed.out" &
pid=$!; sleep 1; kill -TERM "$pid"; wait "$pid" 2>/dev/null
if [ "$(cat "$WORK/killed.out")" = '{"state":"ERROR","pr":719}' ] \
   && [ "$(cat "$NOTIFIED" 2>/dev/null)" = "stopped wait-error - https://github.com/o/r/pull/719" ]; then
    ok "killed while it waits: stopped wait-error, at once"
else fail "killed while it waits: got $(cat "$WORK/killed.out"), notified '$(cat "$NOTIFIED" 2>/dev/null)'"; fi

# Bad arguments: refused at once, nothing asked of gh, nothing pushed.
for args in "" "x" "7;rm" "12345678" "719 --first" "719 --last extra"; do
    printf 'MERGED\n' > "$WORK/states"; rm -f "$NOTIFIED"
    # shellcheck disable=SC2086
    out=$(plugins/autopilot/scripts/wait-merge.sh $args); rc=$?
    if [ "$rc" -eq 2 ] && jq -e '.state == "ERROR" and (.reason | startswith("usage"))' <<<"$out" >/dev/null \
       && [ "$(cat "$WORK/states")" = MERGED ] && [ ! -e "$NOTIFIED" ]; then ok "refused: '$args'"
    else fail "refused: '$args': got rc $rc, $out"; fi
done

if [ "$failures" -gt 0 ]; then echo "$failures wait-merge test(s) failed."; exit 1; fi
echo "All wait-merge tests passed."
