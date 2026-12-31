#!/usr/bin/env bash
# ============================================================
# Autopilot preflight. Prints one JSON object: {"ok": bool, "reasons": [...], "baseRef", "baseSha", "baseBranch", "labels",
# "runId", "today", "state": {...}}. Exit 0 whenever it could decide (ok or not ok).
#
# Refuses to start when: the stop switch exists (STOP in the run's state directory, _common.sh's STOP_FILE:
# `.git/autopilot/STOP` in a plain clone, backlog #0-236); the working tree is not clean; the product's configuration
# (.factory/autopilot.json, backlog #0-344) on the base commit is missing or invalid; the current branch is not the
# configured base branch (main here) or cannot fast-forward to its origin; an open issue carries the configured stop
# label (`autopilot-stop` here), or no issue, open or closed, ever did (backlog #0-330: the token may not see them); gh's
# token is not a GitHub App's that reaches this repository alone (backlog #0-330); the latest run of the configured CI workflow on a push to the base branch did not succeed (or has a status gh does not document),
# or there is none and no run of any branch is visible either (backlog #0-373: the token may not see them); the circuit breaker
# tripped (FACTORY_MAX_BLOCKED consecutive BLOCKED items); an audit is due (FACTORY_AUDIT_EVERY shipped items
# since the last one); the daily merge limit is reached (FACTORY_MAX_MERGES_PER_DAY); one of those three limits is
# not set (they come from settings.autopilot.json's env, with no default); another run holds the lock (refreshed less
# than FACTORY_LOCK_HOURS ago, default 3: the run touches it at every stage, backlog #0-251); the profile's preflight
# script names a need of the machine (for example Docker, when the tests need it; backlog #0-345); Claude Code is not the version
# .devcontainer/claude-code.pin names, or does not say its version, or the pin is below 2.1.295 (the hooks' onFailure,
# backlog #0-162, #0-249); the run is not in the devcontainer, is not the
# bot's, or example.com is not refused (no firewall); the session was not started with main's
# .claude/settings.autopilot.json and .claude/settings.json (backlog #0-194, ADR-0052); its BASH_DEFAULT_TIMEOUT_MS or
# BASH_MAX_TIMEOUT_MS is below 30 minutes (the test gate's answer, backlog #0-250).
# Taking the lock, it removes the isolation probe's records of earlier runs (backlog #0-252).
# The breaker and the audit trigger create the stop switch, so the owner has to clear them on purpose.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/_common.sh"
. "$(dirname "$0")/_config.sh"
state_init
ensure_ignored

reasons=()
add() { reasons+=("$1"); }
# Read before anything slow (git fetch below; review round 1 of #0-346): the plugin's hooks are live in this session.
hooks_live=false
plugin_hooks_live 120 && hooks_live=true

# Fixed (backlog #0-194, ADR-0052): the three limits had defaults equal to the values settings.autopilot.json sets, so
# a session started without that file ran with the same numbers and nothing showed it. They come from its `env` only
# now; a limit that is not a number refuses, and the check it bounds is skipped rather than run against nothing (a
# breaker compared with an empty limit would trip and write the stop switch). The lock's age keeps its default: it is not a
# setting of the session.
MAX_BLOCKED=${FACTORY_MAX_BLOCKED:-}
AUDIT_EVERY=${FACTORY_AUDIT_EVERY:-}
MAX_MERGES=${FACTORY_MAX_MERGES_PER_DAY:-}
for limit in FACTORY_MAX_BLOCKED FACTORY_AUDIT_EVERY FACTORY_MAX_MERGES_PER_DAY; do
    is_int "${!limit:-}" || add "$limit is not set to a number: settings.autopilot.json's env sets it, so the session was not started with that file (claude --settings .claude/settings.autopilot.json; backlog #0-194)"
done
LOCK_HOURS=${FACTORY_LOCK_HOURS:-3}

# Fixed (backlog #0-250): Claude Code moves a foreground Bash command that reaches its timeout to the background
# instead of stopping it (2.1.x, tools reference), and a call without its own `timeout` has 2 minutes. factory-ops
# runs run-tests.sh with none and has one call per task (#0-169), so in the run of #0-58 (2026-11-15) the gate, a few
# minutes long, went to the background, its JSON never came back and the item stopped BLOCKED "test gate returned no
# result". settings.autopilot.json's env sets the default to 30 minutes, and the ceiling (BASH_MAX_TIMEOUT_MS, 10
# minutes unless set) to the same: the docs do not say whether the default is bounded by the ceiling (review round 1
# of #0-250), and with both set it does not matter. A session with less of either, or none, refuses here, before an
# item is locked, not at the gate.
GATE_TIMEOUT_MS=1800000
for timeout_var in BASH_DEFAULT_TIMEOUT_MS BASH_MAX_TIMEOUT_MS; do
    timeout_value=${!timeout_var:-}
    if ! is_int "$timeout_value" || [ "$timeout_value" -lt "$GATE_TIMEOUT_MS" ]; then
        add "$timeout_var is '$timeout_value', below $GATE_TIMEOUT_MS: a Bash call that reaches its timeout goes to the background and the test gate's answer is lost; settings.autopilot.json's env sets it, so start the session with that file (backlog #0-250)"
    fi
done

# Fixed (backlog #0-194, ADR-0052): nothing checked where the run starts. On the host, with a clean main, Docker up
# and no personal settings file, the autopilot started outside the firewall, with the owner's files, git identity and
# gh token. Each check reads a property that only the devcontainer gives, and names it when it is missing. They guard
# against a mistake, not an adversary: every signal can be set by hand.
# - FACTORY_DEVCONTAINER: devcontainer.json's containerEnv, so the session inherited the container's environment.
[ "${FACTORY_DEVCONTAINER:-}" = 1 ] \
    || add "not in the devcontainer (FACTORY_DEVCONTAINER is not 1): start the autopilot inside it, as docs/ai-factory.md \"Running it\" says (backlog #0-194)"
# - The bot's identity: FACTORY_BOT_LOGIN (containerEnv) is the account every commit and PR of a run must be, the GitHub
#   App's `<slug>[bot]` since backlog #0-330; the GIT_* names here, gh's login below. Otherwise the PR is the owner's and the human:*
#   labels mean nothing.
bot=${FACTORY_BOT_LOGIN:-}
if [ -z "$bot" ]; then
    add "FACTORY_BOT_LOGIN is not set (devcontainer.json containerEnv): cannot check that the run is the bot's (backlog #0-194)"
else
    for id in GIT_AUTHOR_NAME GIT_COMMITTER_NAME; do
        [ "${!id:-}" = "$bot" ] || add "$id is '${!id:-}', not the bot '$bot': the run's commits would not be the machine account's (backlog #0-194)"
    done
    # GitHub attributes a commit by its email, not its name (review round 1): a bot name over the owner's address
    # would show as the owner's. The bot's address is its noreply one, <id>+<login>@users.noreply.github.com: digits
    # only before the `+` (review round 2: a glob `[0-9]*` let `1x+<login>@…` through), the login matched as text.
    noreply_suffix="+$bot@users.noreply.github.com"
    for id in GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL; do
        addr=${!id:-}
        account=${addr%"$noreply_suffix"}
        if [ "$account" = "$addr" ] || [ -z "$account" ] || ! is_int "$account"; then
            add "$id is '$addr', not the bot's noreply address (<id>$noreply_suffix): GitHub would attribute the run's commits to another account (backlog #0-194)"
        fi
    done
fi
# - The firewall: example.com, the host init-firewall.sh's own self-test expects to be unreachable. Its REJECT answers
#   at once (spike of 2026-11-12: curl exit 7 in 6 ms), so a correct run loses nothing; a firewall flushed after the
#   container started (backlog #0-116) refuses here too. Only "no connection" passes: 6 (no name), 7 (refused) and 28
#   (timed out, a DROP). Any other exit means a connection was made or curl failed in a way that says nothing, e.g. 35
#   or 60, a TLS error behind an intercepting proxy (review round 1), and refuses.
if ! command -v curl >/dev/null 2>&1; then
    add "curl is not installed: cannot check the devcontainer's firewall (backlog #0-194)"
else
    curl -sS -o /dev/null --max-time "${FACTORY_FIREWALL_PROBE_WAIT:-5}" https://example.com 2>/dev/null
    probe=$?
    case "$probe" in
        6|7|28) ;;
        0) add "example.com answers: the devcontainer's firewall is not applied (init-firewall.sh; backlog #0-194)" ;;
        *) add "example.com was not refused (curl exit $probe: a connection was made, or curl failed in another way): the firewall is not shown to be applied (init-firewall.sh; backlog #0-194)" ;;
    esac
fi
today=$(date -u +%F)
run_id=$(date -u +%Y%m%d-%H%M%S)

[ -f "$STOP_FILE" ] && add "STOP file present ($STOP_FILE): $(head -c 300 "$STOP_FILE" | tr '\n' ' ')"
# The state's old places (backlog #0-236, review round 1 of factory#68, arc-9c24): a stop switch, a lock or a breaker's
# state left in the working tree by a plugin before #0-236, or a stop made there by an old instruction, would be passed
# over in silence, so a run the owner or the breaker stopped would start, and its breaker would count from zero. Each
# stops the run until the owner moves it, as the reason says.
for legacy in .ai/STOP .ai/runs/LOCK .ai/runs/state.json; do
    [ -e "$legacy" ] && add "$legacy is the run's state in its place before backlog #0-236, which no run reads: move it to the state directory (mv $legacy \"$STATE_DIR/\"), or remove it if it is stale"
done
# The state is protected as a path under the repository's .git/ (the protected entry, the deny rules): in a linked
# worktree or a clone whose git directory is elsewhere (--separate-git-dir), `git rev-parse --git-path` names a place
# outside it (review round 1 of factory#68, security). A run takes a clone of its own.
[ "$STATE_DIR" = "$FACTORY_ROOT/.git/autopilot" ] \
    || add "the run's state directory is $STATE_DIR, not $FACTORY_ROOT/.git/autopilot: run the autopilot in a plain clone of its own (not a linked worktree, nor a clone whose git directory is elsewhere), where the protected entry .git/ covers it (backlog #0-236)"
# Personal allow rules would merge into the dontAsk session and widen what agents may run.
[ -f .claude/settings.local.json ] && add ".claude/settings.local.json exists: its allow rules would apply to the autopilot; move it out of the workspace (it is personal, see docs/ai-factory.md)"

# Fixed (backlog #0-162 PR 2, ADR-0039): every hook entry says `"onFailure": "block"`, so that a hook that cannot
# start or times out refuses the call instead of letting it through. Claude Code honours the field from 2.1.295;
# 2.1.294 ignores it without a word (spike of 2026-10-25), and the devcontainer installs whatever version is
# current when its image is built. The version is the running binary's (CLAUDE_CODE_EXECPATH, which Claude Code
# sets for its commands), or the one on PATH when that is unset; one that cannot say its version refuses. A field
# has at most six digits: a longer one is not a version, and would reach `[ -gt ]` past what bash compares (review
# round 1).
# Amended (backlog #0-249, ADR-0065): the devcontainer installs exactly the version .devcontainer/claude-code.pin names,
# and the running binary must be that one, not merely 2.1.295 or newer: a container built from an older commit runs
# another version, which ADR-0064's measurements (the hooks, the agents' tools) were not made on. 2.1.295 stays the
# floor of the pin itself. The pin is read from this checkout (main, as the preflight requires), never sourced.
MIN_CLAUDE_CODE=2.1.295
PIN_FILE=.devcontainer/claude-code.pin
# version_at_least <x.y.z> <x.y.z> — the first is the second or newer, field by field as numbers.
version_at_least() {
    local IFS=.
    # shellcheck disable=SC2206
    local a=($1) b=($2) i
    for i in 0 1 2; do
        [ "${a[i]}" -gt "${b[i]}" ] && return 0
        [ "${a[i]}" -lt "${b[i]}" ] && return 1
    done
    return 0
}
# claude_version <binary> — the first line its --version prints, or nothing when it has not answered within
# FACTORY_CLAUDE_VERSION_WAIT tenths of a second (default 100): a binary that hangs must refuse, not hang the
# preflight (review round 2). Bash only, as macOS has no timeout(1).
claude_version() {
    local out pid i
    out=$(mktemp) || return 1
    "$1" --version >"$out" 2>/dev/null &
    pid=$!
    for ((i = 0; i < ${FACTORY_CLAUDE_VERSION_WAIT:-100}; i++)); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$out"; return 1
    fi
    wait "$pid" 2>/dev/null
    head -1 "$out"; rm -f "$out"
}
pinned=""
if [ "$(grep -c '^CLAUDE_CODE_VERSION=' "$PIN_FILE" 2>/dev/null)" = 1 ]; then
    pinned=$(sed -n 's/^CLAUDE_CODE_VERSION=//p' "$PIN_FILE")
fi
if ! [[ "$pinned" =~ ^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$ ]]; then
    add "cannot read the pinned Claude Code version: $PIN_FILE must have one CLAUDE_CODE_VERSION=x.y.z line (backlog #0-249)"
    pinned=""
elif ! version_at_least "$pinned" "$MIN_CLAUDE_CODE"; then
    add "the pinned Claude Code $pinned ($PIN_FILE) is older than $MIN_CLAUDE_CODE: it ignores the hooks' onFailure, so a hook that cannot start would let the call through (backlog #0-162)"
fi
claude_bin=${CLAUDE_CODE_EXECPATH:-$(command -v claude 2>/dev/null)}
claude_out=$([ -n "$claude_bin" ] && claude_version "$claude_bin")
if [[ "$claude_out" =~ ^([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})([^0-9.]|$) ]]; then
    if [ -n "$pinned" ] && [ "${BASH_REMATCH[1]}" != "$pinned" ]; then
        add "Claude Code ${BASH_REMATCH[1]} is running, not the pinned $pinned ($PIN_FILE): rebuild the devcontainer from main (backlog #0-249)"
    fi
else
    add "cannot read the version of Claude Code (${claude_bin:-no claude on PATH}): it must be the pinned ${pinned:-version} (backlog #0-249)"
fi

[ -z "$(git status --porcelain)" ] || add "working tree is not clean"
# The product's base branch, from its configuration as checked out (backlog #0-344); the run's own reading of it, and
# of the rest, is from the base commit below. Without a usable file the run does not start, and the checks below go on
# with `main` only to report their own reasons too.
main_branch=$(jq -r '.baseBranch // empty' "$CONFIG_FILE" 2>/dev/null)
# Checked before git sees it (review round 1 of #0-344: a leading `-` would be read as an option); a bad one is a
# reason of its own, and the checks go on with main.
if [ -n "$main_branch" ] && { ! [[ $main_branch =~ $BRANCH_RE ]] || [[ $main_branch == *..* ]]; }; then
    add "the configured baseBranch is not a branch name: ${main_branch:0:60}"; main_branch=main
fi
main_branch=${main_branch:-main}
branch=$(git rev-parse --abbrev-ref HEAD)
[ "$branch" = "$main_branch" ] || add "current branch is $branch, not $main_branch"
if git remote get-url origin >/dev/null 2>&1; then
    git fetch --quiet origin "$main_branch" 2>/dev/null || add "git fetch origin $main_branch failed"
    if [ "$branch" = "$main_branch" ] && [ -z "$(git status --porcelain)" ]; then
        git merge --ff-only --quiet "origin/$main_branch" 2>/dev/null || add "$main_branch cannot fast-forward to origin/$main_branch"
    fi
fi
base=$(base_ref)
base_sha=$(git rev-parse --verify --quiet "$base" 2>/dev/null || echo "")
# The configuration the run works by: the base commit's, validated (fail closed).
config_ok=false
if [ -n "$base_sha" ]; then
    if cfg_err=$(config_load "$base_sha" 2>&1 >/dev/null); then config_load "$base_sha" 2>/dev/null; config_ok=true
    else while IFS= read -r r; do [ -n "$r" ] && add "$r (backlog #0-344)"; done <<<"$cfg_err"; fi
fi
# One base branch (review round 2 of #0-344): the branch checked out and fetched above (the configuration as checked
# out) and the one base_ref resolved (origin's default branch, else main) must be the base commit's baseBranch, or the
# run would fetch one branch and work from another. A base given as a commit or by FACTORY_BASE_REF names no branch.
if [ "$config_ok" = true ]; then
    want=$(config_get .baseBranch)
    case "$base" in
        refs/remotes/origin/*) got=${base#refs/remotes/origin/} ;;
        refs/heads/*) got=${base#refs/heads/} ;;
        *) got=$want ;;
    esac
    [ "$got" = "$want" ] && [ "$main_branch" = "$want" ] \
        || add "the base branch is not one: the base commit's configuration names $want, the checkout's $main_branch, git's base ref $base (backlog #0-344)"
fi
# The reviewers and the owner's skills read the base as refs/remotes/origin/HEAD by that name (backlog #0-372 AC6), with no
# fallback: base_ref above falls back to origin/main when it is missing, so a clone without it (git init, remote add,
# fetch) would start a run whose every reviewer could read no rule and stop it as NEEDS_HUMAN (the independent review of
# #0-372 part a). Held here instead, with the command that sets it.
if [ "$config_ok" = true ]; then
    head_ref=$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null || echo "")
    [ "$head_ref" = "refs/remotes/origin/$want" ] \
        || add "refs/remotes/origin/HEAD is ${head_ref:-not set}, not refs/remotes/origin/$want, the ref the reviewers read the rules from: run git remote set-head origin $want (backlog #0-372)"
fi

# Fixed (backlog #0-194, ADR-0052): a session reads --settings once, at its start (spike of 2026-11-12 on 2.1.295: a
# rule and an env value changed in the file mid-session did not apply, 15 s later), and this preflight's own
# fast-forward above can change the file seconds before the first agent (#0-197's run, 2026-11-06: the picker ran under
# the old cp rule). settings.autopilot.json carries a hash of itself without that field and of .claude/settings.json,
# which the session loads under it (settings-hash.sh); the session's env holds the value of the files it loaded.
# Computed here, after the fast-forward, from main's files, the two differ when the session started with another file
# or none, or before main's last change to either.
want_settings=$("$(dirname "$0")"/settings-hash.sh .claude/settings.autopilot.json .claude/settings.json 2>/dev/null || echo "")
if [ -z "${FACTORY_SETTINGS_SHA256:-}" ]; then
    add "the session was not started with .claude/settings.autopilot.json (FACTORY_SETTINGS_SHA256 is not set): start it with claude --settings .claude/settings.autopilot.json (backlog #0-194)"
elif [ -z "$want_settings" ]; then
    add "cannot hash .claude/settings.autopilot.json and .claude/settings.json (plugins/autopilot/scripts/settings-hash.sh failed)"
elif [ "$FACTORY_SETTINGS_SHA256" != "$want_settings" ]; then
    add "the session's settings are not main's .claude/settings.autopilot.json and .claude/settings.json (changed since the session started, or other files were loaded): start a new session (backlog #0-194)"
fi

# The plugin's guards are live (backlog #0-346): factory-ops-bash.sh, the plugin's hook, wrote the time it let this
# preflight through. A session that installed the plugin runs without its hooks until the next one (spike 4a.2.0), and
# the session's marker of settings.autopilot.json is FACTORY_SESSION, which the guards of its own read.
[ "${FACTORY_SESSION:-}" = autopilot ] \
    || add "FACTORY_SESSION is not autopilot: start the session with claude --settings .claude/settings.autopilot.json (backlog #0-346)"
# The run's state is in git's directory (backlog #0-236), which only the product's protected entry `.git/` keeps the
# agents' shell and file tools out of (hooks/_lib.sh's git_path_unsafe, the protected-path guards and the denies
# autopilot-settings writes from it): a session whose entries lack it would leave the lock open to them.
case ":${FACTORY_PROTECTED_ENTRIES:-}:" in
    *:.git/:*) ;;
    *) add "the session's protected entries (env.FACTORY_PROTECTED_ENTRIES) do not hold .git/, where the run's state is: add it to the product's protected paths and write the settings with plugins/autopilot/bin/autopilot-settings (backlog #0-236)" ;;
esac
[ "$hooks_live" = true ] \
    || add "the plugin's hooks are not live in this session (no factory-ops hook let this preflight through): the session that installs the plugin may run without them; start a new session (backlog #0-346)"

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    if [ "$config_ok" = true ]; then
        # The label names and the CI workflow are the configuration's (backlog #0-344).
        stop_label=$(config_get .labels.stop)
        # Fixed (backlog #0-330): this listed the open ones, and an empty list meant no stop. To an app's token without
        # Issues read GitHub answers a labelled list with none and no error, while a stop is open (seen 2026-12-13). So
        # the issues of every state are read, and none at all refuses: a product has had one since its start (the
        # plugin's README), and a token that sees a closed one sees an open one.
        stops=$(gh issue list --label "$stop_label" --state all --limit 1000 --json state \
            --jq '"\(length) \(map(select(.state == "OPEN")) | length)"' 2>/dev/null) || stops=""
        read -r stops_seen stops_open <<<"$stops"
        if ! is_int "${stops_seen:-}" || ! is_int "${stops_open:-}"; then add "could not list $stop_label issues"
        elif [ "$stops_seen" -eq 0 ]; then
            add "no issue labelled $stop_label is visible, open or closed: gh's token may not read issues, and then a stop would go unseen; a new product opens one and closes it (plugins/autopilot/README.md; backlog #0-330)"
        elif [ "$stops_open" -gt 0 ]; then add "$stops_open open issue(s) labelled $stop_label"; fi
        labels=$(gh label list --limit 200 --json name --jq '.[].name' 2>/dev/null || echo "")
        while IFS= read -r l; do
            grep -qxF -- "$l" <<<"$labels" || add "label '$l' does not exist (backlog #0-113)"
        done < <(config_get '.labels[]')
        # Fixed (backlog #0-148): `--branch` matches a run's head branch, a name a pull request's author
        # chooses, so the latest run "on main" could be a fork pull request's from a branch named `main`: a red
        # or not yet approved one could stop the autopilot, a green one hide a red main. A push to this repository
        # is the only run that is main's (a push to a fork runs in the fork). main-guard.yml filters the same.
        # No run at all prints nothing (`// empty`), so it reaches the "" arm, not `*` as "null/null".
        ci=$(gh run list --workflow "$(config_get .ciWorkflow)" --branch "$main_branch" --event push --limit 1 --json status,conclusion --jq '.[0] // empty | "\(.status)/\(.conclusion)"' 2>/dev/null || echo "?")
        case "$ci" in
            completed/success) ;;
            # No run of main yet, or a token that may not see runs: without Issues read GitHub answered an app's token
            # with no issues and no error (#0-330), and what it does for runs is not measured. So the workflow has to
            # show a run of any branch before "none" counts (#0-373).
            "")
                seen=$(gh run list --workflow "$(config_get .ciWorkflow)" --limit 1 --json databaseId --jq 'length' 2>/dev/null || echo "?")
                is_int "$seen" && [ "$seen" -gt 0 ] \
                    || add "no run of $(config_get .ciWorkflow) is visible, on any branch: gh's token may not read Actions, and then a red $main_branch would go unseen; a new product lets it run once first (plugins/autopilot/README.md; backlog #0-373)" ;;
            completed/*) add "latest CI run on $main_branch: $ci" ;;
            "?") add "could not read CI status of $main_branch" ;;
            requested/*|queued/*|pending/*|waiting/*|in_progress/*) ;;  # not finished: the next preflight decides
            *) add "unexpected CI status of $main_branch: $ci" ;;
        esac
        merged=$(gh pr list --label "$(config_get .labels.autopilot)" --state merged --search "merged:>=$today" --json number --jq 'length' 2>/dev/null || echo "?")
        if ! is_int "$merged"; then add "could not count today's merged autopilot PRs"
        elif is_int "$MAX_MERGES" && [ "$merged" -ge "$MAX_MERGES" ]; then add "daily merge limit reached ($merged/$MAX_MERGES)"; fi
    fi
    if [ -n "$bot" ]; then
        # `viewer` names an account and an app alike; REST's /user refuses an app's token (backlog #0-330).
        login=$(gh api graphql -f query='query { viewer { login } }' --jq .data.viewer.login 2>/dev/null) || login=""
        [ "$login" = "$bot" ] || add "gh is logged in as '${login:-?}', not the bot '$bot': the run's PRs would not be the machine account's (backlog #0-194)"
    fi
    # The token is a GitHub App's, which lives an hour, and reaches this repository alone (backlog #0-330): GitHub
    # answers this question to an app's token only, so a personal access token or a person's login refuses here, where
    # code an agent runs could have taken it.
    product=$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null) || product=""
    reach=$(gh api installation/repositories --jq '"\(.total_count) \([.repositories[].full_name] | join(" "))"' 2>/dev/null) || reach=""
    if [ -z "$product" ]; then add "could not read this repository's name with gh: cannot check what its token reaches (backlog #0-330)"
    elif [ -z "$reach" ]; then add "gh's token is not a GitHub App's, or GitHub did not answer: the autopilot runs on an app's hour token alone, never on a personal access token (backlog #0-330)"
    elif [ "$reach" != "1 $product" ]; then add "gh's token reaches '${reach#* }', not $product alone (backlog #0-330)"; fi
    # The questions above see the token gh uses now. A login gh keeps (an earlier setup's personal access token) stays
    # readable to code an agent runs while the app's token is the one in use (review round 1 of factory PR #43).
    gh_login_file=${GH_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/gh}/hosts.yml
    if [ -e "$gh_login_file" ] || [ -L "$gh_login_file" ]; then
        add "gh keeps a login of its own in $gh_login_file, beside the app's token: run 'env -u GH_TOKEN /usr/bin/gh auth logout' in the devcontainer, then delete the file if it is left (backlog #0-330)"
    fi
else
    add "gh is not installed or not authenticated (the autopilot opens PRs with it)"
fi

blocked=$(jq -r '.consecutiveBlocked' "$STATE_FILE")
shipped=$(jq -r '.shippedSinceAudit' "$STATE_FILE")
{ is_int "$blocked" && is_int "$shipped"; } || { add "state file unreadable"; blocked=99; shipped=0; }
if is_int "$MAX_BLOCKED" && [ "$blocked" -ge "$MAX_BLOCKED" ]; then
    add "circuit breaker: $blocked items BLOCKED in a row"
    [ -f "$STOP_FILE" ] || printf 'circuit breaker: %s items BLOCKED in a row (%s). Resolve them, then delete this file and run scripts/factory-admin/state-reset.sh blocked.\n' "$blocked" "$today" > "$STOP_FILE"
fi
if is_int "$AUDIT_EVERY" && [ "$shipped" -ge "$AUDIT_EVERY" ]; then
    add "audit due: $shipped items shipped since the last audit"
    [ -f "$STOP_FILE" ] || printf 'audit due: %s items shipped since the last audit (%s). Run /autopilot:audit <since> <date>, decide, run /autopilot:apply-audit, then delete this file.\n' "$shipped" "$today" > "$STOP_FILE"
fi

lock="$STATE_DIR/LOCK"
if [ -f "$lock" ]; then
    age_h=$(( ( $(date +%s) - $(stat -c %Y "$lock" 2>/dev/null || stat -f %m "$lock") ) / 3600 ))
    if [ "$age_h" -lt "$LOCK_HOURS" ]; then add "another run holds the lock: $(cat "$lock")"; fi
fi

# What the product's stack needs of the machine (Docker, for a profile whose tests start containers): the configured profile's
# preflight script, each line it prints a reason (backlog #0-345). Without a usable configuration its reasons are
# already added, and no profile is named.
if [ "$config_ok" = true ]; then
    if why=$(profile_load "$base_sha" 2>&1 >/dev/null); then
        profile_load "$base_sha" 2>/dev/null
        if needs=$(profile_run preflight); then
            while IFS= read -r r; do [ -n "$r" ] && add "$r"; done <<<"$needs"
        else add "the profile's preflight script failed: ${needs:0:200}"; fi
    else
        add "no profile for the configuration: $(tr '\n' ';' <<<"$why") (backlog #0-345)"
    fi
fi

ok=true
[ "${#reasons[@]}" -eq 0 ] || ok=false
# Fixed (backlog #0-252, review round 1, sec-3c8e): the isolation check trusts the record isolation/<run id> (in the state directory)
# that isolation-probe.sh makes, first one wins, and a run id is a time anyone can predict. A record made before this run
# (by code of an earlier item's gate under the build, which no shell guard sees, #0-116) would win over the real probe. No
# other run is alive once the lock is taken, so every record goes before it is: whatever is there then is this run's
# probe. `rm -rf` removes a symlink planted at the directory's own name, not what it points to. isolation.sh also takes
# only a record newer than the lock.
if [ "$ok" = true ]; then
    if [ -z "$base_sha" ]; then ok=false; reasons+=("could not resolve the base commit")
    elif ! rm -rf "$STATE_DIR/isolation" || [ -e "$STATE_DIR/isolation" ] || [ -L "$STATE_DIR/isolation" ]; then
        ok=false; reasons+=("cannot clear $STATE_DIR/isolation, the isolation probe's records, before the run (backlog #0-252)")
    else echo "$run_id $base_sha" > "$lock"; fi
fi

# The base branch's name and the labels' names, from the base commit's configuration, for the agents' text (the
# shipper's --base and --label): the plugin's text names no product's (backlog #0-348, step 4c.1). Without a valid
# configuration the run does not start, so they are only empty when ok is false.
cfg_branch=""; cfg_labels='{}'
if [ "$config_ok" = true ]; then cfg_branch=$(config_get .baseBranch); cfg_labels=$(config_get .labels); fi
jq -n --argjson ok "$ok" --arg base "$base" --arg sha "$base_sha" --arg run "$run_id" --arg today "$today" \
      --arg branch "$cfg_branch" --argjson labels "$cfg_labels" --slurpfile state "$STATE_FILE" \
      --args '{ok:$ok, reasons:$ARGS.positional, baseRef:$base, baseSha:$sha, baseBranch:$branch, labels:$labels, runId:$run, today:$today, state:$state[0]}' \
      ${reasons[@]+"${reasons[@]}"}
