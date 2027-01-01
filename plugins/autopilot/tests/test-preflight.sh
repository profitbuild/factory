#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/preflight.sh's reading of main's CI result (backlog #0-148), of Claude Code's
# version (backlog #0-162 PR 2, #0-249: the running binary's, exactly .devcontainer/claude-code.pin's, a pin no lower
# than 2.1.295), and of where and how the session was started
# (backlog #0-194, ADR-0052: the devcontainer, the bot's identity, the firewall, main's settings.autopilot.json and
# the limits it sets), in a temporary repository with gh, docker, claude and curl replaced by stubs on PATH (the
# real .ai/runs/ is never touched). Every case runs in the environment of a correct session (exported below) unless
# it unsets or changes one variable.
#
# The gh stub answers `gh run list` from a list of runs, newest first, filtered the way GitHub filters
# them: `--branch` by the run's head branch, `--event` by its event, then `--limit`. That is what made
# #0-148 possible: a fork pull request's run from a branch named `main` has head branch `main` too, and
# without `--event push` it was "the latest CI run on main".
# Run: plugins/autopilot/tests/test-preflight.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

# shellcheck source=_product.sh
. "$(dirname "$0")/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# The made-up product whose files the cases copy; the plugin in it is this one.
SRC=$WORK/test-product
make_product "$SRC" || exit 1
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

mkdir -p "$WORK/bin" "$WORK/repo/plugins/autopilot/scripts"
cp "$SRC"/plugins/autopilot/scripts/_common.sh "$SRC"/plugins/autopilot/scripts/_config.sh "$SRC"/plugins/autopilot/scripts/preflight.sh \
    "$SRC"/plugins/autopilot/scripts/settings-hash.sh "$WORK/repo/plugins/autopilot/scripts/"
mkdir -p "$WORK/repo/.factory" && cp "$SRC"/.factory/autopilot.json "$WORK/repo/.factory/"   # backlog #0-344
mkdir -p "$WORK/repo/plugins/autopilot/profiles" && cp -R "$SRC/plugins/autopilot/profiles/spring-boot" "$WORK/repo/plugins/autopilot/profiles/"   # #0-345

# gh: authenticated as an app's bot whose token reaches this repository alone, one closed autopilot-stop issue, every
# label present, no merged autopilot PR today; runs from $RUNS (a JSON array, newest first). A variable set to `fail`
# makes its call fail, as gh does: the answer's body on stdout and a non-zero exit.
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
jq_expr=. branch="" event="" limit=20 state=open workflow=""
refused() { echo '{"message":"Resource not accessible","status":"403"}'; exit 1; }
cmd="$1 $2"
shift 2
while [ $# -gt 0 ]; do
    case "$1" in
        --jq) jq_expr=$2; shift 2 ;;
        --branch) branch=$2; shift 2 ;;
        --event) event=$2; shift 2 ;;
        --limit) limit=$2; shift 2 ;;
        --state) state=$2; shift 2 ;;
        --workflow) workflow=$2; shift 2 ;;
        *) shift ;;
    esac
done
case "$cmd" in
    "auth status") exit 0 ;;
    "api graphql") jq -n --arg l "${GH_LOGIN-bot}" '{data:{viewer:{login:$l}}}' | jq -r "$jq_expr" ;;
    "api installation/repositories")
        [ "${GH_REACH-}" != fail ] || refused
        jq -n --arg r "${GH_REACH-acme/shop}" '($r | split(" ")) as $n | {total_count:($n|length), repositories:[$n[] | {full_name:.}]}' \
            | jq -r "$jq_expr" ;;
    "repo view") [ "${GH_PRODUCT-}" != fail ] || refused; echo '{"nameWithOwner":"acme/shop"}' | jq -r "$jq_expr" ;;
    "issue list")
        [ "${STOPS-}" != fail ] || refused
        default='[{"state":"CLOSED"}]'
        printf '%s' "${STOPS-$default}" | jq --arg s "$state" '[.[] | select($s == "all" or .state == ($s | ascii_upcase))]' \
            | jq -r "$jq_expr" ;;
    "pr list") echo '[]' | jq -r "$jq_expr" ;;
    "label list") jq -n '[{name:"autopilot"},{name:"shadow"},{name:"blocked"},{name:"risk-high"},{name:"needs-decision"},{name:"autopilot-stop"}]' | jq -r "$jq_expr" ;;
    "run list")
        # One line for each read, an empty one for a read that names no workflow (backlog #0-427).
        printf '%s\n' "$workflow" >> "${GH_WORKFLOW_SEEN:-/dev/null}"
        [ -n "$branch" ] || [ "${RUNS_ANY-}" != fail ] || refused
        printf '%s' "$RUNS" | jq --arg b "$branch" --arg e "$event" --argjson n "$limit" \
                    '[.[] | select(($b == "" or .headBranch == $b) and ($e == "" or .event == $e))] | .[:$n]' | jq -r "$jq_expr" ;;
    *) echo "gh stub: unexpected '$cmd'" >&2; exit 1 ;;
esac
STUB
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/docker"
# curl: exits $CURL_EXIT (7, "failed to connect", when unset: what the devcontainer's firewall answers for example.com).
# shellcheck disable=SC2016
printf '#!/bin/sh\nexit "${CURL_EXIT-7}"\n' > "$WORK/bin/curl"
chmod +x "$WORK/bin/curl"
# claude: prints $CLAUDE_VERSION_OUT as its version (a current one when unset); `running` is a second binary, the
# one CLAUDE_CODE_EXECPATH names in the cases that set it.
# The stub expands $CLAUDE_VERSION_OUT when it runs, not when it is written: single quotes meant.
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "${CLAUDE_VERSION_OUT-2.1.310 (Claude Code)}"\n' > "$WORK/bin/claude"
printf '#!/bin/sh\necho "2.1.294 (Claude Code)"\n' > "$WORK/running"
# hangs: never answers (a binary stuck before it prints its version).
printf '#!/bin/sh\nsleep 30\necho "2.1.310 (Claude Code)"\n' > "$WORK/hangs"
chmod +x "$WORK/bin/gh" "$WORK/bin/docker" "$WORK/bin/claude" "$WORK/running" "$WORK/hangs"

cd "$WORK/repo" || exit 1
git init -q -b main
# origin/HEAD names the configured base branch, as a clone sets it; the preflight holds it (backlog #0-372).
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
printf '.ai/runs/\n' > .gitignore
mkdir -p .claude
printf '{"permissions":{"defaultMode":"dontAsk"},"env":{"FACTORY_MAX_BLOCKED":"2"}}\n' > .claude/settings.autopilot.json
printf '{"permissions":{"deny":["Bash(gh pr merge *)"]}}\n' > .claude/settings.json
# The pin preflight holds the running version to (backlog #0-249): the claude stub's default version.
mkdir -p .devcontainer
printf '# a comment\nCLAUDE_CODE_VERSION=2.1.310\nCLAUDE_CODE_KEY=%040d\n' 0 > .devcontainer/claude-code.pin
git add -A && git -c user.name=t -c user.email=t@t commit -qm init
settings_sha=$(plugins/autopilot/scripts/settings-hash.sh .claude/settings.autopilot.json .claude/settings.json)

# The environment of a correct session: in the devcontainer, as the bot, started with the product's
# settings.autopilot.json over its settings.json (their hash, the three limits and the two Bash timeouts its env sets).
# The two timeouts are the plugin's core settings', through the settings generated for the made-up product, not written
# here (review round 1 of #0-250): a change that lowered them there would pass this file and refuse only at the next
# run's preflight.
real_settings="$SRC/.claude/settings.autopilot.json"
for timeout_var in BASH_DEFAULT_TIMEOUT_MS BASH_MAX_TIMEOUT_MS; do
    timeout_value=$(jq -r --arg v "$timeout_var" '.env[$v] // empty' "$real_settings") \
        || { echo "::error::cannot read $timeout_var from $real_settings"; exit 1; }
    export "$timeout_var=$timeout_value"
done
export FACTORY_DEVCONTAINER=1 FACTORY_BOT_LOGIN=bot GIT_AUTHOR_NAME=bot GIT_COMMITTER_NAME=bot \
    GIT_AUTHOR_EMAIL=1+bot@users.noreply.github.com GIT_COMMITTER_EMAIL=1+bot@users.noreply.github.com \
    FACTORY_MAX_BLOCKED=2 FACTORY_AUDIT_EVERY=10 FACTORY_MAX_MERGES_PER_DAY=5 FACTORY_SETTINGS_SHA256="$settings_sha" \
    FACTORY_SESSION=autopilot
# The protected entries the generated settings give the session (backlog #0-236: .git/ among them, where the state is),
# and the session the hooks' record names (backlog #0-353): a fixed one, never the id of the session these tests run in.
FACTORY_PROTECTED_ENTRIES=$(jq -r '.env.FACTORY_PROTECTED_ENTRIES // empty' "$real_settings") \
    || { echo "::error::cannot read FACTORY_PROTECTED_ENTRIES from $real_settings"; exit 1; }
export FACTORY_PROTECTED_ENTRIES CLAUDE_CODE_SESSION_ID=test-session-1
# No login that gh keeps (backlog #0-330): the machine's own would refuse every case.
export GH_CONFIG_DIR="$WORK/gh-config"
mkdir -p "$GH_CONFIG_DIR" && printf 'git_protocol: https\n' > "$GH_CONFIG_DIR/config.yml"

# run_preflight <runs JSON> — prints preflight's JSON; removes the lock a passing run takes. $CV is the version the
# claude stub prints (unset: a current one), $EXEC the CLAUDE_CODE_EXECPATH (unset: none, as outside Claude Code),
# $WAIT how long preflight waits for it to answer, in tenths of a second.
run_preflight() {
    # The plugin's factory-ops hook let the preflight through just now (backlog #0-346), unless a case says otherwise.
    [ -n "${NO_HOOKS_LIVE:-}" ] || { mkdir -p .git/autopilot && echo "$(date +%s) test-session-1" > .git/autopilot/plugin-hooks-live; }
    if [ -n "${EXEC:-}" ]; then
        RUNS=$1 PATH="$WORK/bin:$PATH" CLAUDE_CODE_EXECPATH=$EXEC FACTORY_CLAUDE_VERSION_WAIT=${WAIT:-100} \
            plugins/autopilot/scripts/preflight.sh
    elif [ -n "${CV+set}" ]; then
        RUNS=$1 PATH="$WORK/bin:$PATH" CLAUDE_VERSION_OUT=$CV env -u CLAUDE_CODE_EXECPATH plugins/autopilot/scripts/preflight.sh
    else
        RUNS=$1 PATH="$WORK/bin:$PATH" env -u CLAUDE_CODE_EXECPATH plugins/autopilot/scripts/preflight.sh
    fi
    rm -f .git/autopilot/LOCK
}

# expect <name> <runs JSON> <jq expression that must be true of preflight's output>
expect() {
    local out
    out=$(run_preflight "$2")
    if printf '%s' "$out" | jq -e "$3" >/dev/null 2>&1; then ok "$1"; else fail "$1: '$3' is false for: $(printf '%s' "$out" | head -c 600)"; fi
}

push()   { printf '{"event":"push","headBranch":"main","status":"%s","conclusion":"%s"}' "$1" "$2"; }
forkpr() { printf '{"event":"pull_request","headBranch":"main","status":"%s","conclusion":"%s"}' "$1" "$2"; }
branchpr() { printf '{"event":"pull_request","headBranch":"fix/x","status":"%s","conclusion":"%s"}' "$1" "$2"; }

echo "preflight.sh: main's CI result"
expect "a green push to main passes" "[$(push completed success)]" '.ok == true and .reasons == []'
# Backlog #0-348: the base branch's and the labels' names reach the workflow from the base commit's configuration.
expect "a passing run names the configured base branch and labels" "[$(push completed success)]" \
    '.ok == true and .baseBranch == "main" and .labels.autopilot == "autopilot" and .labels.needsDecision == "needs-decision"'
expect "a red push to main stops" "[$(push completed failure)]" \
    '.ok == false and (.reasons | index("latest CI run on main: completed/failure"))'
# "None" counts only from a read that shows it can see the workflow's runs (backlog #0-373 AC4).
expect "no run of main yet passes when the workflow has a run of another branch" "[$(branchpr completed success)]" \
    '.ok == true and .reasons == []'
expect "no run of any branch stops: the token may not see them" "[]" \
    '.ok == false and (.reasons | length) == 1 and (.reasons[0] | contains("is visible, on any branch"))'
RUNS_ANY=fail expect "... and so does a second read that fails" "[$(branchpr completed success)]" \
    '.ok == false and (.reasons | length) == 1 and (.reasons[0] | contains("is visible, on any branch"))'
expect "a run of main in progress passes (the next preflight decides)" "[$(push in_progress "")]" '.ok == true'
expect "a queued run of main passes" "[$(push queued "")]" '.ok == true'
expect "a status gh does not document stops" "[$(push mystery "")]" \
    '.ok == false and (.reasons | index("unexpected CI status of main: mystery/"))'
expect "a newer red run of a fork's branch main does not stop a green main" \
    "[$(forkpr completed failure),$(push completed success)]" '.ok == true and .reasons == []'
expect "a newer fork run awaiting approval does not stop a green main" \
    "[$(forkpr completed action_required),$(push completed success)]" '.ok == true and .reasons == []'
expect "a newer green run of a fork's branch main does not hide a red main" \
    "[$(forkpr completed success),$(push completed failure)]" \
    '.ok == false and (.reasons | index("latest CI run on main: completed/failure"))'
expect "a pull request of this repository's own branch is not main's" \
    "[$(branchpr completed failure),$(push completed success)]" '.ok == true'

echo "preflight.sh: Claude Code's version, exactly the pin's (backlog #0-162, #0-249)"
green="[$(push completed success)]"
older='.ok == false and any(.reasons[]; contains("is older than 2.1.295"))'
unread='.ok == false and any(.reasons[]; contains("cannot read the version of Claude Code"))'
nopin='.ok == false and any(.reasons[]; contains("cannot read the pinned Claude Code version"))'
# other <version> — preflight refused a running <version> that is not the pin.
other() { printf '.ok == false and any(.reasons[]; contains("Claude Code %s is running, not the pinned"))' "$1"; }
# with_pin <pin file's content> <expect's arguments...> — runs one case with .devcontainer/claude-code.pin holding
# that content (an empty one: no file), committed so the tree stays clean, then puts the repository's pin back.
with_pin() {
    local content=$1; shift
    if [ -n "$content" ]; then printf '%s\n' "$content" > .devcontainer/claude-code.pin; else rm -f .devcontainer/claude-code.pin; fi
    git add -A && git -c user.name=t -c user.email=t@t commit -qm pin
    expect "$@"
    git reset -q --hard HEAD~1
}
expect "the pinned version passes (2.1.310 in this repository's pin)" "$green" '.ok == true and .reasons == []'
CV="2.1.311 (Claude Code)" expect "a newer version than the pin stops" "$green" "$(other 2.1.311)"
CV="2.1.309 (Claude Code)" expect "an older version than the pin stops" "$green" "$(other 2.1.309)"
CV="2.1.3100 (Claude Code)" expect "a version that only starts with the pin's stops" "$green" "$(other 2.1.3100)"
CV="2.1.295 (Claude Code)" with_pin "CLAUDE_CODE_VERSION=2.1.295" "the floor itself, pinned and running, passes" "$green" '.ok == true'
CV="2.1.1000 (Claude Code)" with_pin "CLAUDE_CODE_VERSION=2.1.1000" "a pin of 2.1.1000 is above the floor (numbers, not text)" "$green" '.ok == true'
CV="2.1.294 (Claude Code)" with_pin "CLAUDE_CODE_VERSION=2.1.294" "a pin below 2.1.295 stops (it ignores onFailure)" "$green" "$older"
CV="2.1.30 (Claude Code)" with_pin "CLAUDE_CODE_VERSION=2.1.30" "a pin of 2.1.30 stops (\"30\" sorts after \"295\" as text)" "$green" "$older"
with_pin "" "no pin file stops" "$green" "$nopin"
with_pin "CLAUDE_CODE_VERSION=latest" "a pin that is not x.y.z stops" "$green" "$nopin"
with_pin "CLAUDE_CODE_VERSION=2.1.310.1" "a pin of four fields stops" "$green" "$nopin"
with_pin "$(printf 'CLAUDE_CODE_VERSION=2.1.310\nCLAUDE_CODE_VERSION=2.1.311')" "a pin with two versions stops" "$green" "$nopin"
with_pin "# CLAUDE_CODE_VERSION=2.1.310" "a commented-out version is no pin" "$green" "$nopin"
CV="Claude Code" expect "an output without a version stops" "$green" "$unread"
CV="" expect "an empty output stops" "$green" "$unread"
CV="2.1.310.1 (Claude Code)" expect "a version of four fields stops" "$green" "$unread"
CV="2.1.310-dev.9 (Claude Code)" expect "the pin's version with a suffix stops" "$green" "$unread"
CV="2.99999999999999999999.0 (Claude Code)" expect "a field too long for a number stops" "$green" "$unread"
EXEC="$WORK/running" expect "the running binary decides, not the one on PATH" "$green" "$(other 2.1.294)"
EXEC="$WORK/no-such-claude" expect "a running binary that cannot answer stops (no fallback to PATH)" "$green" "$unread"
started=$SECONDS
EXEC="$WORK/hangs" WAIT=5 expect "a binary that hangs stops, not the preflight" "$green" "$unread"
if [ $((SECONDS - started)) -lt 20 ]; then ok "... and the preflight did not wait for it (the stub sleeps 30 s)"
else fail "the preflight waited $((SECONDS - started)) s for a binary that hangs"; fi

echo "preflight.sh: where and how the session was started (backlog #0-194)"
# has <text> — a jq expression: preflight refused, and one of its reasons contains <text>.
has() { printf '.ok == false and any(.reasons[]; contains("%s"))' "$1"; }
expect "a correct session passes" "$green" '.ok == true and .reasons == []'
# Backlog #0-252 (review round 1, sec-3c8e): taking the lock removes every isolation record, so a record planted before
# the run, under the run id it gets (a time), cannot be read as its probe; a symlink at the directory's own name goes,
# not what it points to.
mkdir -p .git/autopilot/isolation && ln -sn review-general .git/autopilot/isolation/20990101-000000
expect "a passing session with an earlier isolation record passes" "$green" '.ok == true and .reasons == []'
if [ ! -e .git/autopilot/isolation ] && [ ! -L .git/autopilot/isolation ]; then ok "... and removed the isolation records"
else fail "a passing preflight left .git/autopilot/isolation: $(find .git/autopilot/isolation -maxdepth 1 2>&1 | head -3)"; fi
mkdir -p "$WORK/planted" && ln -sn review-general "$WORK/planted/r" && ln -s "$WORK/planted" .git/autopilot/isolation
expect "a symlink at the records' directory passes" "$green" '.ok == true and .reasons == []'
if [ ! -L .git/autopilot/isolation ] && [ -L "$WORK/planted/r" ]; then ok "... and removed the link, not what it points to"
else fail "the records' symlinked directory: $(find .git/autopilot/isolation "$WORK/planted" -maxdepth 1 2>&1 | head -4)"; fi
mkdir -p .git/autopilot/isolation && ln -sn review-general .git/autopilot/isolation/20990101-000001
FACTORY_DEVCONTAINER='' expect "a refused session takes no lock" "$green" "$(has "not in the devcontainer")"
if [ -L .git/autopilot/isolation/20990101-000001 ]; then ok "... and leaves the records alone (no run started)"
else fail "a refused preflight removed the isolation records"; fi
rm -rf .git/autopilot/isolation
FACTORY_DEVCONTAINER='' expect "outside the devcontainer stops" "$green" "$(has "not in the devcontainer")"
FACTORY_BOT_LOGIN='' expect "no bot login stops" "$green" "$(has "FACTORY_BOT_LOGIN is not set")"
GIT_AUTHOR_NAME=owner expect "the owner's git author stops" "$green" "$(has "GIT_AUTHOR_NAME is 'owner', not the bot 'bot'")"
GIT_COMMITTER_NAME='' expect "no git committer stops" "$green" "$(has "GIT_COMMITTER_NAME is '', not the bot")"
GH_LOGIN=owner expect "gh logged in as the owner stops" "$green" "$(has "gh is logged in as 'owner', not the bot 'bot'")"
GH_LOGIN='' expect "gh that names no login stops" "$green" "$(has "gh is logged in as '?'")"
# Backlog #0-330: an app's bot login has brackets, which must be matched as text.
app='shop-autopilot[bot]'
FACTORY_BOT_LOGIN=$app GH_LOGIN=$app GIT_AUTHOR_NAME=$app GIT_COMMITTER_NAME=$app GIT_AUTHOR_EMAIL="7+$app@users.noreply.github.com" \
    GIT_COMMITTER_EMAIL="7+$app@users.noreply.github.com" expect "an app's bot passes" "$green" '.ok == true and .reasons == []'
FACTORY_BOT_LOGIN=$app GH_LOGIN=$app GIT_AUTHOR_NAME=$app GIT_COMMITTER_NAME=$app GIT_AUTHOR_EMAIL="7+$app@users.noreply.github.com" \
    GIT_COMMITTER_EMAIL="7+shop-autopiloto@users.noreply.github.com" expect "a name the brackets would match as a pattern stops" \
    "$green" "$(has "GIT_COMMITTER_EMAIL is '7+shop-autopiloto@users.noreply.github.com'")"
GH_REACH=fail expect "a personal access token, refused the app's question, stops" "$green" "$(has "gh's token is not a GitHub App's")"
GH_REACH="acme/shop acme/other" expect "a token of two repositories stops" "$green" "$(has "gh's token reaches 'acme/shop acme/other', not acme/shop alone")"
GH_REACH=acme/other expect "a token of another repository stops" "$green" "$(has "gh's token reaches 'acme/other', not acme/shop alone")"
printf 'github.com:\n    oauth_token: x\n' > "$GH_CONFIG_DIR/hosts.yml"
expect "a login gh keeps beside the app's token stops" "$green" "$(has "gh keeps a login of its own")"
mkdir -p "$WORK/home/.config/gh" && mv "$GH_CONFIG_DIR/hosts.yml" "$WORK/home/.config/gh/"
out=$(unset GH_CONFIG_DIR XDG_CONFIG_HOME; HOME=$WORK/home run_preflight "$green")
if printf '%s' "$out" | jq -e "$(has "gh keeps a login of its own in $WORK/home/.config/gh/hosts.yml")" >/dev/null 2>&1
then ok "... and so does one in gh's default directory"
else fail "a login in gh's default directory: not refused: $(printf '%s' "$out" | head -c 400)"; fi
GH_PRODUCT=fail expect "a repository gh cannot name stops" "$green" "$(has "could not read this repository's name")"
STOPS='[]' expect "no stop issue in any state stops (the token may not see them)" "$green" "$(has "no issue labelled autopilot-stop is visible")"
STOPS='[{"state":"CLOSED"},{"state":"OPEN"},{"state":"CLOSED"}]' expect "an open stop among closed ones stops" "$green" \
    "$(has "1 open issue(s) labelled autopilot-stop")"
STOPS='[{"state":"CLOSED"},{"state":"CLOSED"}]' expect "closed stops alone pass" "$green" '.ok == true and .reasons == []'
STOPS=fail expect "stop issues gh cannot list stop" "$green" "$(has "could not list autopilot-stop issues")"
GIT_AUTHOR_EMAIL=owner@example.com expect "the owner's git author email stops" "$green" \
    "$(has "GIT_AUTHOR_EMAIL is 'owner@example.com', not the bot's noreply address")"
GIT_COMMITTER_EMAIL=1+other@users.noreply.github.com expect "another account's noreply address stops" "$green" \
    "$(has "GIT_COMMITTER_EMAIL is '1+other@users.noreply.github.com'")"
GIT_AUTHOR_EMAIL=1x+bot@users.noreply.github.com expect "a noreply address whose id is not digits stops" "$green" \
    "$(has "GIT_AUTHOR_EMAIL is '1x+bot@users.noreply.github.com'")"
GIT_AUTHOR_EMAIL=+bot@users.noreply.github.com expect "a noreply address without an id stops" "$green" \
    "$(has "GIT_AUTHOR_EMAIL is '+bot@users.noreply.github.com'")"
GIT_AUTHOR_EMAIL=1+bot@users.noreply.github.com.evil expect "text after the noreply address stops" "$green" \
    "$(has "GIT_AUTHOR_EMAIL is '1+bot@users.noreply.github.com.evil'")"
CURL_EXIT=0 expect "example.com answering (no firewall) stops" "$green" "$(has "example.com answers")"
CURL_EXIT=28 expect "example.com timing out (a DROP firewall) passes" "$green" '.ok == true'
CURL_EXIT=6 expect "example.com not resolving passes" "$green" '.ok == true'
CURL_EXIT=35 expect "a TLS error after a connection (curl 35) stops" "$green" "$(has "curl exit 35")"
CURL_EXIT=60 expect "a certificate error after a connection (curl 60) stops" "$green" "$(has "curl exit 60")"
# No curl at all: a PATH of every command the preflight finds today but curl (the stubs first, then each directory of
# PATH linked command by command), so nothing else it needs goes missing.
mkdir -p "$WORK/nocurl"
for d in "$WORK/bin" $(printf '%s' "$PATH" | tr ':' ' '); do
    for f in "$d"/*; do
        n=${f##*/}
        [ "$n" = curl ] || [ -e "$WORK/nocurl/$n" ] || { [ -x "$f" ] && [ ! -d "$f" ] && ln -s "$f" "$WORK/nocurl/$n"; }
    done
done
out=$(RUNS=$green PATH="$WORK/nocurl" env -u CLAUDE_CODE_EXECPATH plugins/autopilot/scripts/preflight.sh 2>/dev/null)
rm -f .git/autopilot/LOCK
if printf '%s' "$out" | jq -e "$(has "curl is not installed")" >/dev/null 2>&1; then ok "no curl stops"
else fail "no curl: not refused as such: $(printf '%s' "$out" | head -c 400)"; fi
# Backlog #0-346: the plugin's hooks live in this session, and its marker set.
NO_HOOKS_LIVE=1 expect "a session whose plugin hooks no hook saw (the installing session) stops" "$green" \
    "$(has "the plugin's hooks are not live in this session")"
echo "$(( $(date +%s) - 600 )) test-session-1" > .git/autopilot/plugin-hooks-live
NO_HOOKS_LIVE=1 expect "a record of the hooks ten minutes old stops (another call's)" "$green" "$(has "the plugin's hooks are not live in this session")"
echo "9999999999 test-session-1" > .git/autopilot/plugin-hooks-live
NO_HOOKS_LIVE=1 expect "a record from the future stops (one an item's code wrote, sec-5e1a)" "$green" "$(has "the plugin's hooks are not live in this session")"
echo 'not-a-time test-session-1' > .git/autopilot/plugin-hooks-live
NO_HOOKS_LIVE=1 expect "a record that is not a time stops" "$green" "$(has "the plugin's hooks are not live in this session")"
# Backlog #0-353 AC3: a fresh record of another session (a probe whose call another guard refused, then a session
# without the plugin's hooks) is not this session's proof; nor is one that names no session.
echo "$(date +%s) test-session-2" > .git/autopilot/plugin-hooks-live
NO_HOOKS_LIVE=1 expect "a fresh record of another session stops (#0-353)" "$green" "$(has "the plugin's hooks are not live in this session")"
date +%s > .git/autopilot/plugin-hooks-live
NO_HOOKS_LIVE=1 expect "a fresh record that names no session stops (#0-353)" "$green" "$(has "the plugin's hooks are not live in this session")"
# Backlog #0-236: the run's state is under .git/, which only the protected entry keeps from the agents' tools.
FACTORY_PROTECTED_ENTRIES='plugins/:.claude/' expect "entries without .git/ stop (#0-236)" "$green" "$(has "do not hold .git/, where the run's state is")"
# Review round 1 of factory#68 (arc-9c24): the state's places before #0-236 are not passed over in silence.
for legacy in .ai/STOP .ai/runs/LOCK .ai/runs/state.json; do
    mkdir -p .ai/runs && echo x > "$legacy"
    expect "a $legacy left from before #0-236 stops (arc-9c24)" "$green" "$(has "$legacy is the run's state in its place before backlog #0-236")"
    rm -f "$legacy"
done
# Review round 1 of factory#68 (security): a linked worktree's state directory is outside the root's .git/.
wt="$WORK/linked-wt"
git worktree add -q --detach "$wt" HEAD
wt_out=$(cd "$wt" && RUNS=$green PATH="$WORK/bin:$PATH" env -u CLAUDE_CODE_EXECPATH plugins/autopilot/scripts/preflight.sh)
if jq -e '.ok == false and any(.reasons[]; test("run the autopilot in a plain clone of its own"))' <<<"$wt_out" >/dev/null; then ok "a linked worktree stops: its state is outside the root's .git/"
else fail "a linked worktree: $wt_out"; fi
git worktree remove --force "$wt"
# Backlog #0-427: the other clone the reason names, whose .git is a file that points elsewhere.
sgd="$WORK/separate-tree"
git clone -q --separate-git-dir "$WORK/separate-git" . "$sgd" || fail "could not make a clone with a separate git directory"
sgd_out=$(cd "$sgd" && RUNS=$green PATH="$WORK/bin:$PATH" env -u CLAUDE_CODE_EXECPATH plugins/autopilot/scripts/preflight.sh)
if jq -e '.ok == false and any(.reasons[]; test("run the autopilot in a plain clone of its own"))' <<<"$sgd_out" >/dev/null; then ok "a clone with a separate git directory stops"
else fail "a clone with a separate git directory: $sgd_out"; fi
rm -rf "$sgd" "$WORK/separate-git"
FACTORY_SESSION='' expect "a session without FACTORY_SESSION stops" "$green" "$(has "FACTORY_SESSION is not autopilot")"
FACTORY_SETTINGS_SHA256='' expect "a session without settings.autopilot.json stops" "$green" \
    "$(has "the session was not started with .claude/settings.autopilot.json")"
FACTORY_SETTINGS_SHA256=0000 expect "a session with other settings stops" "$green" \
    "$(has "the session's settings are not main's")"
# Settings that cannot be hashed (here a project settings file that is not JSON) refuse, never pass.
cp .claude/settings.json "$WORK/settings.json.keep"
printf 'not json' > .claude/settings.json
expect "settings that cannot be hashed stop" "$green" "$(has "cannot hash .claude/settings.autopilot.json and .claude/settings.json")"
cp "$WORK/settings.json.keep" .claude/settings.json
for limit in FACTORY_MAX_BLOCKED FACTORY_AUDIT_EVERY FACTORY_MAX_MERGES_PER_DAY; do
    out=$(unset "$limit"; run_preflight "$green")
    if printf '%s' "$out" | jq -e "$(has "$limit is not set to a number")" >/dev/null 2>&1; then ok "no $limit stops"
    else fail "no $limit: not refused: $(printf '%s' "$out" | head -c 400)"; fi
done
# The Bash timeouts (backlog #0-250): below 30 minutes the gate's command goes to the background and its answer is
# lost. The green case above ran with the plugin's own values, so they are not below it either.
for timeout_var in BASH_DEFAULT_TIMEOUT_MS BASH_MAX_TIMEOUT_MS; do
    out=$(unset "$timeout_var"; run_preflight "$green")
    if printf '%s' "$out" | jq -e "$(has "$timeout_var is '', below 1800000")" >/dev/null 2>&1; then ok "no $timeout_var stops"
    else fail "no $timeout_var: not refused: $(printf '%s' "$out" | head -c 400)"; fi
    out=$(export "$timeout_var=120000"; run_preflight "$green")
    if printf '%s' "$out" | jq -e "$(has "$timeout_var is '120000', below 1800000")" >/dev/null 2>&1
    then ok "$timeout_var of 2 minutes (Claude Code's default Bash timeout) stops"
    else fail "$timeout_var of 2 minutes: not refused: $(printf '%s' "$out" | head -c 400)"; fi
    out=$(export "$timeout_var=30m"; run_preflight "$green")
    if printf '%s' "$out" | jq -e "$(has "$timeout_var is '30m', below 1800000")" >/dev/null 2>&1
    then ok "$timeout_var that is not a number of milliseconds stops"
    else fail "$timeout_var of 30m: not refused: $(printf '%s' "$out" | head -c 400)"; fi
    out=$(export "$timeout_var=3600000"; run_preflight "$green")
    if printf '%s' "$out" | jq -e '.ok == true and .reasons == []' >/dev/null 2>&1; then ok "a longer $timeout_var passes"
    else fail "a longer $timeout_var: refused: $(printf '%s' "$out" | head -c 400)"; fi
done
FACTORY_MAX_BLOCKED=two expect "a limit that is not a number stops" "$green" "$(has "FACTORY_MAX_BLOCKED is not set to a number")"
if [ -f .git/autopilot/STOP ]; then fail "a missing limit wrote .git/autopilot/STOP (the breaker ran against no limit)"; rm -f .git/autopilot/STOP
else ok "... and a missing limit did not trip the breaker (no .git/autopilot/STOP)"; fi

# The settings hash itself (settings-hash.sh): formatting and key order do not change it, its own field is left out,
# any other change does change it.
# h <autopilot settings> [project settings] — the hash, over $WORK/p.json when no project file is given.
printf '{"permissions":{"deny":["Bash(x)"]}}' > "$WORK/p.json"
h() { plugins/autopilot/scripts/settings-hash.sh "$1" "${2:-$WORK/p.json}"; }
printf '{"env":{"A":"1","FACTORY_SETTINGS_SHA256":"x"},"permissions":{"defaultMode":"dontAsk"}}' > "$WORK/s1.json"
printf '{\n  "permissions": { "defaultMode": "dontAsk" },\n  "env": { "A": "1" }\n}\n' > "$WORK/s2.json"
printf '{"env":{"A":"2"},"permissions":{"defaultMode":"dontAsk"}}' > "$WORK/s3.json"
if [ "$(h "$WORK/s1.json")" = "$(h "$WORK/s2.json")" ]; then ok "settings-hash: key order, layout and its own field do not count"
else fail "settings-hash: the same settings hash differently"; fi
if [ "$(h "$WORK/s1.json")" != "$(h "$WORK/s3.json")" ]; then ok "settings-hash: a changed env value changes it"
else fail "settings-hash: a changed env value left the hash as it was"; fi
printf '{"permissions":{"deny":["Bash(y)"]}}' > "$WORK/p2.json"
if [ "$(h "$WORK/s1.json" "$WORK/p.json")" != "$(h "$WORK/s1.json" "$WORK/p2.json")" ]; then
    ok "settings-hash: a change to the project settings (settings.json) changes it"
else fail "settings-hash: a change to settings.json left the hash as it was"; fi
printf 'not json' > "$WORK/bad.json"
if out=$(h "$WORK/bad.json" 2>/dev/null); then fail "settings-hash: a file that is not JSON printed '$out'"
else ok "settings-hash: a file that is not JSON fails"; fi
if out=$(h "$WORK/s1.json" "$WORK/no-such.json" 2>/dev/null); then fail "settings-hash: a missing project file printed '$out'"
else ok "settings-hash: a missing project settings file fails"; fi

# The field is written and checked by plugins/autopilot/bin/autopilot-settings since #0-349 step 5a, which replaced
# check-settings-hash.sh: its cases are test-autopilot-settings.sh's.

echo "preflight.sh: the product's configuration (backlog #0-344)"
# with_config <jq program on .factory/autopilot.json, or "rm"> <expect's arguments...> — one case with the
# configuration changed (or removed) and committed, so the tree stays clean and the base commit holds it (no origin
# yet: the base is the local main); then back.
with_config() {
    local prog=$1; shift
    if [ "$prog" = rm ]; then rm -f .factory/autopilot.json
    else jq "$prog" .factory/autopilot.json > "$WORK/cfg" && mv "$WORK/cfg" .factory/autopilot.json; fi
    git add -A && git -c user.name=t -c user.email=t@t commit -qm config
    expect "$@"
    git reset -q --hard HEAD~1
}
with_config rm "no configuration stops" "$green" "$(has ".factory/autopilot.json is missing on")"
with_config '.labels.stop = 42 | .x = 1' "an invalid configuration stops, naming why" "$green" \
    '.ok == false and any(.reasons[]; contains("unknown field x")) and any(.reasons[]; contains("labels does not name"))'
# An entry of the verifier's list is a host and the start of a path (backlog #0-358): each way to write a whole host is
# refused, by the validator and by the schema's pattern, which says the same. The green cases hold the fixture's six
# entries, `tomcat.apache.org/security-` among them.
schema_domains=$(jq -er '.properties.verifierDomains.items.pattern' "$SRC/plugins/autopilot/schemas/autopilot.schema.json") \
    || { fail "the schema has no pattern for verifierDomains"; schema_domains='.'; }
for entry in 'github.com/' 'github.com//' 'github.com//x' 'github.com/.' 'github.com/./x' 'github.com/../x' 'github.com/-/' \
    'github.com' 'github.com/?q' 'github.com/a?q' '-x.com/a' $'github.com/\nosv.dev/a' $'osv.dev/a\ngithub.com/'; do
    name=$(printf '%q' "$entry")
    with_config ".verifierDomains += [$(jq -n --arg e "$entry" '$e')]" "a verifier's entry with no path of its own stops: $name" \
        "$green" "$(has "verifierDomains is not a list of distinct host/path prefixes")"
    if [ "$(jq -n --arg e "$entry" --arg p "$schema_domains" '$e | test($p)')" = false ]; then ok "... and the schema refuses it: $name"
    else fail "the schema's pattern accepts $name"; fi
done
for entry in example.org/security- example.org/a example.org/docs/3.5/; do
    with_config ".verifierDomains += [\"$entry\"]" "a host and the start of a path is accepted: $entry" "$green" '.ok == true'
    if [ "$(jq -n --arg e "$entry" --arg p "$schema_domains" '$e | test($p)')" = true ]; then ok "... and the schema accepts it: $entry"
    else fail "the schema's pattern refuses $entry"; fi
done
# The pattern of a branch name is written three times: the validator's, the schema's and the workflow's, which reads the
# preflight's answer (backlog #0-373 AC2, FAC-A01). Each is read at its source and asked about the same names.
schema_branch=$(jq -er '.properties.baseBranch.pattern' "$SRC/plugins/autopilot/schemas/autopilot.schema.json") \
    || { fail "the schema has no pattern for baseBranch"; schema_branch='.'; }
workflow_branch=$(sed -n 's/.*!\/\(.*\)\/\.test(pre\.baseBranch).*/\1/p' "$SRC/plugins/autopilot/workflows/backlog-autopilot.js")
[ -n "$workflow_branch" ] || { fail "the workflow has no pattern for baseBranch"; workflow_branch='.'; }
branch_re() { node -e 'process.exit(new RegExp(process.argv[1]).test(process.argv[2]) ? 0 : 1)' -- "$1" "$2"; }
# config_with <jq edit> [value] — the validator's answer on the product's configuration after that edit ($v: the value);
# its reasons go to $WORK/branch/why.
config_with() {
    mkdir -p "$WORK/branch/.factory"
    jq --arg v "${2-}" "$1" .factory/autopilot.json > "$WORK/branch/.factory/autopilot.json" || return 2
    # shellcheck source=../scripts/_config.sh
    (cd "$WORK/branch" && . "$SRC/plugins/autopilot/scripts/_config.sh" && config_load) 2>"$WORK/branch/why"
}
# shellcheck disable=SC2016 # $v is jq's variable, not the shell's
config_branch() { config_with '.baseBranch = $v' "$1"; }
for entry in main release/3.x _x .x x-; do
    if config_branch "$entry" && branch_re "$schema_branch" "$entry" && branch_re "$workflow_branch" "$entry"; then
        ok "the validator, the schema and the workflow accept the branch $entry"
    else fail "the validator, the schema and the workflow do not all accept the branch $entry"; fi
done
for entry in '' -x /x a..b 'a b' 'a;b' 'a~1' $'main\nx' $'x y\nmain' $'main\n'; do
    name=$(printf '%q' "$entry")
    if config_branch "$entry"; then fail "the validator accepts the branch $name"
    elif branch_re "$schema_branch" "$entry"; then fail "the schema accepts the branch $name"
    elif branch_re "$workflow_branch" "$entry"; then fail "the workflow accepts the branch $name"
    else ok "the validator, the schema and the workflow refuse the branch $name"; fi
done
# Every other field the validator matches against a pattern refuses a final line break too (backlog #0-427).
if config_with .; then ok "the unchanged configuration is accepted"; else fail "the unchanged configuration is refused: the cases below test nothing"; fi
for edit in '.profile += "\n"' '.modules[0] += "\n" | .sharedModules = []' '.areas[0] += "\n"' '.ciWorkflow += "\n"' \
    '.secretScan.command += "\n"' '.verifierDomains[0] += "\n"' '.labels.stop += "\n"' '.queue.files[0] += "\n"' \
    '.branchPrefixes |= with_entries(.key += "\n")' '.branchPrefixes |= with_entries(.value += "\n")' \
    '.labels.stop += "\u0000\n"'; do
    field=${edit#.}; field=${field%%[^A-Za-z]*}
    config_with "$edit"
    case $? in   # 2: the edit itself failed, which is no refusal
        1) if [ "$(wc -l < "$WORK/branch/why")" -eq 1 ] && grep -q "autopilot.json: $field " "$WORK/branch/why"; then
               ok "the validator refuses a final line break, naming $field alone: $edit"
           else fail "refused, but not for $field alone: $edit: $(cat "$WORK/branch/why")"; fi ;;
        0) fail "the validator accepts a final line break: $edit" ;;
        *) fail "the edit failed, so nothing was tested: $edit" ;;
    esac
done
# A label is no word of the owner's (human:) and no two names (a comma), and holds no control character, which could hide
# either: bash drops a NUL, so "\u0000human:agree" was human:agree to the hook that keeps those labels from the shipper.
# The validator says which, and the schema's pattern refuses the same names. That `contains` of jq 1.6 finds no comma
# after a NUL shows only on jq 1.6 (the devcontainer's), not on CI's 1.7.
schema_label=$(jq -er '.properties.labels.properties.shadow.pattern' "$SRC/plugins/autopilot/schemas/autopilot.schema.json") \
    || { fail "the schema has no pattern for a label"; schema_label='.'; }
if [ "$(jq '[.properties.labels.properties[].pattern] | unique | length' "$SRC/plugins/autopilot/schemas/autopilot.schema.json")" = 1 ]; then
    ok "the schema holds every label to one pattern"; else fail "the schema's label patterns differ"; fi
# label_refused <the label as JSON> <the reason's words>
label_refused() {
    config_with ".labels.shadow = $1"
    if [ $? -ne 1 ] || ! grep -q "$2" "$WORK/branch/why"; then fail "the label $1 is not refused as such: $(cat "$WORK/branch/why")"
    elif node -e 'process.exit(new RegExp(process.argv[1]).test(JSON.parse(process.argv[2])) ? 0 : 1)' -- "$schema_label" "$1"; then
        fail "the schema accepts the label $1"
    else ok "the validator and the schema refuse the label $1"; fi
}
for label in '"human:x"' '"Human:x"' '"a,b"' '"a\u0000,b"'; do label_refused "$label" 'labels names one that starts with human: or holds a comma'; done
for label in '"\u0000human:agree"' '"hum\u0000an:agree"' '"x\r"' '"x\ty"' '"x\u007f"' '"x\u0085"' '"x\n"'; do
    label_refused "$label" 'labels does not name exactly'
done
if config_with '.labels.shadow = "wymaga człowieka: tak"' && node -e 'process.exit(new RegExp(process.argv[1]).test(process.argv[2]) ? 0 : 1)' -- "$schema_label" "wymaga człowieka: tak"; then
    ok "a label with spaces and other letters is accepted"; else fail "a plain label is refused: $(cat "$WORK/branch/why")"; fi
with_config '.profile = "quarkus"' "a profile the plugin does not hold stops" "$green" "$(has "no profile for the configuration: no profile quarkus")"
printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/docker"
expect "the profile's machine check: no Docker stops (spring-boot's preflight.sh)" "$green" "$(has "Docker is not reachable (Testcontainers tests need it)")"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/docker"
with_config '.labels.stop = "factory-halt"' "a stop label the configuration names, missing on GitHub, stops" "$green" \
    "$(has "label 'factory-halt' does not exist")"
with_config '.baseBranch = "develop"' "the configured base branch is the one required" "$green" \
    "$(has "current branch is main, not develop")"
with_config '.baseBranch = "develop"' "... and a base branch git's base ref does not name stops" "$green" \
    "$(has "the base branch is not one: the base commit's configuration names develop")"
with_config '.baseBranch = "--upload-pack=x"' "a base branch git would read as an option stops, before git sees it" "$green" \
    "$(has "the configured baseBranch is not a branch name")"
seen="$WORK/workflow-seen"
GH_WORKFLOW_SEEN=$seen with_config '.ciWorkflow = "build.yml"' "the configured CI workflow is the one read" "$green" '.ok == true'
if [ "$(cat "$seen" 2>/dev/null)" = build.yml ]; then ok "... gh run list asked for build.yml"
else fail "the preflight read the CI of $(cat "$seen" 2>/dev/null), not the configured build.yml"; fi
# Its second read, of a run of any branch, asks for the same workflow (backlog #0-427): the stub writes a line for each.
rm -f "$seen"
GH_WORKFLOW_SEEN=$seen with_config '.ciWorkflow = "build.yml"' "no run of main yet, one of another branch in the configured workflow, passes" \
    '[{"headBranch":"feat/x","event":"pull_request","status":"completed","conclusion":"success","databaseId":1}]' '.ok == true'
if [ "$(cat "$seen" 2>/dev/null)" = $'build.yml\nbuild.yml' ]; then ok "... and both reads asked for build.yml"
else fail "the preflight's two reads asked for '$(tr '\n' ' ' < "$seen" 2>/dev/null)', not the configured build.yml each"; fi

# The hash is compared after the preflight's fast-forward (review round 1): main moved on with a change to the
# settings since the session started, so the session's value is the old files'. Compared before the fast-forward, the
# old files on disk would match it and the stale session would pass. Last, as it gives the repository an origin.
echo "preflight.sh: the settings are main's after the fast-forward"
git init -q --bare -b main "$WORK/origin.git"
git remote add origin "$WORK/origin.git"
git push -q origin main
git clone -q -b main "$WORK/origin.git" "$WORK/other"
(
    cd "$WORK/other" || exit 1
    printf '{"permissions":{"defaultMode":"dontAsk","allow":["Bash(new)"]},"env":{"FACTORY_MAX_BLOCKED":"2"}}\n' \
        > .claude/settings.autopilot.json
    git -c user.name=t -c user.email=t@t commit -qam "settings change on main" || exit 1
    git push -q origin main || exit 1
) || fail "could not push a settings change to the test origin (the case below would not test the fast-forward)"
expect "a session started before main changed its settings stops, after the fast-forward" "$green" \
    "$(has "the session's settings are not main's")"
if git diff --quiet HEAD origin/main; then ok "... and the preflight did fast-forward to that main"
else fail "the preflight did not fast-forward main before comparing"; fi

# base_ref's origin/HEAD (review round 2 of #0-344): origin's default branch is the base outside a run; one that is not
# the configuration's baseBranch stops the preflight (it would fetch main and work from the other).
echo "preflight.sh: origin's default branch is the base, and must be the configured one"
git push -q origin main:develop
git fetch -q origin
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
got=$(bash -c 'cd "$1" && . plugins/autopilot/scripts/_common.sh && base_ref' _ "$PWD" 2>/dev/null)
if [ "$got" = refs/remotes/origin/develop ]; then ok "base_ref follows origin/HEAD"; else fail "base_ref gave $got, not origin/HEAD's refs/remotes/origin/develop"; fi
expect "origin's default branch other than the configured main stops" "$green" \
    "$(has "git's base ref refs/remotes/origin/develop")"
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
expect "... and with origin/HEAD at main that reason is gone" "$green" \
    '[.reasons[] | select(contains("the base branch is not one"))] == []'
git symbolic-ref --delete refs/remotes/origin/HEAD
expect "a clone without origin/HEAD stops, naming the command that sets it (#0-372)" "$green" \
    "$(has "git remote set-head origin main")"
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

if [ "$failures" -gt 0 ]; then echo "$failures preflight test(s) failed"; exit 1; fi
echo "All preflight tests passed."
