#!/usr/bin/env bash
# ============================================================
# PreToolUse (WebFetch), session-level: only the verifier agent fetches, and only from an allow-list
# (backlog #0-160, ADR-0037).
#
#   webfetch-allowlist.sh                 (the plugin's hooks.json, since #0-346) the autopilot's session: every WebFetch
#                                         is checked, an agent other than the verifier, and the session itself, are
#                                         refused; any other session: as --interactive (autopilot_only decides)
#   webfetch-allowlist.sh --interactive   only the verifier's WebFetch is checked; the owner's session and its other
#                                         agents keep Claude Code's own prompts
#
# The allow-list is the configuration's verifierDomains as the base records it (base_config; backlog #0-346 step
# 4a.2b, the owner: read at every call that needs it, from the base, never the working tree). It was a list here,
# with a `--list` option, which check-web-access.sh and check-autopilot-config.sh compared with the configuration;
# they now read the configuration itself. A configuration that cannot be read refuses the verifier's fetch.
#
# Why a hook and not permission rules: a bare `deny: WebFetch` removes the tool for the whole session, subagents
# included, and no allow rule or hook can give it back to one agent; a subagent has no permission rules of its
# own; and a `WebFetch(domain:…)` rule matches the host only, for every agent, so `github.com/search?q=<data>`
# would pass it. Session-level hooks run in subagents too, and their input carries `agent_type` (the agent's
# name, also for an agent the Workflow runtime spawns: checked 2026-10-23, the spike of #0-160; the session's
# own calls carry none). The allow rules in settings.autopilot.json only let `dontAsk` run what this hook passed.
#
# A URL passes only when: https, a lowercase host, no user info, port, query string or fragment, no `%`, `..`,
# `//` or backslash in the path (a server may decode or normalise them into another path), and host + path
# start with an entry of the list. A path can still carry data to an allowed host: the verifier reads only
# .ai/runs/ (read-scope.sh, `--agent autopilot:verifier` in hooks.json), so it has little to send (ADR-0037).
# Every refusal says what the agent can do instead (backlog #0-123). Fails closed.
# ============================================================
set -uo pipefail
# Fails closed (backlog #0-162): Claude Code runs the call after any exit status but 2, so a crash (an unset
# variable under set -u, a missing command) and a helper that does not load refuse it here.
trap 'case $? in 0|2) ;; *) echo "BLOCKED by ${0##*/}: the guard failed (exit $?), so the call is refused" >&2; exit 2 ;; esac' EXIT
. "$(dirname "$0")/_lib.sh" || { echo "BLOCKED by ${0##*/}: cannot load _lib.sh" >&2; exit 2; }
# (Here first, in review round 2 of #0-160: the autopilot's WebFetch allow rules are by host, so this hook
# failing open would let any agent reach the six hosts.)

# Host + path prefixes, each a host and the start of a path (.factory/autopilot.json's verifierDomains). Every host
# but github.com must also be in .devcontainer/init-firewall.sh (check-web-access.sh checks it).
# The plugin's agent: a plugin agent's agent_type is `<plugin>:<agent>` (backlog #0-347, spike 4b.0).
VERIFIER=autopilot:verifier

mode=${1:-}
case "$mode" in
    ''|--interactive) ;;
    *) block "unknown option: $mode" ;;
esac

input=$(cat)
# Wired once in the plugin since backlog #0-346 (it was each settings file with its mode): with no option, the owner's
# session gets the --interactive rule (autopilot_only returns there) and the autopilot's the strict one.
# The subshell ends 0 when autopilot_only returns from it (not the autopilot), 1 when it goes on (the autopilot).
if [ -z "$mode" ] && ( autopilot_only "$input"; exit 1 ); then mode=--interactive; fi
agent=$(json_get "$input" '.agent_type'); rc=$?
json_checked "$rc" "the WebFetch guard"
if [ "$agent" != "$VERIFIER" ]; then
    [ "$mode" = --interactive ] && exit 0
    # Claude Code now and then starts a subagent of the owner's session in dontAsk, which reads as the autopilot's
    # session here (autopilot_only); in 1 of 1,500 subagents measured on 2026-12-14 (backlog #0-401). The guard stays:
    # the two cannot be told apart. The refusal says what the owner's agent can do instead.
    owner=""
    # The marker as autopilot_only reads it, so the two cannot disagree on whose session it is (review round 1).
    [ "${FACTORY_SESSION:-}" = autopilot ] || owner=" If this is not the autopilot's session but the owner's, Claude Code started this agent in dontAsk mode, which reads as the autopilot's: start the agent again, or search with WebSearch (backlog #0-401)."
    block "WebFetch is for the $VERIFIER agent only (this is ${agent:-the session itself}): an agent that reads untrusted text must not be able to send data out. Mark the claim unverified instead; the verifier checks it after the panel.$owner"
fi

# Read only for the verifier's fetch, the one that is checked against it.
base_config 2>/dev/null || block "cannot read the verifier's domains from .factory/autopilot.json on the base, so the fetch is refused. Answer the claim as unverifiable."
ALLOW_LIST=$(config_get '.verifierDomains[]') && [ -n "$ALLOW_LIST" ] || block "no verifierDomains in .factory/autopilot.json, so the fetch is refused. Answer the claim as unverifiable."
HINT="Fetch only https://<one of these prefixes><id>, with no query string: $(printf '%s' "$ALLOW_LIST" | tr '\n' ' ')(for example https://osv.dev/vulnerability/GHSA-xxxx-xxxx-xxxx). If none of them can settle the claim, answer it as unverifiable."

url=$(json_get "$input" '.tool_input.url'); rc=$?
json_checked "$rc" "the WebFetch guard"
[ -n "$url" ] || block "no url in the WebFetch call. $HINT"
case "$url" in
    https://*) ;;
    *) block "https only: $url. $HINT" ;;
esac
rest=${url#https://}
host=${rest%%/*}
[ "$host" != "$rest" ] || block "no path in $url. $HINT"
path=/${rest#*/}
case "$host" in
    *[!a-z0-9.-]*|'') block "the host must be a plain lowercase name, without user info or port: $host. $HINT" ;;
esac
# '\' is one literal backslash, matched as a character (backlog #0-149).
# shellcheck disable=SC1003
case "$path" in
    *'?'*|*'#'*) block "no query string or fragment: a query can carry data out. $HINT" ;;
    *'%'*|*'..'*|*'//'*|*'\'*) block "no %-encoding, '..', '//' or backslash in the path. $HINT" ;;
    *[!A-Za-z0-9._~/+-]*) block "the path holds a character outside letters, digits and . _ ~ / + -: $url. $HINT" ;;
esac
while IFS= read -r prefix; do
    [ -n "$prefix" ] || continue
    case "$host$path" in "$prefix"*) exit 0 ;; esac
done <<<"$ALLOW_LIST"
block "not on the allow-list: $host$path. $HINT"
